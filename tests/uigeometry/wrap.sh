# Match qs ui's coordinates to actual pixels in niri nested in headless KWin.
command -v kwin_wayland >/dev/null || { echo "needs headless KWin"; exit 77; }
command -v niri >/dev/null && command -v grim >/dev/null || { echo "needs niri and grim"; exit 77; }
python3 -c "import PIL" 2>/dev/null || { echo "needs python3 PIL"; exit 77; }
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
qs=$(realpath "$1"); qml=$(realpath "$2")
QSRS_NIRI_WAIT=1 QSRS_NEST_W=800 QSRS_NEST_H=600 QSRS_NEST_ROOT="$out/nest" sh scripts/nested-niri.sh "$out/shot.png" 4 sh -c '
    "$1" -p "$2" >"$3/run.log" 2>&1 & app=$!
    trap '\''kill "$app" 2>/dev/null; wait "$app" 2>/dev/null || true'\'' EXIT
    sleep 3
    "$1" ui -p "$2" windows >"$3/windows.txt" 2>&1
    sleep 3
' sh "$qs" "$qml" "$out" >/dev/null 2>&1
python3 - "$out" <<'PY'
import sys
from pathlib import Path
from PIL import Image

out = Path(sys.argv[1])
im = Image.open(out / "shot.png").convert("RGB")
w, h = im.size
assert w == 800 and h >= 500, im.size
lines = (out / "windows.txt").read_text().splitlines()
for name, rgb, expected in (
    ("normal", (255, 0, 0), (350, h - 150, 200, 100)),
    ("ignore", (0, 0, 255), (300, 0, 200, 100)),
):
    line = next(line for line in lines if line.startswith("qsrs:ui-" + name + " "))
    reported = tuple(map(int, line.split()[1:5]))
    points = [(x, y) for y in range(im.height) for x in range(im.width)
              if im.getpixel((x, y)) == rgb]
    assert points, name
    x0, y0 = min(x for x, y in points), min(y for x, y in points)
    actual = (x0, y0, max(x for x, y in points) - x0 + 1, max(y for x, y in points) - y0 + 1)
    assert reported == actual == expected, (name, reported, actual, expected)
    print(name, reported, "PASS")
PY
