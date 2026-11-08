#!/bin/bash
# Checks the output format of ramtop mem and ramtop list. Never runs kill.
set -euo pipefail
bin=${1:-ramtop/ramtop}

"$bin" mem | grep -Eq '^mem	[0-9]+\.[0-9]	[0-9]+	[0-9]+$'
list=$("$bin" list)
grep -Eq '^clk	[0-9]+	[0-9]+$' <<<"$list"
grep -Eq '^p	[0-9]+	[0-9]+	[0-9]+	[01]	.+$' <<<"$list"
if "$bin" bogus 2>/dev/null; then echo "bad command was accepted" >&2; exit 1; fi
echo "ramtop smoke test passed"
