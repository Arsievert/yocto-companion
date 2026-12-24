# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Write compile_commands.json and .clangd for the kernel.
# Read by `yc-clangd--script' in yc-clangd.el, which sets first:
#   KSRC           the kernel source directory
#   KBUILD         the kernel build directory
#   PYTHON         the python to run the kernel's generator with
#   CLANGD_CONFIG  the contents of the .clangd file
# The Lisp appends one call of gen per out-of-tree module directory.

GEN="$KSRC/scripts/clang-tools/gen_compile_commands.py"
[ -f "$GEN" ] || { echo "@@yc-error $GEN is missing (kernel older than 5.9?)"; exit 0; }
# The generator reads the .cmd files kbuild leaves next to each object.
if [ -z "$(find "$KBUILD" -maxdepth 3 -name '.*.o.cmd' -print -quit 2>/dev/null)" ]; then
  echo '@@yc-nocmd'; exit 0
fi

# gen OUTPUT-DIR PATHS...: write both files in OUTPUT-DIR from the .cmd
# files under PATHS.
gen() {
  out=$1; shift
  "$PYTHON" "$GEN" -d "$KBUILD" -o "$out/compile_commands.json" "$@" 2>&1 \
    && printf '%s' "$CLANGD_CONFIG" > "$out/.clangd" \
    && echo "@@yc-wrote $out $(grep -c '"file"' "$out/compile_commands.json")"
}

gen "$KSRC" "$KBUILD"
