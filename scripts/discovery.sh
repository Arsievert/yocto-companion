# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Find the kernel, the cross tools and the host tools of a build.
# Read by `yc--discovery-script' in yc-core.el, which sets first:
#   YC_ROOT      the build directory (also the working directory)
#   RECIPE       the kernel recipe
#   VARS         the variables wanted from bitbake -e, as "A|B|C"
#   CROSS_TOOLS  binutils to look for under the target prefix
#   HOST_TOOLS   programs to look for on PATH
# and defines yc_env (env.sh).  Prints NAME="VALUE" lines in the style
# of bitbake -e, then @@yc-tool NAME PATH lines and an @@yc-stamp line.

out=$( (yc_env >/dev/null 2>&1 && cd "$YC_ROOT" && bitbake -e "$RECIPE" 2>/dev/null) \
       | grep -E "^(export )?($VARS)=" )

# get NAME: the value of variable NAME in $out.
get() {
  printf '%s\n' "$out" \
    | sed -n "s/^\(export \)\{0,1\}$1=\"\(.*\)\"\$/\2/p" | head -1
}

# var NAME VALUE: a line in the style of bitbake -e.
var() { printf '%s="%s"\n' "$1" "$2"; }

if [ -n "$(get STAGING_KERNEL_DIR)" ]; then
  echo '@@yc-source bitbake'
else
  # No bitbake environment: derive the same values from the layout of
  # the build directory.
  echo '@@yc-source fallback'
  tmpdir=$(ls -d "$YC_ROOT"/tmp "$YC_ROOT"/tmp-* 2>/dev/null | head -1)
  ksrc=$(ls -d "$tmpdir"/work-shared/*/kernel-source 2>/dev/null | head -1)
  artifacts=$(dirname "$ksrc")/kernel-build-artifacts
  vmlinux=$(ls -d "$tmpdir"/work/*/*/*/*/vmlinux 2>/dev/null | head -1)
  kbuild=$(dirname "$vmlinux")
  workdir=$(dirname "$kbuild")
  objdump=$(ls "$workdir"/recipe-sysroot-native/usr/bin/*/*-objdump \
               "$tmpdir"/sysroots-components/*/binutils-cross-*/usr/bin/*/*-objdump \
               2>/dev/null | head -1)
  prefix=$(basename "$objdump")
  prefix=${prefix%objdump}
  out=$(
    var STAGING_KERNEL_DIR "$ksrc"
    var S "$ksrc"
    var STAGING_KERNEL_BUILDDIR "$artifacts"
    var B "$kbuild"
    var WORKDIR "$workdir"
    var TMPDIR "$tmpdir"
    var TOPDIR "$YC_ROOT"
    var MACHINE "$(basename "$(dirname "$ksrc")")"
    var PV "$(basename "$workdir")"
    var PN "$(basename "$(dirname "$workdir")")"
    var MULTIMACH_TARGET_SYS "$(basename "$(dirname "$(dirname "$workdir")")")"
    var TARGET_PREFIX "$prefix"
    var STAGING_BINDIR_TOOLCHAIN "$(dirname "$objdump")"
    var DEPLOY_DIR_IMAGE "$(ls -d "$tmpdir"/deploy/images/* 2>/dev/null | head -1)"
    var KERNEL_VERSION "$(cat "$artifacts"/kernel-abiversion 2>/dev/null)"
    var ARCH "$(sed -n 's,^# Linux/\([a-z0-9_]*\) .*,\1,p' "$kbuild"/.config 2>/dev/null | head -1)"
  )
fi
printf '%s\n' "$out"

toolchain=$(get STAGING_BINDIR_TOOLCHAIN)
prefix=$(get TARGET_PREFIX)
tmpdir=$(get TMPDIR)
for tool in $CROSS_TOOLS; do
  for candidate in "$toolchain/$prefix$tool" \
      "$tmpdir"/sysroots-components/*/binutils-cross-*/usr/bin/*/"$prefix$tool"; do
    if [ -x "$candidate" ]; then echo "@@yc-tool $tool $candidate"; break; fi
  done
done
kbuild=$(get B)
[ -x "$kbuild/scripts/dtc/dtc" ] && echo "@@yc-tool dtc $kbuild/scripts/dtc/dtc"
for tool in $HOST_TOOLS; do
  found=$(command -v $tool 2>/dev/null) && echo "@@yc-tool $tool $found"
done
echo "@@yc-stamp $(stat -c %Y conf/local.conf 2>/dev/null)"
