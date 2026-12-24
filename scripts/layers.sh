# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# List the layers of the build.
# Read by `yc--layers-script-head' in yc-layers.el, inside the bitbake
# environment.  Prints what bitbake-layers show-layers prints, then a
# "PATH REALPATH" line per layer.

echo '@@yc-section layers'
layers=$(bitbake-layers show-layers 2>/dev/null)
printf '%s\n' "$layers"

echo '@@yc-section realpaths'
printf '%s\n' "$layers" | awk '$2 ~ /^\// { print $2 }' | while read -r layer; do
  echo "$layer $(readlink -f "$layer" 2>/dev/null)"
done
