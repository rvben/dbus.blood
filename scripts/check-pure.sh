#!/bin/sh
# Refuses I/O, clocks, randomness and native code in the package `dbus`. The compiler does not enforce
# `caps: []` for a workspace member.
set -eu
cd "$(dirname "$0")/.."

files=$(find dbus -name '*.blood' -type f ! -name '*_tests.blood')
[ -n "$files" ] || { echo "check-pure: no files" >&2; exit 1; }
# Comments are ignored.
# shellcheck disable=SC2016
found=$(echo "$files" | xargs awk '
	{
		line = $0
		sub(/\/\/.*/, "", line)
		if (line ~ /std\.(sys|os|perf|tasks|sync|Unsafe|ffi)([^A-Za-z0-9_]|$)|extern service|(^|[^A-Za-z0-9_])provide([^A-Za-z0-9_]|$)|ffi:/)
			print FILENAME ":" FNR ": " $0
	}')
[ -z "$found" ] || { echo "$found"; echo "check-pure: refused" >&2; exit 1; }
