#!/bin/sh
exec sh tests/lib/private-bus.sh "$(dirname "$0")/mock.py" "$@"
