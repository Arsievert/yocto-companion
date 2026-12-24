# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# List what the kernel indexes are built from.
# Read by `yc--index-script' in yc-kernel.el, which sets first:
#   KBUILD      the kernel build directory
#   WORK_BASE   the directory holding the machine's recipe workdirs
#   EXTRA_DIRS  more directories to search for modules, space-separated
# Prints @@yc-section NAME lines, each followed by that section's data.
# The "end" section shows that the script finished.

echo '@@yc-section modules'
# Every built .ko, without the copies packaging makes.  Under
# packages-split, only the -dbg packages are kept: their modules are
# not stripped.
modules=$(find "$WORK_BASE" $EXTRA_DIRS \
  \( -type d \( -name image -o -name package -o -name sysroot-destdir \
     -o -name 'recipe-sysroot*' -o -name rootfs -o -name 'pkgdata*' \
     -o -name 'deploy-*' -o -name temp -o -name .git \) -prune \) \
  -o \( -path '*/packages-split/*' ! -path '*/packages-split/*-dbg*' -prune \) \
  -o -name '*.ko' -type f -print 2>/dev/null)
printf '%s\n' "$modules"
# The directories of the out-of-tree modules.
module_dirs=$(printf '%s\n' "$modules" | grep -v "^$KBUILD/" | sed 's,/[^/]*$,,' | sort -u)

echo '@@yc-section config'
cat "$KBUILD/.config" 2>/dev/null

echo '@@yc-section symvers'
for symvers in "$KBUILD/Module.symvers" \
    $(for dir in $module_dirs; do echo "$dir/Module.symvers"; done); do
  [ -f "$symvers" ] && awk -F'\t' '{print $2 "\t" $3 "\t" $4}' "$symvers"
done

echo '@@yc-section aliases'
grep -r --include='*.mod.c' '^MODULE_ALIAS(' "$KBUILD" $module_dirs 2>/dev/null \
  | sed 's,^.*/\([^/]*\)\.mod\.c:MODULE_ALIAS("\(.*\)");.*$,\1 \2,'

echo '@@yc-section end'
