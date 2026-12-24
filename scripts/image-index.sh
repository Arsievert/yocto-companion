# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# Read what the image index is built from.
# Read by `yc-image--script' in yc-image.el, which sets first:
#   WORKDIR  the work directory of the image recipe
#   PKGDATA  the pkgdata directory of the machine
#   DEPLOY   DEPLOY_DIR_IMAGE
#   IMAGE    the image recipe
#   MACHINE  the machine
# Prints @@yc-section NAME lines, each followed by that section's data.

[ -d "$WORKDIR/rootfs" ] || { echo '@@yc-error no rootfs'; exit 0; }
manifest=$(ls -t "$DEPLOY"/"$IMAGE"-"$MACHINE"*.manifest 2>/dev/null | head -1)
[ -n "$manifest" ] || manifest=$(ls -t "$DEPLOY"/"$IMAGE"-*.manifest 2>/dev/null | head -1)

echo '@@yc-section manifest'
[ -n "$manifest" ] && cat "$manifest"

echo '@@yc-section roots'
cat "$WORKDIR/image_initial_manifest" 2>/dev/null

# The packaging data of each installed package, as
# FILE<TAB>VARIABLE<TAB>OVERRIDE<TAB>VALUE.
echo '@@yc-section pkgdata'
[ -n "$manifest" ] && ( cd "$PKGDATA/runtime-reverse" 2>/dev/null && awk '
{ i = index($0, ": "); if (!i) next
  k = substr($0, 1, i - 1); v = substr($0, i + 2)
  j = index(k, ":"); b = j ? substr(k, 1, j - 1) : k
  if (b ~ /^(PN|PV|PKG|RDEPENDS|RRECOMMENDS|RPROVIDES|FILES_INFO|pkg_postinst|pkg_postinst_ontarget|SUMMARY)$/)
    print FILENAME "\t" b "\t" (j ? substr(k, j + 1) : "") "\t" v }
' $(awk '{print $1}' "$manifest") 2>/dev/null )

# Every file and symlink of the root filesystem, as PATH<TAB>LINK-TARGET.
echo '@@yc-section rootfs'
( cd "$WORKDIR/rootfs" && find . -mindepth 1 \( -type f -o -type l \) -printf '%P\t%l\n' )

echo '@@yc-section end'
