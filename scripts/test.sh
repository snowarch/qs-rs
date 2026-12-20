#!/bin/sh
# Build qs-rs and run every tests/qml/*.qml (or the given files) in an isolated env.
# A test passes when it calls Qt.exit(0) within the timeout. Exit 77 (from its wrap.sh) skips it: what it needs, a
# compositor or a system service, is not on this machine (CI); the line says what.
set -eu
cd "$(dirname "$0")/.."
# QSRS_BIN: a binary already built (CI's bundle, bin/qs); otherwise a debug build here.
if [ -n "${QSRS_BIN:-}" ]; then BIN=$QSRS_BIN; else
  cargo build -q || exit 1
  BIN=$(cargo metadata -q --format-version 1 | sed 's/.*"target_directory":"\([^"]*\)".*/\1/')/debug/qs-rs
fi
# Overrides are parent directories. Only remove this run's private children.
iso=${QSRS_ISO_ROOT:-${XDG_CACHE_HOME:-$HOME/.cache}/qs-rs/iso-test}
run=${QSRS_RUNTIME:-${TMPDIR:-/tmp}}
mkdir -p "$iso" "$run"
home_dir=$(mktemp -d "$iso/qs.XXXXXXXX")
run_dir=
cleanup() {
  rm -rf -- "$home_dir"
  if [ -n "$run_dir" ]; then rm -rf -- "$run_dir"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
run_dir=$(mktemp -d "$run/qs.XXXXXXXX")
export QSRS_ISO_ROOT="$home_dir/root" QSRS_RUNTIME="$run_dir/run"
fail=0
[ "$#" -gt 0 ] || set -- tests/qml/*.qml
for f do
  rm -rf -- "$QSRS_ISO_ROOT" "$QSRS_RUNTIME"
  mkdir -m 700 "$QSRS_RUNTIME"
  # tests/<name>/wrap.sh, when present, wraps the run (e.g. a private daemon the test talks to)
  wrap=tests/$(basename "$f" .qml)/wrap.sh; [ -f "$wrap" ] || wrap=
  rc=0
  out=$(timeout "${QSRS_TIMEOUT:-20}" scripts/iso.sh ${wrap:+sh "$wrap"} "$BIN" "$f" 2>&1) || rc=$?
  if [ $rc -eq 0 ]; then echo "PASS $f"
  elif [ $rc -eq 77 ]; then echo "SKIP $f: $(echo "$out" | tail -1)"
  else echo "FAIL $f (exit $rc)"; echo "$out" | tail -20 | sed 's/^/    /'; fail=1; fi
done
exit $fail
