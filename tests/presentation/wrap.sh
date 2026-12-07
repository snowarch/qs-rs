command -v kwin_wayland >/dev/null || { echo "needs a headless KWin"; exit 77; }
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
qs=$(realpath "$1"); qml=$(realpath "$2")
QSRS_EXTRA_ENV="LIBGL_ALWAYS_SOFTWARE=1 GALLIUM_DRIVER=llvmpipe LP_NUM_THREADS=2" QSRS_NEST_W=800 QSRS_NEST_H=600 QSRS_NEST_ROOT="$out/nest" sh scripts/nested.sh "$out/shot.png" 6 sh -c '
  "$1" -p "$2" >"$3/run.log" 2>&1 & app=$!
  trap '\''kill "$app" 2>/dev/null; wait "$app" 2>/dev/null || true'\'' EXIT
  for i in $(seq 40); do
    if "$1" frames start-presentation "$3/frames.log" -p "$2" >"$3/start.log" 2>&1 && grep -q "frame meter on" "$3/start.log"; then break; fi
    sleep 0.1
  done
  sleep 3.5
  "$1" frames stop -p "$2" >"$3/stats.json" 2>&1
' sh "$qs" "$qml" "$out" >/dev/null 2>&1
python3 - "$out" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
stats = json.loads((p / 'stats.json').read_text())
assert any(w['closed'] and w['frames'] > 0 for w in stats['windows']), stats
start = (p / 'start.log').read_text()
if 'presentation feedback unavailable' in start:
    print('closed-window stats PASS; presentation protocol unavailable in test compositor')
    sys.exit(0)
assert 'presentation feedback enabled' in start, start
events = [json.loads(line) for line in (p / 'frames.log.presentation.jsonl').read_text().splitlines()]
presented = [e for e in events if e['event'] == 'presented']
assert len(presented) > 5, events[:8]
assert all(e['clock_id'] is not None and e['nanoseconds'] < 1_000_000_000 for e in presented)
assert events[-1]['event'] == 'capture_status' and events[-1]['stopped'] and events[-1]['dropped'] == 0, events[-1]
print(f'closed-window stats PASS; {len(presented)} compositor presentation events PASS')
PY
