# A 60 Hz headless KWin shows the slide. $1 = qs-rs, $2 = qml.
command -v kwin_wayland >/dev/null || { echo "needs a headless KWin (kwin_wayland)"; exit 77; }
out=$(mktemp -d)
QSRS_NEST_W=800 QSRS_NEST_H=600 QSRS_NEST_ROOT=$out/nest sh scripts/nested.sh "$out/shot.png" 9 sh -c '
  "$1" -p "$2" >"$3/run.log" 2>&1; echo $? >"$3/rc"' sh "$(realpath "$1")" "$(realpath "$2")" "$out" >/dev/null 2>&1
grep -h "built in" "$out/run.log" || tail -5 "$out/run.log"
rc=$(cat "$out/rc" 2>/dev/null || echo 1)
rm -rf -- "$out"; exit "$rc"
