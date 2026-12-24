;;; yc-core.el --- Core of yocto-companion  -*- lexical-binding: t -*-

;; Copyright (C) 2026 Austin Sievert

;; Author: Austin Sievert <Arsievert1@gmail.com>
;; URL: https://github.com/Arsievert/yocto-companion

;; This program is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.
;;
;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.
;;
;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; The base every other file of yocto-companion builds on:
;;
;;   projects     the registry, and which project a buffer belongs to
;;   remote       TRAMP paths, reachability, and running shell scripts
;;   environment  shell text that enters a project's bitbake environment
;;   cache        the local store for what the remote was asked
;;   discovery    the variables and tools `bitbake -e' reports for the
;;                kernel recipe

;;; Code:

(require 'cl-lib)
(require 'subr-x)

(defgroup yocto-companion nil
  "Work in a Yocto build tree over TRAMP."
  :group 'tools
  :prefix "yc-")

(defcustom yc-projects nil
  "Declared projects, as an alist of (NAME . PLIST).

PLIST keys:
  :root            TRAMP (or local) path of the Yocto build directory.
  :init            Shell command that sets up the bitbake environment,
                   run from :root.  Default: `yc-init-command'.
  :kernel-recipe   Recipe to query.  Default: `yc-kernel-recipe'.
  :vars            Alist of (\"NAME\" . \"VALUE\") overriding anything
                   discovery found.  Besides the bitbake variables this
                   takes OBJDUMP, NM, ADDR2LINE, READELF, DTC, PAHOLE,
                   GDB and CLANGD as absolute remote paths.
  :module-dirs     Extra remote directories to search for .ko files.

Projects added interactively with `yc-project-add' are kept separately
in `yc-cache-directory' and merged with this list."
  :type '(alist :key-type string :value-type plist))

(defcustom yc-default-project nil
  "Name of the project to use when none has been selected yet."
  :type '(choice (const nil) string))

(defcustom yc-cache-directory (locate-user-emacs-file "yocto-companion/")
  "Local directory for the project registry and per-project indexes."
  :type 'directory)

(defcustom yc-remote-shell "bash"
  "Shell used to run scripts on the remote.
The bitbake environment scripts need bash."
  :type 'string)

(defcustom yc-init-command nil
  "Shell command that sets up the bitbake environment, run from the root.
When nil it is worked out on the remote: `./init-build-env' if the build
directory has one (bitbake-setup), otherwise the `oe-init-build-env'
found next to a layer listed in conf/bblayers.conf."
  :type '(choice (const :tag "Detect" nil) string))

(defcustom yc-kernel-recipe "virtual/kernel"
  "Recipe passed to `bitbake -e' to discover the kernel locations."
  :type 'string)

(defface yc-highlight '((t :inherit highlight))
  "Face for the instructions or frame a command points at.")

(defface yc-source-link '((t :inherit link))
  "Face for file:line references that can be visited.")

;;;; Completion

