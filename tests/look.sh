#!/bin/bash
# Renders SystemView offscreen with the current theme and live ramtop data,
# drives it with key actions, checks the results, and saves screenshots.
# Usage: tests/look.sh <out-dir> [ramtop-binary]
set -uo pipefail
plugin=$(realpath "$(dirname "$0")/../plugin")
out=$(realpath -m "${1:-/tmp/ram-widget-look}")
bin=$(realpath "${2:-$(dirname "$0")/../ramtop/ramtop}")
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/config"
for item in "$OMARCHY_PATH"/shell/*; do
  [[ $(basename "$item") == "shell.qml" ]] || ln -s "$item" "$work/config/$(basename "$item")"
done
cp "$plugin/Model.js" "$work/config/Model.js"
sed -e "s#@PLUGIN@#$plugin#g" -e "s#@OUT@#$out#g" -e "s#@RAMTOP@#$bin#g" "$(dirname "$0")/Harness.qml" > "$work/config/shell.qml"
QT_QPA_PLATFORM=offscreen QT_QPA_PLATFORMTHEME= QT_STYLE_OVERRIDE= \
  timeout 60 quickshell -p "$work/config" --no-color >"$work/log" 2>&1 </dev/null
grep -E "TEST|WARN|ERROR|qml:" "$work/log" | sed -E 's/^.*(TEST|WARN|ERROR)/\1/'
grep -q "TEST done all passed" "$work/log"
