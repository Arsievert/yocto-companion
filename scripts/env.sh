# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Shell functions that enter the bitbake environment of the build in
# $YC_ROOT.  Read by `yc--env-function' in yc-core.el, which appends the
# definition of yc_init: either the project's :init command or a call to
# yc_init_default.  A script calls yc_enter, or yc_env to handle a
# missing environment itself.

# Set up the environment for $YC_ROOT.  An init script may choose
# another build directory, so reset BUILDDIR, its entry in BBPATH and
# the working directory to the root.
yc_env() {
  yc_init "$YC_ROOT" || return
  if [ -n "$BUILDDIR" ] && [ ! "$BUILDDIR" -ef "$YC_ROOT" ]; then
    if [ -n "$BBPATH" ]; then
      BBPATH=$(printf '%s' ":$BBPATH:" \
               | sed "s|:$BUILDDIR:|:$YC_ROOT:|g;s|^:||;s|:\$||")
    fi
    BUILDDIR=$YC_ROOT
  fi
  cd "$YC_ROOT"
}

# yc_enter STATUS MESSAGE: enter the environment without output.  If
# there is none, print MESSAGE and end the script with STATUS.
yc_enter() {
  yc_env >/dev/null 2>&1 || { echo "$2"; exit "$1"; }
  cd "$YC_ROOT"
}

# Find an init script: one in the root, or the oe-init-build-env in or
# above one of the layers in conf/bblayers.conf.
yc_init_default() {
  if [ -f ./init-build-env ]; then . ./init-build-env; return; fi
  for layer in $(sed "s|\${TOPDIR}|$YC_ROOT|g" conf/bblayers.conf 2>/dev/null \
                 | grep -o '/[^" \\]*'); do
    dir=$layer
    while [ -n "$dir" ] && [ "$dir" != / ]; do
      if [ -f "$dir/oe-init-build-env" ]; then
        . "$dir/oe-init-build-env" "$YC_ROOT"; return
      fi
      dir=$(dirname "$dir")
    done
  done
  return 1
}
