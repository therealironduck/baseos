# BaseOS

> [!NOTE]
> This project is vibe coded: nearly all of the code is written by AI (Claude). It is a hobby project, so use it at your own risk.

A ComputerCraft system for controlling and monitoring a whole Minecraft base in All the Mods 10. So far it can install itself, keep every computer up to date, notice when one goes missing, and switch farms on and off. See [CLAUDE.md](CLAUDE.md) for the project brief.

## Installing

Every computer has to be an advanced one and needs a modem that reaches the server, ideally an ender modem. Install the server first, then the other devices, always with the same command:

```
wget run https://raw.githubusercontent.com/therealironduck/baseos/main/install.lua
```

It asks for the type (`server`, `farm`, `client` or `pocket`) and a name. To skip the questions, add them to the end: `... install.lua client "Mob farm"`. The server downloads from GitHub, all other devices from the server.

### Several bases on one Minecraft server

Every player can run their own BaseOS server. Nobody has to agree on anything: each one has a name and a port, and computers only listen to the server they belong to.

- **Server:** the installer shows the servers it finds and suggests a free port, normally 4210. Press Enter to accept it, or type another number from 1 to 9999.
- **Other devices:** if several servers answer, the installer lists them, the nearest one first. Type the number of yours. If only one answers, it is used without asking. To skip the question, add the server's name or ID: `... install.lua client "Mob farm" "My base"`.

Run the installer again on a server to change its name or port. Its devices follow by themselves, as long as they already run a version that knows ports. Run it again on a device to move it to another server, then pair it there.

If a server computer is lost for good, run the installer again on its devices to give them a new one.

To turn an existing client into a farm, stop BaseOS on it with Ctrl+T and run the installer again with the type `farm`. It stays paired.

## Pairing

A new computer shows a line such as `pair 3 K7MF-2XQ9`. Type it on the server. From then on, both sign their messages, so other computers cannot send commands in their name. Pairing survives updates and restarts.

Unpaired computers are listed as `unpaired`. Until they are paired, they get no updates and the server ignores what they report.

## Farms

A farm computer switches one redstone signal. Everything about it can be set on its own screen or from the server: click `FARMS` there, then the farm. Changes show up on both at once.

A new farm is switched off. Choose its output, then click `TURN ON`. After a restart or an update, it continues the way it was.

| Setting | What it does |
|---|---|
| Output | The side of the computer with the redstone signal, or a side of a Redstone Relay on a wired modem |
| Inverted | The signal is on while the farm is stopped. A computer that is turned off gives no signal, so such a farm then runs |
| Signal | Steady, or pulses with their own on and off times |
| Monitor | Where the farm shows its state: monitors that touch the computer, one on a wired modem, or none. Monitors only display, they do not react to touches |
| Updates | Automatic, or ask first. Then type `approve <id>` on the server for every update |

If a farm cannot reach its output, for example because the relay is gone, it shows an error and the server raises an alert. A farm that is offline cannot be changed, and nothing is saved for later.

The name and the update setting exist on every computer. Click it in the `DEVICES` list.

## Missing computers

The server raises an alert when a computer has been silent for two minutes, and reports when it returns. Pocket computers are not watched by default, because they turn off when their owner leaves the game.

| Command | What it does |
|---|---|
| `timeout <id> <seconds>` | Changes how long this computer may be silent. `0` turns alerts off, `default` restores the default |
| `forget <id>` | Removes a computer that no longer exists. If it is still running, it has to be paired again |

## Updating

Push to `main`, then type a command on the server:

| Command | What it does |
|---|---|
| `update` | Installs the latest commit everywhere: server first, then one device per program, then the rest. Does nothing if only documentation or tests changed |
| `update force` | Same, but also accepts a version that failed before |
| `rollback` | Returns everything to the previous version |
| `approve <id>` | Lets a device update that waits for approval |
| `retry <id>` | Tries again on a device whose update failed |

A device keeps its new version only if it starts and can still receive updates. Otherwise it returns to the old one by itself. If the server or one of the first devices fails, everything returns to the old version.

To make a device wait for approval, change its setting `Updates` to `ask first`.

## Development

The commands need [just](https://just.systems), and the test bench needs tmux. CraftOS-PC, the emulator, is fetched through Nix if it is not installed.

| Command | What it does |
|---|---|
| `just test` | Runs all tests. Add part of a name to run only matching ones, e.g. `just test rollback`, or of a file, e.g. `just test test_network` |
| `just run` | Starts a fresh test bench, replacing a running one |
| `just attach` | Opens the running test bench again |
| `just stop` | Stops the test bench |

### Test bench

A tmux session with a server, a farm, a client and a pocket computer, each emulated in its own pane. They install themselves from your working tree. After changing the code, type `update` on the server to roll it out, no commit needed. Every `just run` starts from empty computers.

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
