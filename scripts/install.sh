#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)
plugins=~/.config/omarchy/plugins
shell_json=~/.config/omarchy/shell.json

make -C "$repo" install

mkdir -p "$plugins"
ln -sfn "$repo/plugin" "$plugins/ram.widget"

# Put the widget just left of the battery (omarchy.power), or at the end of
# the right section when there is no battery widget.
if [ -f "$shell_json" ] && ! jq -e '.bar.layout.right // [] | map(.id) | index("ram.widget")' "$shell_json" >/dev/null; then
  cp "$shell_json" "$shell_json.bak.$(date +%s)"
  tmp=$(mktemp)
  jq '.bar.layout.right = ((.bar.layout.right // []) as $r
      | ($r | map(.id) | index("omarchy.power")) as $i
      | if $i == null then $r + [{"id": "ram.widget"}]
        else $r[:$i] + [{"id": "ram.widget"}] + $r[$i:] end)' "$shell_json" > "$tmp"
  mv "$tmp" "$shell_json"
fi

omarchy-shell -q shell rescanPlugins || true
echo "Installed ram.widget and ~/.local/bin/ramtop"
echo
echo "Add these key bindings to ~/.config/hypr/bindings.lua:"
echo '  o.bind("SUPER + ALT + R", "Kill top RAM process", "'"$HOME"'/.local/bin/ramtop kill")'
echo '  o.rebind("SUPER + CTRL + ALT + R", "RAM task manager", "omarchy-shell shell toggle ram.widget")'
