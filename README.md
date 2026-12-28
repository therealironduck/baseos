# BaseOS

> [!NOTE]
> This project is vibe coded: nearly all of the code is written by AI (Claude). It is a hobby project, so use it at your own risk.

A ComputerCraft system for controlling and monitoring a whole Minecraft base in All the Mods 10. So far it can install itself and keep every computer up to date. See [CLAUDE.md](CLAUDE.md) for the project brief.

## Installing

Every computer needs a modem that reaches the server, ideally an ender modem. Install the server first, then the other devices, always with the same command:

```
wget run https://raw.githubusercontent.com/therealironduck/baseos/main/install.lua
```

It asks for the type (`server`, `client` or `pocket`) and a name. To skip the questions, add them to the end: `... install.lua client "Mob farm"`. The server downloads from GitHub, all other devices from the server.

## Updating

Push to `main`, then type a command on the server:

| Command | What it does |
|---|---|
| `update` | Installs the latest commit everywhere: server first, then one device per program, then the rest |
| `update force` | Same, but also accepts a version that failed before |
| `rollback` | Returns everything to the previous version |
| `approve <id>` | Lets a device update that waits for approval |
| `retry <id>` | Tries again on a device whose update failed |

A device keeps its new version only if it starts and can still receive updates. Otherwise it returns to the old one by itself. If the server or one of the first devices fails, everything returns to the old version.

To make a device wait for approval, add `updates = "manual"` to `/baseos/device.tbl` on it and reboot.

## Development

The commands need [just](https://just.systems), and the test bench needs tmux. CraftOS-PC, the emulator, is fetched through Nix if it is not installed.

| Command | What it does |
|---|---|
| `just test` | Runs all tests. Add part of a name to run only matching ones, e.g. `just test rollback` |
| `just run` | Starts a fresh test bench, replacing a running one |
| `just attach` | Opens the running test bench again |
| `just stop` | Stops the test bench |

### Test bench

A tmux session with a server, two clients and a pocket computer, each emulated in its own pane. They install themselves from your working tree. After changing the code, type `update` on the server to roll it out, no commit needed. Every `just run` starts from empty computers.

| Key | In the selected pane |
|---|---|
| Ctrl+T | Stops the program and opens the shell |
| Ctrl+R | Restarts the computer |
| Ctrl+Q | Turns the computer off; Enter turns it on again |

Click a pane to select it. The `services` pane shows which versions the bench offers. The computers' files are in `.bench/run/<id>/computer/<id>`.

Screens always have their in-game size. All of them fit into a terminal of 103x44 or 207x23; in a smaller one, the rest moves to further tmux windows. This adjusts itself when the terminal changes.

### Tests

GitHub Actions runs the same tests for every pull request and every push to `main`.

## Server config changes

Changes to make on the Minecraft server. Players don't need to change anything.

**Required:** none so far. ATM10's default config already allows downloads from GitHub.

**Optional:**

| File | Setting | Default | Suggested | When |
|---|---|---|---|---|
| `config/computercraft-server.toml` | `computer_threads` in `[execution]` | `1` | `2` | Only if many computers respond slowly. It lets more computers run at once, but the config file warns that it can cause lag and that some mods may not work with more than 1. |
