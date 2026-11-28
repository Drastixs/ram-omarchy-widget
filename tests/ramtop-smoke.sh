#!/bin/bash
# Checks the output format of every ramtop command. Never kills anything:
# killpid is only given pids it must refuse.
set -euo pipefail
bin=${1:-ramtop/ramtop}

"$bin" mem | grep -Eq '^mem	[0-9]+\.[0-9]	[0-9]+	[0-9]+$'
list=$("$bin" list)
grep -Eq '^clk	[0-9]+	[0-9]+$' <<<"$list"
grep -Eq '^p	[0-9]+	[0-9]+	[0-9]+	[01]	.+$' <<<"$list"

stats=$("$bin" stats)
grep -Eq '^memx	[0-9]+	[0-9]+	[0-9]+	[0-9]+	[0-9]+$' <<<"$stats"
grep -Eq '^cpu	all	[0-9]+	[0-9]+	[0-9]+	[0-9]+$' <<<"$stats"
grep -Eq '^cpu	0	[0-9]+	[0-9]+	[0-9]+	[0-9]+$' <<<"$stats"
grep -Eq '^load	[0-9.]+	[0-9.]+	[0-9.]+$' <<<"$stats"
if grep -q '^proc' <<<"$stats"; then echo "stats printed processes" >&2; exit 1; fi

snap=$("$bin" snap)
# pid ppid mine protected state nice threads ticks rss read write user name
grep -Eq '^proc	[0-9]+	[0-9]+	[01]	[01]	[A-Za-z]	-?[0-9]+	[0-9]+	[0-9]+	[0-9]+	-?[0-9]+	-?[0-9]+	[^	]+	.+$' <<<"$snap"
grep -Eq "^proc	[0-9]+	[0-9]+	1	" <<<"$snap"  # at least one of our own

out=$("$bin" killpid 1 nope 999999999 2>&1 || true)
[ "$(grep -c '^refused' <<<"$out")" = 3 ] || { echo "killpid did not refuse: $out" >&2; exit 1; }
if grep -q '^killed' <<<"$out"; then echo "killpid killed something" >&2; exit 1; fi

if "$bin" bogus 2>/dev/null; then echo "bad command was accepted" >&2; exit 1; fi
echo "ramtop smoke test passed"
