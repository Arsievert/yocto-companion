# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Disassemble one function of an object.
# Read by `yc-disasm--script' in yc-disasm.el, after object.sh, with:
#   obj    the object file
#   sym    the function
#   fuzzy  1 to take the NAME.suffix clones the compiler makes as well
#   whole  1 to dump the whole object when no symbol matches
# Prints @@yc- marker lines between pieces of objdump output.

[ -f "$obj" ] || { echo "@@yc-error no such file: $obj"; exit 0; }
yc_debug "$obj" || echo '@@yc-nodebug'
relocatable=; yc_rel "$obj" && relocatable=1
syms=$(yc_syms "$obj" "$sym" $fuzzy)

# dump OPTIONS...: the disassembly objdump prints with OPTIONS.
dump() {
  "$OBJDUMP" -dSlr $YC_PFX "$@" "$obj" 2>/dev/null | sed '1,/^Disassembly of section/d'
}

# sample OPTIONS...: set YC_PFX from the source file of one address.
sample() {
  where=$("$ADDR2LINE" -e "$obj" "$@" 2>/dev/null | head -1)
  yc_pfx "${where%:*}"
}

if [ -z "$syms" ]; then
  echo '@@yc-nosym'
  if [ $whole = 1 ]; then
    where=$("$OBJDUMP" -dl "$obj" 2>/dev/null | grep -m1 '^/.*:[0-9]')
    yc_pfx "${where%:*}"
    echo '@@yc-whole'
    dump
  fi
  exit 0
fi

# Select by address range, not by name: static functions can share a
# name, and the symbol table has the aliases and clones that matching
# by name misses.  A symbol without a size can only be selected by name.
printf '%s\n' "$syms" | while read -r addr section size name; do
  echo "@@yc-sym $name $addr $section $size"
  if [ $((0x$size)) -eq 0 ]; then
    YC_PFX=; dump --disassemble="$name"
  else
    end=$(printf '%x' $((0x$addr + 0x$size)))
    if [ -n "$relocatable" ]; then
      sample -j "$section" 0x$addr
    else
      sample 0x$addr
    fi
    dump -j "$section" --start-address=0x$addr --stop-address=0x$end
  fi
done
