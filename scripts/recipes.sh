# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# List the recipes and bbappends of the build.
# Read by `yc--recipes-script' in yc-layers.el, after layers.sh.

echo '@@yc-section recipes'
out=$(bitbake-layers show-recipes -f 2>/dev/null) \
  || { echo '@@yc-error bitbake-layers failed'; exit 0; }
printf '%s\n' "$out" | grep '\.bb'

echo '@@yc-section appends'
bitbake-layers show-appends 2>/dev/null

echo '@@yc-section overlayed'
bitbake-layers show-overlayed 2>/dev/null

echo '@@yc-section end'
