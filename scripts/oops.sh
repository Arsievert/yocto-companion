# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Resolve the frames of a stack trace.
# Read by `yc-oops--script' in yc-oops.el, after object.sh.  The Lisp
# appends one call of yc_frame per frame.

# yc_frame INDEX OBJ SYMBOL OFFSET LENGTH MODINFO
# Print where SYMBOL+OFFSET of OBJ is in the source, as @@yc-frame and
# @@yc-loc lines tagged with INDEX.  If several symbols are called
# SYMBOL, the one whose size is LENGTH is used.  MODINFO 1 adds the
# module's vermagic and srcversion.
yc_frame() {
  if [ ! -f "$2" ]; then echo "@@yc-frame $1 noobj"; return; fi
  pick=
  while read -r a sec sz name; do
    [ -z "$a" ] && continue
    [ -z "$pick" ] && pick="$a $sec $sz $name"
    if [ $((0x$sz)) -eq $(($5)) ]; then pick="$a $sec $sz $name"; break; fi
  done <<EOF
$(yc_syms "$2" "$3" 0)
EOF
  if [ -z "$pick" ]; then echo "@@yc-frame $1 nosym"; return; fi
  # From here on: $7 address, $8 section, $9 size, ${10} name.
  set -- "$1" "$2" "$3" "$4" "$5" "$6" $pick
  tgt=$(printf '%x' $((0x$7 + $4)))
  echo "@@yc-frame $1 ok ${10} $7 $8 $9 $tgt"
  yc_debug "$2" || echo "@@yc-nodebug $1"
  if yc_rel "$2"; then
    "$ADDR2LINE" -fipe "$2" -j "$8" 0x$tgt 2>/dev/null
  else
    "$ADDR2LINE" -fipe "$2" 0x$tgt 2>/dev/null
  fi | sed "s/^/@@yc-loc $1 /"
  if [ "$6" = 1 ]; then
    "$READELF" -p .modinfo "$2" 2>/dev/null \
      | sed -n "s/^.*\] *\(vermagic\|srcversion\)=/@@yc-modinfo $1 \1=/p"
  fi
}
