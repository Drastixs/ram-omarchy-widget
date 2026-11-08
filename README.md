# ram-omarchy-widget

A RAM widget for the Omarchy bar, with a mini task manager. It uses the same
style as the battery widget. A small C program, `ramtop`, reads `/proc` and
kills processes.

![Bar widget](assets/bar.png)

![Task manager panel](assets/panel.png)

## Features

- RAM chip icon and percentage in the bar. The color shows how much RAM is in
  use: green below 60%, amber from 60%, red from 85%.
- A panel with RAM used of total, a usage bar, and your 14 largest processes
  with name, CPU, RAM, and a **Kill** button. Kill does not ask for
  confirmation.
- A key that kills the process with the most RAM in about 30 ms, then shows a
  notification.

Left click opens the panel. Right click shows or hides the percentage.

## Safety

`ramtop` only kills processes of your own user. It never kills processes that
hold your session together: Hyprland, quickshell (the bar), Xwayland, systemd,
uwsm, dbus, PipeWire, WirePlumber, the desktop portals, hyprlock, hypridle,
gnome-keyring, polkit agent, login, and sshd. The panel shows these processes
dimmed, with no Kill button.

To change this list, edit `PROTECTED` in [ramtop/ramtop.c](ramtop/ramtop.c), then
run `make install`.

## Requirements

- Omarchy with the quickshell bar
- `cc` (gcc or clang), `make`, `jq`
- `notify-send` for the kill notification

## Install

```bash
git clone https://github.com/Drastixs/ram-omarchy-widget.git
cd ram-omarchy-widget
scripts/install.sh
```

The install script:

1. Builds `ramtop` and installs it to `~/.local/bin/ramtop`.
2. Symlinks the plugin into `~/.config/omarchy/plugins/ram.widget`.
3. Adds the widget to the bar, to the left of the battery. It makes a backup of
   `shell.json` first.

`scripts/uninstall.sh` reverses these steps.

## Key bindings

The install script does not change your key bindings. Add these lines to
`~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + ALT + R", "Kill top RAM process", "/home/<you>/.local/bin/ramtop kill")
o.rebind("SUPER + CTRL + ALT + R", "RAM task manager", "omarchy-shell shell toggle ram.widget")
```

`SUPER + CTRL + ALT + R` is "Show reminders" in Omarchy by default.
`o.rebind` replaces it.

Keys in the panel:

| Key | Action |
|---|---|
| Up, Down | Select a process |
| Left, Right | Sort by CPU or RAM |
| Enter, Delete | Kill the selected process |
| Esc | Close |

You can also click the CPU or RAM header to sort.

## How it works

`ramtop` has three commands:

| Command | Output |
|---|---|
| `ramtop mem` | `mem <percent> <used kB> <total kB>`, from `/proc/meminfo` (MemTotal minus MemAvailable) |
| `ramtop list` | The `mem` line, `clk <ticks per second> <CPUs>`, then `p <pid> <CPU ticks> <RSS kB> <protected> <name>` for each of your processes |
| `ramtop kill` | Sends SIGKILL to your process with the largest RSS that is not protected |

The bar runs `ramtop mem` every 3 seconds. The open panel runs `ramtop list`
every 2 seconds. CPU is the change in CPU ticks between two samples, as a
percentage of all cores, the same as Windows Task Manager.

RAM is resident memory (RSS) for each process. Shared pages count in each
process that maps them, so the column can add up to more than the RAM in use.

## Development

```bash
make test
```

This runs the `Model.js` unit tests with Node and a smoke test of `ramtop`. The
smoke test never kills a process.

## License

MIT
