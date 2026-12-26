#!/bin/sh
# The collector runs on every allocation.
QV4_MM_AGGRESSIVE_GC=1 exec "$@"
