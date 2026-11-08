#!/bin/bash
set -euo pipefail

shell_json=~/.config/omarchy/shell.json

if [ -f "$shell_json" ]; then
  cp "$shell_json" "$shell_json.bak.$(date +%s)"
  tmp=$(mktemp)
  jq '.bar.layout |= with_entries(.value |= map(select(.id != "ram.widget")))' "$shell_json" > "$tmp"
  mv "$tmp" "$shell_json"
fi

rm -f ~/.config/omarchy/plugins/ram.widget ~/.local/bin/ramtop
omarchy-shell -q shell rescanPlugins || true
echo "Removed ram.widget and ~/.local/bin/ramtop"
echo "Remove the ramtop key bindings from ~/.config/hypr/bindings.lua yourself."
