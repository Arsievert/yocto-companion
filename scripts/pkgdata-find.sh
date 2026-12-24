# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Search every built package for a file.
# Read by `yc-image--pkgdata-find' in yc-image.el, which sets first:
#   PKGDATA  the pkgdata directory of the machine
#   NEEDLE   text to look for in the file lists
# Prints PACKAGE<TAB>RECIPE lines.

cd "$PKGDATA/runtime" 2>/dev/null && awk -v n="$NEEDLE" '
FNR == 1 { pn = "" }
/^PN: / { pn = $2 }
/^FILES_INFO/ && index($0, n) { print FILENAME "\t" pn; nextfile }' * 2>/dev/null | head -200