(defun yc--completion-table (collection &rest metadata)
  "Return a completion table over COLLECTION that reports METADATA.
METADATA is a plist of completion metadata, such as `category' and
`annotation-function'."
  (let ((metadata (cl-loop for (key value) on metadata by #'cddr
                           collect (cons key value))))
    (lambda (string pred action)
      (if (eq action 'metadata)
          (cons 'metadata metadata)
        (complete-with-action action collection string pred)))))

;;;; Registry

(defvar yc--registry 'unread
  "Persisted state: a plist (:current NAME :projects ALIST).")

(defvar yc-project-history nil)

(defun yc--registry-file ()
  (expand-file-name "projects.eld" yc-cache-directory))

(defun yc--read-file (file &optional default)
  "Return the Lisp object stored in FILE.
Return DEFAULT if FILE is missing or incomplete, for example after an
interrupted write."
  (if (not (file-readable-p file))
      default
    (with-temp-buffer
      (insert-file-contents file)
      (condition-case nil
          (read (current-buffer))
        (error default)))))

(defun yc--write-file (file object)
  "Write OBJECT readably to FILE.
The file is replaced atomically, so a crash cannot leave it half written."
  (make-directory (file-name-directory file) t)
  (let ((coding-system-for-write 'utf-8)
        (print-length nil)
        (print-level nil)
        (temp (make-temp-file (concat file ".tmp"))))
    (condition-case err
        (progn
          (with-temp-file temp
            (prin1 object (current-buffer)))
          (rename-file temp file t))
      (error (ignore-errors (delete-file temp))
             (signal (car err) (cdr err))))))

(defun yc--registry ()
  (when (eq yc--registry 'unread)
    (setq yc--registry (yc--read-file (yc--registry-file))))
  yc--registry)

(defun yc--registry-put (key value)
  (setq yc--registry (plist-put (copy-sequence (yc--registry)) key value))
  (yc--write-file (yc--registry-file) yc--registry))

(defun yc--projects ()
  "All known projects: declared ones first, then the saved ones."
  (append yc-projects
          (cl-remove-if (lambda (p) (assoc (car p) yc-projects))
                        (plist-get (yc--registry) :projects))))

(defun yc--prop (project key)
  (plist-get (cdr (assoc project (yc--projects))) key))

(defun yc-project-root (project)
  "Root directory of PROJECT, as a TRAMP directory name."
  (let ((root (yc--prop project :root)))
    (unless root (user-error "Unknown yocto-companion project: %s" project))
    (file-name-as-directory root)))

;;;; Which project

(defvar-local yc-view-project nil
  "Project the current buffer was drawn for.
Views, disassemblies, symbol tables and decompiled device trees set it.")

(defun yc--buffer-project ()
  "Project the current buffer belongs to, if any.
That is the project whose build directory contains the buffer's file,
or else one whose layers do.  Layers are read from the cache, so this
never contacts the remote."
  (let ((dir (expand-file-name default-directory))
        (all (yc--projects)))
    (car (or (cl-find-if (lambda (p)
                           (let ((root (plist-get (cdr p) :root)))
                             (and root (string-prefix-p
                                        (file-name-as-directory root) dir))))
                         all)
             (cl-find-if
              (lambda (p)
                (and (plist-get (cdr p) :root)
                     (equal (file-remote-p dir)
                            (file-remote-p (plist-get (cdr p) :root)))
                     (let ((local (file-local-name dir)))
                       (cl-some (lambda (layer)
                                  (string-prefix-p
                                   (file-name-as-directory layer) local))
                                (yc--cached-layer-dirs (car p))))))
              all)))))

(defun yc--cached-layer-dirs (project)
  "Layer directories of PROJECT known without asking the remote."
  (ignore-errors
    (or (cl-loop for layer in (yc--cache-get project 'layers)
                 collect (nth 1 layer)
                 when (nth 3 layer) collect (nth 3 layer))
        (mapcar #'yc--clean-path
                (split-string (or (yc--cached-var project "BBLAYERS") "")
                              " " t)))))

(defun yc--own-project ()
  "Project the current buffer was drawn for, if it is still known."
  (and (assoc yc-view-project (yc--projects)) yc-view-project))

(defun yc-current-project (&optional no-prompt)
  "Return the current project's name, asking if there is no obvious one.
A buffer yocto-companion drew for a project answers with that project.
With NO-PROMPT, return nil instead of asking or signalling an error."
  (let ((current (plist-get (yc--registry) :current))
        (all (yc--projects)))
    (or (yc--own-project)
        (yc--buffer-project)
        (and (assoc current all) current)
        (and (assoc yc-default-project all) yc-default-project)
        (and all (null (cdr all)) (caar all))
        (cond (no-prompt nil)
              (all (yc-project-switch (yc--read-project "Project: ")))
              (t (user-error "No projects.  Add one with `yc-project-add'"))))))

(defun yc--read-project (prompt)
  (let ((all (yc--projects)))
    (completing-read
     prompt
     (yc--completion-table
      all
      'category 'yc-project
      'annotation-function
      (lambda (name)
        (concat "  " (plist-get (cdr (assoc name all)) :root))))
     nil t nil 'yc-project-history)))

;;;###autoload
(defun yc-project-switch (project)
  "Make PROJECT the current project."
  (interactive (list (yc--read-project "Switch to project: ")))
  (yc--registry-put :current project)
  (message "yocto-companion: current project is %s" project)
  project)

;;;###autoload
(defun yc-project-add (name root)
  "Add a project called NAME for the Yocto build directory ROOT.
ROOT is normally a TRAMP directory.  The project is saved locally and
becomes the current one."
  (interactive
   (let* ((root (read-directory-name "Yocto build directory (TRAMP): "))
          (default (file-name-nondirectory (directory-file-name root))))
     (list (read-string (format "Project name (default %s): " default)
                        nil nil default)
           root)))
  (when (assoc name yc-projects)
    (user-error "%s is already declared in `yc-projects'" name))
  (let ((saved (cl-remove name (plist-get (yc--registry) :projects)
                          :key #'car :test #'equal)))
    (yc--registry-put
     :projects (append saved
                       (list (list name :root (file-name-as-directory root))))))
  (yc-project-switch name))

(defun yc-project-remove (project)
  "Forget the saved PROJECT and delete its local cache."
  (interactive (list (yc--read-project "Remove project: ")))
  (when (assoc project yc-projects)
    (user-error "%s is declared in `yc-projects'; remove it there" project))
  (let ((dir (yc--cache-dir project)))
    (when (file-directory-p dir) (delete-directory dir t)))
  (yc--forget project)
  (yc--registry-put :projects (cl-remove project
                                         (plist-get (yc--registry) :projects)
                                         :key #'car :test #'equal)))

(defvar yc-refresh-functions nil
  "Functions called with a project when `yc-refresh' starts.
Each drops what its file keeps in buffers for that project.")

;;;; Remote paths and reachability

(defun yc--prefix (project)
  "TRAMP prefix of PROJECT, or the empty string for a local build."
  (or (file-remote-p (yc-project-root project)) ""))

(defun yc--remote (project path)
  "Turn remote-side PATH into a name Emacs can visit for PROJECT."
  (concat (yc--prefix project) path))

(defun yc--local (file)
  "The remote-side path of FILE."
  (file-local-name (expand-file-name file)))

(defvar yc--reachable (make-hash-table :test #'equal)
  "Root -> time the container behind it was last seen running.")

(declare-function tramp-dissect-file-name "tramp")
(declare-function tramp-file-name-method "tramp")
(declare-function tramp-file-name-host "tramp")
(declare-function tramp-file-name-hop "tramp")
(defvar tramp-podman-program)
(defvar tramp-docker-program)
(defvar tramp-use-connection-share)

(defun yc--container (project)
  "Return (PROGRAM . NAME) if PROJECT is a container reached directly."
  (let ((root (yc-project-root project)))
    (when (file-remote-p root)
      (require 'tramp)
      (require 'tramp-container nil t)
      (let* ((vec (tramp-dissect-file-name root))
             (method (tramp-file-name-method vec)))
        (when (and (member method '("podman" "docker"))
                   (not (tramp-file-name-hop vec)))
          (cons (if (equal method "podman")
                    (bound-and-true-p tramp-podman-program)
                  (bound-and-true-p tramp-docker-program))
                (tramp-file-name-host vec)))))))

(defun yc--container-running-p (container)
  (let ((default-directory temporary-file-directory))
    (with-temp-buffer
      (and (eql 0 (ignore-errors
                    (process-file (car container) nil t nil "inspect"
                                  "--format" "{{.State.Running}}"
                                  (cdr container))))
           (string-match-p "true" (buffer-string))))))

(defun yc--ensure-reachable (project)
  "Fail fast, without entering TRAMP, if PROJECT's container is down."
  (let ((root (yc-project-root project))
        (container (yc--container project)))
    (when (and container
               (car container)
               (> (- (float-time) (gethash root yc--reachable 0)) 30))
      (unless (executable-find (car container))
        (user-error "Cannot find `%s' locally" (car container)))
      (unless (yc--container-running-p container)
        (user-error "Cannot reach %s: container %s is not running"
                    (file-remote-p root) (cdr container)))
      (puthash root (float-time) yc--reachable))))

(defun yc--ssh-sharing-warning (project)
  "Return a warning string if PROJECT uses ssh without connection sharing."
  (let ((root (yc-project-root project)))
    (when (and (file-remote-p root)
               (string-match "\\(?:ssh\\|scp\\)x?:\\(?:[^@:|]*@\\)?\\([^:|#]+\\)"
                             (file-remote-p root))
               (require 'tramp nil t)
               (memq (bound-and-true-p tramp-use-connection-share)
                     '(nil suppress)))
      (let ((host (match-string 1 (file-remote-p root)))
            (default-directory temporary-file-directory))
        (unless (with-temp-buffer
                  (ignore-errors (process-file "ssh" nil t nil "-G" host))
                  (goto-char (point-min))
                  (re-search-forward "^controlmaster \\(auto\\|yes\\)" nil t))
          (format "ssh to %s has no connection sharing; every command pays \
for a new login.  Set ControlMaster/ControlPath/ControlPersist for it in \
~/.ssh/config, or leave `tramp-use-connection-share' at t." host))))))

(defun yc--clean-path (path)
  "Absolute remote PATH without \"..\" components or a trailing slash.
This is the form the path has in the name of a visited file."
  (directory-file-name (expand-file-name path "/")))

(defun yc-visit-remote (project path &optional line)
  "Visit real remote PATH for PROJECT, optionally at LINE."
  (find-file (yc--remote project path))
  (when line
    (goto-char (point-min))
    (forward-line (1- line))))

;;;; Running things on the remote

(defun yc--q (string) (shell-quote-argument string))

(defun yc--q-lines (strings)
  "Quote STRINGS for the shell, one per line of a continued command.
TRAMP sends commands through a terminal, which stalls on lines longer
than a few thousand characters.  A list of paths can be that long."
  (mapconcat #'yc--q strings " \\\n"))

(defun yc--call (project script)
  "Run shell SCRIPT in PROJECT's root.  Return (EXIT-CODE . OUTPUT)."
  (yc--ensure-reachable project)
  (with-temp-buffer
    (let* ((default-directory (yc-project-root project))
           (process-connection-type nil)
           (rc (process-file yc-remote-shell nil t nil "-c" script)))
      (cons rc (buffer-string)))))

(defun yc--async (project script callback)
  "Run shell SCRIPT in PROJECT's root without blocking.
CALLBACK is called with the exit code and the output."
  (yc--ensure-reachable project)
  (let* ((default-directory (yc-project-root project))
         (process-connection-type nil)
         (buffer (generate-new-buffer " *yc-process*"))
         (proc (start-file-process "yc" buffer yc-remote-shell "-c" script)))
    (set-process-query-on-exit-flag proc nil)
    (set-process-sentinel
     proc
     (lambda (p _event)
       (unless (process-live-p p)
         (let ((out (if (buffer-live-p buffer)
                        (with-current-buffer buffer (buffer-string))
                      ""))
               (rc (process-exit-status p)))
           (when (buffer-live-p buffer) (kill-buffer buffer))
           ;; An error in CALLBACK is shown as a message.
           (condition-case-unless-debug err
               (funcall callback rc out)
             (error (message "%s" (error-message-string err))))))))
    proc))

(defun yc--sections (output)
  "Split OUTPUT on `@@yc-section NAME' lines into an alist."
  (let (result (start 0) name)
    (while (string-match "^@@yc-section \\([a-z-]+\\)\n" output start)
      (when name
        (push (cons name (substring output start (match-beginning 0))) result))
      (setq name (match-string 1 output)
            start (match-end 0)))
    (when name (push (cons name (substring output start)) result))
    (nreverse result)))

(defun yc--marker (output tag)
  "Return the text after the first `@@yc-TAG ' line in OUTPUT, or nil."
  (when (string-match (format "^@@yc-%s\\(?: \\(.*\\)\\)?$" (regexp-quote tag))
                      output)
    (or (match-string 1 output) "")))

(defun yc--parse-grep (output)
  "Parse grep -n style OUTPUT into a list of (FILE LINE TEXT).
Only lines with an absolute path count."
  (let (hits)
    (dolist (line (split-string output "\n" t))
      (when (string-match "\\`\\(/[^:\n]+\\):\\([0-9]+\\):\\(.*\\)\\'" line)
        (push (list (match-string 1 line)
                    (string-to-number (match-string 2 line))
                    (string-trim (match-string 3 line)))
              hits)))
    (nreverse hits)))

(defun yc--grep (project script)
  "Run SCRIPT for PROJECT and return its hits as a list of (FILE LINE TEXT).
SCRIPT must print grep -n style lines with absolute remote paths."
  (yc--parse-grep (cdr (yc--call project script))))

(defun yc--existing-files (project patterns)
  "Return the remote files that match shell PATTERNS, in order.
PATTERNS are already quoted for the shell where they need to be."
  (let (found)
    (dolist (batch (seq-partition patterns 300))
      (setq found
            (nconc found
                   (split-string
                    (cdr (yc--call
                          project
                          (format "for f in \\\n%s\ndo [ -f \"$f\" ] && \
echo \"$f\"; done"
                                  (string-join batch " \\\n"))))
                    "\n" t))))
    found))

;;;; The bitbake environment

(defmacro yc--embed-script (name)
  "Expand to the text of scripts/NAME.sh.
The file is read when this is compiled, so the compiled package holds
the scripts and looks for nothing when it runs.  The directory is the
one this file really is in: package managers build in a directory of
links to the Lisp files, and that directory has no scripts."
  (let* ((lisp (file-truename (or (macroexp-file-name) buffer-file-name)))
         (file (expand-file-name (concat "scripts/" name ".sh")
                                 (file-name-directory lisp))))
    (with-temp-buffer
      (insert-file-contents file)
      (buffer-string))))

(defmacro yc--embed-scripts (&rest names)
  "Expand to an alist of (NAME . TEXT) of the scripts called NAMES."
  `(list ,@(mapcar (lambda (name) `(cons ,name (yc--embed-script ,name)))
                   names)))

(defconst yc--scripts
  (yc--embed-scripts "env" "discovery" "kernel-index" "object" "disasm"
                     "oops" "image-index" "pkgdata-find" "mentions"
                     "clangd" "layers" "recipes" "task-logs")
  "Alist of (NAME . TEXT) of the shell scripts kept as files.
The longer scripts are files of their own so that they read as shell,
without the quoting a Lisp string needs.  Each says at its top which
variables the Lisp sets before it.")

(defun yc--script (name)
  "The text of scripts/NAME.sh."
  (or (cdr (assoc name yc--scripts))
      (error "yocto-companion: no script called %s" name)))

(defun yc--env-function (project)
  "Shell text defining yc_env, which sets up the bitbake environment.
The setup command runs with the root as its first positional parameter,
which is the build directory `oe-init-build-env' takes when it is
sourced without arguments.  Afterwards the environment is pinned to the
root: BUILDDIR and its entry in BBPATH name the root, and so does the
working directory."
  (let ((init (or (yc--prop project :init) yc-init-command)))
    (concat
     (yc--script "env")
     (if init
         (format "yc_init() {\n  eval %s\n}\n" (yc--q init))
       "yc_init() { yc_init_default \"$@\"; }\n"))))

(defun yc--script-head (project)
  (let ((root (directory-file-name (yc--local (yc-project-root project)))))
    (format "YC_ROOT=%s\ncd \"$YC_ROOT\" || exit 96\n" (yc--q root))))

(defun yc--bitbake-preamble (project &optional for-people)
  "Shell text that enters PROJECT's bitbake environment in its root.
Without an environment the script prints an error marker and stops.
FOR-PEOPLE non-nil is for output that is shown as it is, in a
compilation buffer: the script prints an error line and fails."
  (concat
   (yc--script-head project)
   (yc--env-function project)
   (if for-people
       "yc_enter 1 'ERROR: cannot set up the bitbake environment'\n"
     "yc_enter 0 '@@yc-error no bitbake environment'\n")))

;;;; Local cache

(defvar yc--memory (make-hash-table :test #'equal)
  "In-memory indexes, keyed by (ROOT . KIND).")

(defun yc--cache-dir (project)
  (let ((root (yc-project-root project)))
    (expand-file-name
     (format "%s-%s/"
             (replace-regexp-in-string "[^A-Za-z0-9_.-]" "_" project)
             (substring (secure-hash 'sha1 root) 0 10))
     yc-cache-directory)))

(defun yc--cache-file (project kind)
  (expand-file-name (format "%s.eld" kind) (yc--cache-dir project)))

(defun yc--cache-get (project kind &optional default)
  "Return index KIND for PROJECT from memory or disk.
Return DEFAULT if it was never stored or its file is damaged.  An index
can be empty (a kernel without modules), so callers that build a missing
index pass a DEFAULT other than nil."
  (let* ((key (cons (yc-project-root project) kind))
         (hit (gethash key yc--memory 'yc--none)))
    (if (not (eq hit 'yc--none))
        hit
      (let ((data (yc--read-file (yc--cache-file project kind) 'yc--none)))
        (if (eq data 'yc--none)
            default
          (puthash key data yc--memory))))))

(defun yc--cache-p (project kind)
  "Non-nil if index KIND for PROJECT has been stored, even if empty."
  (not (eq (yc--cache-get project kind 'yc--none) 'yc--none)))

(defun yc--cache-put (project kind data &optional transient)
  "Store DATA as index KIND for PROJECT and return it.
With TRANSIENT, keep it for this session only and drop any saved copy,
so that the next session builds it again."
  (puthash (cons (yc-project-root project) kind) data yc--memory)
  (let ((file (yc--cache-file project kind)))
    (if (not transient)
        (yc--write-file file data)
      (when (file-exists-p file) (delete-file file))))
  data)

(defun yc--forget (project)
  "Drop everything held in memory for PROJECT."
  (let ((root (yc-project-root project)))
    (maphash (lambda (key _)
               (when (equal (car-safe key) root) (remhash key yc--memory)))
             yc--memory)))

(defun yc--cache-drop (project kind)
  "Forget index KIND of PROJECT, in memory and on disk."
  (remhash (cons (yc-project-root project) kind) yc--memory)
  (let ((file (yc--cache-file project kind)))
    (when (file-exists-p file) (delete-file file))))

;;;; Discovery

(defconst yc--variables
  '("STAGING_KERNEL_DIR" "STAGING_KERNEL_BUILDDIR" "B" "S" "TARGET_PREFIX"
    "TMPDIR" "WORKDIR" "TOPDIR" "MACHINE" "DEPLOY_DIR_IMAGE"
    "KERNEL_DEVICETREE" "STAGING_BINDIR_TOOLCHAIN" "ARCH" "KERNEL_VERSION"
    "PN" "PV" "FILE" "BBLAYERS" "KERNEL_CC" "DEBUG_PREFIX_MAP"
    "TARGET_DBGSRC_DIR" "KERNEL_SRC_PATH" "MULTIMACH_TARGET_SYS"
    "PKGDATA_DIR")
  "Variables read from `bitbake -e'.")

(defconst yc--cross-tools '("objdump" "nm" "addr2line" "readelf"))

(defconst yc--host-tools '("clangd" "pahole" "gdb" "gdb-multiarch" "python3"))

(defun yc--discovery-script (project)
  "Shell text that finds the kernel and the tools of PROJECT."
  (concat
   (yc--script-head project)
   (yc--env-function project)
   (format "RECIPE=%s\nVARS=%s\nCROSS_TOOLS=%s\nHOST_TOOLS=%s\n"
           (yc--q (or (yc--prop project :kernel-recipe) yc-kernel-recipe))
           (yc--q (string-join yc--variables "|"))
           (yc--q (string-join yc--cross-tools " "))
           (yc--q (string-join yc--host-tools " ")))
   (yc--script "discovery")))

(defun yc--parse-variables (output)
  "Parse `bitbake -e' style NAME=\"VALUE\" lines in OUTPUT into an alist."
  (let (vars (start 0))
    (while (string-match
            "^\\(?:export \\)?\\([A-Za-z0-9_]+\\)=\"\\(.*\\)\"$" output start)
      (setq start (match-end 0))
      (let ((name (match-string 1 output))
            (value (string-trim (match-string 2 output))))
        (unless (or (assoc name vars) (string-empty-p value))
          (push (cons name value) vars))))
    (nreverse vars)))

(defun yc--parse-discovery (output)
  "Turn discovery script OUTPUT into the plist stored as the vars index."
  (let (tools (start 0))
    (while (string-match "^@@yc-tool \\([^ \n]+\\) \\(.+\\)$" output start)
      (setq start (match-end 0))
      (unless (assoc (match-string 1 output) tools)
        (push (cons (match-string 1 output) (match-string 2 output)) tools)))
    (list :vars (yc--parse-variables output)
          :tools (nreverse tools)
          :source (yc--marker output "source")
          :stamp (yc--marker output "stamp")
          :time (format-time-string "%F %R"))))

(defun yc--discovery-ingest (project output)
  (let ((data (yc--parse-discovery output)))
    (unless (assoc "STAGING_KERNEL_DIR" (plist-get data :vars))
      (error "yocto-companion: could not find a kernel under %s.  Has the \
kernel been built?  Output:\n%s"
             (yc-project-root project)
             (substring output 0 (min 400 (length output)))))
    (puthash (cons (yc-project-root project) 'stamp-checked) t yc--memory)
    (yc--cache-put project 'vars data)))

(defun yc--discover (project)
  "Run discovery for PROJECT now and return the vars index."
  (message "yocto-companion: discovering %s (bitbake -e, cached afterwards)..."
           project)
  (prog1 (yc--discovery-ingest
          project (cdr (yc--call project (yc--discovery-script project))))
    (message "yocto-companion: discovering %s...done" project)))

(defun yc--conf-stamp (project name)
  "Modification time of conf/NAME in PROJECT, in seconds, as a string.
Return nil if the file cannot be read."
  (let ((mtime (ignore-errors
                 (yc--ensure-reachable project)
                 (file-attribute-modification-time
                  (file-attributes
                   (expand-file-name (concat "conf/" name)
                                     (yc-project-root project)))))))
    (and mtime (format-time-string "%s" mtime))))

(defun yc--stale-p (project data)
  "Check, once per session, whether conf/local.conf changed since DATA."
  (let ((key (cons (yc-project-root project) 'stamp-checked)))
    (unless (gethash key yc--memory)
      (puthash key t yc--memory)
      (let ((stamp (yc--conf-stamp project "local.conf")))
        (and stamp (not (equal stamp (plist-get data :stamp))))))))

(defun yc--discovery (project)
  "Return the vars index for PROJECT, discovering if needed."
  (let ((data (yc--cache-get project 'vars)))
    (cond ((null data) (yc--discover project))
          ((yc--stale-p project data)
           (message "yocto-companion: conf/local.conf changed, rediscovering")
           (yc--discover project))
          (t data))))

(defun yc-var (project name)
  "Value of variable NAME for PROJECT.
An override from :vars wins over what discovery found."
  (or (cdr (assoc name (yc--prop project :vars)))
      (cdr (assoc name (plist-get (yc--discovery project) :vars)))))

(defun yc--cached-var (project name)
  "Value of variable NAME for PROJECT, from :vars or the saved discovery.
Return nil if neither has it.  The remote is never asked."
  (or (cdr (assoc name (yc--prop project :vars)))
      (cdr (assoc name (plist-get (yc--cache-get project 'vars) :vars)))))

(defun yc--need-var (project name)
  (or (yc-var project name)
      (user-error "%s is unknown for project %s (set it in :vars)"
                  name project)))

(defun yc-tool (project tool &optional noerror)
  "Absolute remote path of TOOL (\"objdump\", \"dtc\", \"clangd\"...)."
  (or (cdr (assoc (upcase tool) (yc--prop project :vars)))
      (cdr (assoc tool (plist-get (yc--discovery project) :tools)))
      (unless noerror
        (user-error
         (if (member tool yc--cross-tools)
             "No cross %s found for %s.  Set %s in the project's :vars"
           "%s is not installed on the remote side of %s (or set %s in :vars)")
         tool project (upcase tool)))))

(provide 'yc-core)
;;; yc-core.el ends here
