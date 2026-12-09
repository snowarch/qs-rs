#!/bin/sh
exec sh "$(dirname "$0")/../networking-reconnect/wrap.sh" "$@"
