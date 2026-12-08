#!/bin/sh
# Exercise the same logical timeline at different output rates, slow motion
# and Qt's own timer fallback. All are private offscreen test processes.
set -eu
for hz in 60 75 144; do
    QSRS_ANIMATION_HZ=$hz "$@"
done
QSRS_ANIMATION_HZ=75 QSRS_SLOW=3 "$@"
QSRS_QT_ANIMATION_TIMER=1 "$@"
