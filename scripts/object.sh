# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Helpers for everything that inspects vmlinux or a module.
# Read by `yc--object-preamble' in yc-kernel.el, which sets first:
#   OBJDUMP READELF ADDR2LINE NM  the cross tools
#   KSRC KB                       the kernel source and build directories
#   YC_MAPS                       lines "RECORDED=REAL": where a directory
#                                 named in debug info really is

# yc_syms OBJ NAME FUZZY: print "ADDR SECTION SIZE NAME" for each function
# symbol called NAME (or NAME.suffix when FUZZY is 1).
yc_syms() {
  "$OBJDUMP" -t "$1" 2>/dev/null | awk -v n="$2" -v fz="$3" '
    { f = 0; for (i = 2; i < NF; i++) if ($i == "F") { f = i; break } }
    f && ($NF == n || (fz == 1 && index($NF, n ".") == 1)) \
      { print $1, $(f+1), $(f+2), $NF }'
}

# yc_rel OBJ: true for a relocatable object, which a module is.
yc_rel() { "$READELF" -h "$1" 2>/dev/null | grep -q 'REL (Reloc'; }

# yc_debug OBJ: true if OBJ has line number information.
yc_debug() { "$READELF" -S "$1" 2>/dev/null | grep -q '\.debug_line'; }

# yc_pfx PATH: set YC_PFX to the objdump options that make -S find the
# source for debug-info PATH, by trying each rewrite in YC_MAPS.
yc_pfx() {
  YC_PFX=
  while IFS='=' read -r to from; do
    case "$1" in
      "$to"/*)
        if [ -e "$from${1#"$to"}" ]; then
          n=$(printf %s "$to" | tr -cd / | wc -c)
          YC_PFX="--prefix=$from --prefix-strip=$((n))"
          return
        fi ;;
    esac
  done <<EOF
$YC_MAPS
EOF
}
