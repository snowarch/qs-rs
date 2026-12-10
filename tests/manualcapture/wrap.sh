#!/bin/sh
# Real RHI textures under a private software Wayland compositor.
command -v kwin_wayland >/dev/null || { echo "needs a headless KWin"; exit 77; }
python3 -c 'import PIL' 2>/dev/null || { echo "needs Pillow"; exit 77; }
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
qs=$(realpath "$1"); qml=$(realpath "$2")
QSRS_EXTRA_ENV="LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe LP_NUM_THREADS=2 QSRS_CAPTURE_ROOT=$out" \
    QSRS_NEST_W=800 QSRS_NEST_H=600 QSRS_NEST_ROOT="$out/nest" \
    sh scripts/nested.sh "$out/shot.png" 7 sh -c '"$1" -p "$2"; echo EXIT=$?' sh "$qs" "$qml" >"$out/log" 2>&1
grep MANUAL_CAPTURE "$out/log"
if ! grep -qx 'EXIT=0' "$out/log" || ! grep -q MANUAL_CAPTURE_PASS "$out/log"; then
    tail -40 "$out/log"
    exit 1
fi
python3 - "$out" <<'PY'
from pathlib import Path
from PIL import Image
import sys
p = Path(sys.argv[1])
for name, expected in {'manual': (0,255,0), 'live': (255,0,0), 'followup': (255,0,255), 'replacement': (255,255,0)}.items():
    im = Image.open(p / (name + '.png')).convert('RGB')
    actual = im.getpixel((im.width // 2, im.height // 2))
    assert max(abs(a - b) for a,b in zip(actual, expected)) <= 2, (name, actual, expected)
print('Manual, live, completion follow-up and source replacement pixels PASS')
PY
