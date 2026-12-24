# Copyright (C) 2026 Austin Sievert
# SPDX-License-Identifier: GPL-3.0-or-later

# List the task logs and source directories of a built recipe.
# Read by `yc-nav--task-logs-script' in yc-nav.el, which sets WORKDIR,
# the work directory of the recipe.  Logs are listed newest first.

cd "$WORKDIR/temp" 2>/dev/null || exit 0

echo '@@yc-section logs'
ls -tL 2>/dev/null | grep -E '^log\.do_[A-Za-z0-9_]+$'

echo '@@yc-section dirs'
ls -d "$WORKDIR"/sources/*/ "$WORKDIR"/*build*/ "$WORKDIR"/git/ 2>/dev/null

echo '@@yc-section end'
