# BaseOS

> [!NOTE]
> This project is vibe coded: nearly all of the code is written by AI (Claude). It is a hobby project, so use it at your own risk.

A ComputerCraft system for controlling and monitoring a whole Minecraft base in All the Mods 10. So far it can install itself, keep every computer up to date, notice when one goes missing, and run farms depending on the AE2 stock. See [CLAUDE.md](CLAUDE.md) for the project brief.

## Installing

Every computer has to be an advanced one and needs a modem that reaches the server, ideally an ender modem. Install the server first, then the other devices, always with the same command:

```
wget run https://raw.githubusercontent.com/therealironduck/baseos/main/install.lua
```

It asks for the type (`server`, `farm`, `storage`, `client` or `pocket`) and a name. To skip the questions, add them to the end: `... install.lua client "Mob farm"`. The server downloads from GitHub, all other devices from the server.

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

A farm computer switches one redstone signal. Everything about it can be set on its own screen, from the server or from a pocket computer: click `FARMS` there, then the farm. Changes show up everywhere at once.

A new farm is switched off. Choose its output, then click `TURN ON`. After a restart or an update, it continues the way it was.

| Setting | What it does |
|---|---|
| Output | The side of the computer with the redstone signal, or a side of a Redstone Relay on a wired modem |
| Inverted | The signal is on while the farm is stopped. A computer that is turned off gives no signal, so such a farm then runs |
| Signal | Steady, or pulses with their own on and off times |
| Stock rules | When the farm is needed, see below. Without a rule, it always runs while it is switched on |
| Measure | What counts as production: the change of the AE2 stock, or everything that arrives in a chest or drawer on a wired modem |
| Monitor | Where the farm shows its state: monitors that touch the computer, one on a wired modem, or none. Monitors only display, they do not react to touches |
| Updates | Automatic, or ask first. Then type `approve <id>` on the server for every update |

If a farm cannot reach its output, for example because the relay is gone, it shows an error and the server raises an alert. A farm that is offline cannot be changed, and nothing is saved for later.

### Stock rules

With a rule, a farm runs only while AE2 is low on something. That needs one computer of the type `storage` with an ME Bridge from Advanced Peripherals, attached directly or by wired modem. The bridge needs power and a channel.

Then click `Add item`, on any screen that shows the farm, and type a part of the item's name. A full ID such as `minecraft:bone` also works for items that are not in stock. Each item has two amounts: the farm starts below the first one and runs until the second one is reached. With several items, choose whether one low item is enough or all of them have to be low.

The storage computer sends the amounts straight to the farms, so the rules keep working while the server is down. If a farm hears no amount for two minutes, it stops and the server raises an alert. `Stock unknown` changes that to staying as it was, or to running.

The production per hour is the average of the last ten minutes. The AE2 stock only shows what is left after everything that was used, so a chest is more accurate. Items taken out of a chest don't count, but a pipe that empties it quickly hides some of them.

A `rollback` to a version from before stock rules ignores them: farms that are switched on then run all the time.

If there are several storage computers, only the one with the lowest ID is used. To replace it, type `forget <id>` for the old one.

The name and the update setting exist on every computer. Click it in the `DEVICES` list.

## Pocket computers

Install one as `pocket` and pair it like any other computer. It needs an ender modem to work everywhere, also in other dimensions.

Its home screen shows whether everything is fine. `FARMS` lists all farms, those with problems first. Click one to turn it on or off and to change its settings.

What it may change depends on the player it belongs to, see below. If one gets lost, type `forget <id>` on the server, and it can no longer do anything. All commands go through the server, so nothing can be controlled from a pocket computer while the server is down. The farms themselves keep running.

## Players and access

At first, everybody can use the server's screen, and every paired pocket computer can control every farm. To change that, click `ACCESS` on the server, choose an admin password and enter your Minecraft name. You are then the first admin. From then on:

- **The server's screen is locked.** It still shows all computers and farms, but everything else needs the password: type it and press Enter. It locks again after five minutes without input, after a restart, or when you click `LOCK`. While it is locked, Ctrl+T does nothing.
- **Pocket computers need a player.** `ACCESS` lists those without one. Until you choose a player, they only show the state of the base.

Admins may do everything. Other players need a role, in one room or in all of them, and if you like only for some time. Click a player in `ACCESS` and then `Add role`. These roles exist at first, and you can change them or add your own:

| Role | Enter rooms | Switch farms | Change settings |
|---|---|---|---|
| Guest | yes | | |
| Member | yes | yes | |
| Builder | yes | yes | yes |

Nothing uses `Enter rooms` yet, doors follow later. Players with several roles may do everything that one of them allows.

Add rooms in `ACCESS` as well. To put a farm into one, open the farm on the server and choose its `Room`. Farms without a room are only open to players whose role counts for all rooms.

Farm computers are not locked yet, so whoever stands in front of one can still use it.

**Forgotten password:** in the folder of your Minecraft world, delete `computercraft/computer/<id of the server>/baseos/data/access.tbl` and restart the server computer. This also removes all players, roles and rooms. Do the same if the server says that this file is damaged, or restore it from a backup.

A `rollback` to a version from before players ignores all of this until you update again.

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
