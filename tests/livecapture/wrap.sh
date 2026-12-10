#!/bin/sh
command -v kwin_wayland >/dev/null || { echo "needs a headless KWin"; exit 77; }
python3 -c 'import PIL' 2>/dev/null || { echo "needs Pillow"; exit 77; }
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
qs=$(realpath "$1"); qml=$(realpath "$2")
QSRS_EXTRA_ENV="LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe LP_NUM_THREADS=2 QSRS_CAPTURE_ROOT=$out" \
    QSRS_NEST_W=800 QSRS_NEST_H=600 QSRS_NEST_ROOT="$out/nest" \
    sh scripts/nested.sh "$out/shot.png" 7 sh -c '"$1" -p "$2"; echo EXIT=$?' sh "$qs" "$qml" >"$out/log" 2>&1
grep LIVE_CAPTURE "$out/log"
if ! grep -qx 'EXIT=0' "$out/log" || ! grep -q LIVE_CAPTURE_PASS "$out/log"; then
    tail -40 "$out/log"
    exit 1
fi
python3 - "$out" <<'PY'
from pathlib import Path
from PIL import Image
import sys
p = Path(sys.argv[1])
for name, expected in {'live': (0,255,0), 'late': (255,0,255), 'replacement': (255,255,0)}.items():
    im = Image.open(p / (name + '.png')).convert('RGB')
    for y in (60,180):
        for x in (60,180,300):
            actual = im.getpixel((x,y))
            assert max(abs(a-b) for a,b in zip(actual,expected)) <= 3, (name,x,y,actual,expected)
print('All six live material captures, late change and source replacement PASS')
PY
