# ram-omarchy-widget

A system monitor for the Omarchy bar: CPU, RAM, disk, and network, with a task
manager. It uses the same style as the battery widget. A small C program,
`ramtop`, reads `/proc` and `/sys` and kills processes.

![Bar widget](assets/bar.png)

![Panel, Simple view](assets/panel.png)

![Panel, Detail view with the RAM lens](assets/panel-detail.png)

## Features

- In the bar: the RAM percentage and four thin bars for CPU, RAM, disk busy
  time, and network download. The percentage color shows how much RAM is in
  use: green below 60%, amber from 60%, red from 85%. Point at it to see CPU and
  RAM.
- A panel with four tiles: **CPU**, **RAM**, **Disk**, and **Net**. Each tile
  shows the value now, a short line of detail, and a history graph.
- The tile you select is the **lens**. The process list sorts by that resource
  and shows each row's share of it. The Net lens sorts by RAM, because network
  use per process needs root.
- Processes are **grouped by app**, so 13 Firefox tabs are one row with
  **Kill 13**. Click a group, or press Enter, to see its processes.
- **Search** by name, user, or PID, with filters (see below), and filter chips:
  Group by app, Only mine, Heavy (the limit follows the lens), and Killable.
- **Simple** and **Detail** views in the same panel. Detail makes the tiles
  larger, adds PID, thread, and CPU or RAM columns, and opens a lens panel:
  - CPU: a heatmap of each core over time, and the load average.
  - RAM: where your RAM goes (the five largest apps; click one to search for
    it), cache, and swap.
  - Disk: mount use and the processes reading or writing now.
  - Net: every interface with its address, download, and upload.
- A key that kills the process with the most RAM, then shows a notification.

Left click opens the panel. Right click shows or hides the percentage. The
panel keeps your lens, view, and grouping.

## Safety

The list shows the processes of every user, but you can kill only your own.
`ramtop` never kills processes that hold your session together: Hyprland,
quickshell (the bar), Xwayland, systemd, uwsm, dbus, PipeWire, WirePlumber, the
desktop portals, hyprlock, hypridle, gnome-keyring, polkit agent, login, and
sshd. These rows show a shield, and other users' rows show a lock. Neither has a
Kill button.

Kill does not ask for confirmation. `ramtop killpid` checks each PID again at
the moment it kills, because the list can be two seconds old.

To change the protected list, edit `PROTECTED` in [ramtop/ramtop.c](ramtop/ramtop.c), then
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
o.rebind("SUPER + CTRL + ALT + R", "System monitor", "omarchy-shell shell toggle ram.widget")
```

`SUPER + CTRL + ALT + R` is "Show reminders" in Omarchy by default.
`o.rebind` replaces it.

Keys in the panel:

| Key | Action |
|---|---|
| 1, 2, 3, 4 | Lens: CPU, RAM, Disk, Net |
| Left, Right | Previous or next lens |
| Up, Down | Select a row |
| Enter, Space | Open or close an app group |
| Delete, x | Kill the selected process, or every killable process of the app |
| / | Search; Enter or Down goes back to the list, Esc clears |
| g | Group by app on or off |
| m | Only my processes on or off |
| v | Simple or Detail view |
| Tab | Next panel in the bar |
| Esc | Close |

### Search filters

Words match the process name, user, or PID. You can add filters:

| Filter | Shows |
|---|---|
| `cpu>5` | Processes above 5% CPU (`<`, `>=`, `<=`, `=` also work) |
| `mem>500m`, `ram>1g` | Processes above 500 MB or 1 GB of RAM (no unit means MB) |
| `io>1m` | Processes reading or writing more than 1 MB/s |
| `threads>20` | Processes with more than 20 threads |
| `user:root` | Processes of a user |
| `state:r` | Processes in a state (R running, S sleeping, D disk wait) |
| `pid:42` | PIDs that start with 42 |
| `is:mine`, `is:killable`, `is:protected` | What the name says |

## How it works

`ramtop` commands:

| Command | Output |
|---|---|
| `ramtop mem` | `mem <percent> <used kB> <total kB>`, from `/proc/meminfo` (MemTotal minus MemAvailable) |
| `ramtop list` | The `mem` line, `clk`, then `p` lines for your processes (the format of version 1) |
| `ramtop stats` | System counters, one record a line: `mem`, `memx`, `clk`, `cpu` (all cores and each core), `load`, `freq`, `temp`, `disk`, `mount`, `net`, `route`, `addr` |
| `ramtop snap` | `stats`, then a `proc` line for each process of every user |
| `ramtop kill` | Sends SIGKILL to your process with the largest RSS that is not protected |
| `ramtop killpid PID...` | Sends SIGKILL to each PID that is yours and not protected; prints `killed` or `refused` for each |

The field order of each record is at the top of
[plugin/Model.js](plugin/Model.js). `ramtop` prints raw counters (CPU ticks,
bytes); `Model.js` turns two samples into rates.

When the panel is closed, the bar runs `ramtop stats` every 3 seconds. The open
panel runs `ramtop snap` every 2 seconds. The graphs keep the last 60 samples.

- **CPU** is the change in CPU ticks between two samples. For a process, it is
  a percentage of all cores, the same as Windows Task Manager.
- **RAM** is resident memory (RSS) for each process. Shared pages count in
  each process that maps them, so the column can add up to more than the RAM
  in use.
- **Disk** is the bytes read and written by whole disks (not partitions, loop,
  or zram devices). Busy is the time the busiest disk was working. For a
  process, it is storage I/O from `/proc/<pid>/io`, which only your own
  processes let you read.
- **Net** is the interface with the default route.

## Development

```bash
make test   # Model.js unit tests with Node, and a smoke test of every ramtop command
make look   # render the panel offscreen with live data and save screenshots
```

The smoke test never kills a process. `make look` drives the panel with key
actions, checks the results, and saves screenshots to `/tmp/ram-widget-look`
(set `OUT=` to change it). Kill requests in it are recorded, never sent.

## License

MIT
