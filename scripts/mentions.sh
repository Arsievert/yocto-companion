# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Look for a file name in recipe directories.
# Read by `yc-image--mentions-script' in yc-image.el, which sets NAME and
# passes the directories as the positional parameters.
# Prints the files called NAME, then the metadata lines that mention it.

echo '@@yc-section named'
find -L "$@" -name "$NAME" -not -path '*/.git/*' 2>/dev/null

echo '@@yc-section mentions'
grep -RnF --include='*.bb' --include='*.bbappend' --include='*.inc' \
  --include='*.bbclass' -- "$NAME" "$@" 2>/dev/null

echo '@@yc-section end'
