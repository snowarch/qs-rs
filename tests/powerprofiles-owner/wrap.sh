#!/bin/sh
exec sh tests/lib/private-bus.sh tests/upower/mock.py "$@"
