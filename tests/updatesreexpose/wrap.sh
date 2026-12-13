#!/bin/sh
# Real frame-callback occlusion, in an isolated Niri nested in headless KWin.
set -eu
for command in kwin_wayland niri grim; do
    command -v "$command" >/dev/null || { echo "needs $command"; exit 77; }
done
root=$(mktemp -d "${TMPDIR:-/tmp}/qs-reexpose.XXXXXX")
trap 'rm -rf "$root"' EXIT
out=$(QSRS_NEST_ROOT=$root/nest QSRS_NEST_W=800 QSRS_NEST_H=600 QSRS_NIRI_WAIT=1 \
    sh scripts/nested-niri.sh "$root/shot.png" 6 "$1" -n -p "$(realpath "$2")" 2>&1)
printf '%s\n' "$out" | grep -E 'FAILED|PASS re-exposure|exit status' || true
printf '%s\n' "$out" | grep -q 'PASS re-exposure resumed'
printf '%s\n' "$out" | grep -qx 'exit status 0'
