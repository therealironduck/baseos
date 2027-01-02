# BaseOS

BaseOS is a server/client system written in Lua for ComputerCraft (CC:Tweaked). It controls and monitors an entire Minecraft base in the modpack All the Mods 10 (ATM10, Minecraft 1.21.1, NeoForge). Play starts at the beginning of January 2027.

Status: version one (installer, boot loader, updater, tests) works. The user confirmed installing, updating and the automatic rollback of a broken release in ATM10 on 2026-12-28. **Read [PLAN.md](PLAN.md) for the next step, its design and open questions.**

## How we work

- The user sets goals and requirements. Claude leads the implementation and decides the technical details.
- This is a hobby project for a server shared by friends. Take it seriously, but keep it fun and don't over-engineer.
- Ask when a requirement is unclear. Don't ask about implementation details.
- `main` only changes through pull requests, squash-merged, with the checks `Tests` and `commit-me` passing. Pull request titles follow Conventional Commits, e.g. `feat: add door client`. Renaming either check's job means updating the GitHub rule too.
- Keep this file current when a decision changes.

## Goals

- Control and monitor everything from anywhere: pocket computer, monitors and smart glasses (the AR goggles).
- A server room with the main server and displays for production, errors and throughput.
- One client computer per farm or function (farm, door, alarm, notification monitor, storage, ...). Each client manages its own job.
- After a client is installed and paired, everything about it can be controlled from the main server or a pocket computer. No functions or screens that exist only on the client.
- Scale to several hundred computers without having to visit them for maintenance.

## Constraints

- Unmodified ATM10 pack: no extra mods, and nothing players must install.
- The user owns the Minecraft server, so server-side config changes are allowed. Use them where they help, and list each one in README.md with file, setting, value and reason.
- Must run on CC:Tweaked. Plain Lua by default.
- Only advanced computers, pocket computers and monitors are supported.
- No web dashboard, Discord integration or other interface outside the game.
- The GitHub repository will be public. Never commit secrets, keys or PINs.
- Several players on the same Minecraft server each run their own BaseOS. They must not disturb each other, without having to agree on anything.
- Assume ender modems, AE2 and access to all dimensions from the start. About 80-90% of the system is in one dimension.

## Requirements

### Updates
- One command updates everything: server, clients, pocket computers and other devices.
- It installs the latest push to `main`, pinned to one commit so all devices run the same code. No tags or releases.
- A broken update must never require visiting computers. Each device has a small, rarely changed boot loader, keeps the previous version, checks that the new one starts properly and otherwise rolls back by itself.
- Roll out to a few devices first, then the rest. If the first ones fail, stop, keep everyone else on the old version and raise an alert with the error. Offline devices catch up when they return.
- How a device handles updates is defined per program: ordinary farms may pause for a few seconds, risky machines need approval first.
- Manual rollback is also possible.

### Offline operation
- Clients keep working when the server is down, even for a day. They store their configuration and permissions locally, buffer data and sync it later.
- Clients resume their previous state after a restart. This is configurable per client. Risky machines such as reactors stay off until confirmed.

### Clients and farms
- Client software is reusable and configurable: the same mob farm program can run several mob farms. Values such as thresholds, items and redstone sides are configuration, never hard-coded.
- A generic farm program covers the standard case, e.g. "redstone on until item X reaches amount Y". Special farms extend the base software with custom code.
- Clients can be turned on and off, report throughput and expose their settings.
- BaseOS makes automatic decisions based on configured rules, e.g. stock levels in AE2.
- Every farm has two separate switches: enabled by the player, and wanted by the rules. It runs only if both are on, so switching a farm off always wins. No timed force mode.
- If the AE2 stock level can't be read, a farm stops by default (configurable per farm) and sends an alert to the central dashboard, not to chat or glasses.
- Later: start AE2 crafting jobs from a pocket computer. Guests only get approved items, with limits.

### Events
- Modular event system: the server can publish an event such as `lockdown`, and any client (doors, alarms, ...) can react to it.
- Base-wide modes: `lockdown` for emergencies, and power saving, which turns off everything not marked essential. Each program defines whether it is essential (door security is, a mob farm isn't). No other modes planned.

### Health
- The server keeps a list of every client that has ever connected and checks their health. A missing client raises an alert after 2 minutes, adjustable per device. Pocket computers are only watched on request, because they turn off when their owner leaves the game.

### Notifications
- A notification center with configurable routing per alert: smart glasses, in-game chat (e.g. reactor emergency), pocket computers and notification monitors placed around the base.

### Players and access
- Two admins with full rights, the user included. They may remove each other; do whatever is simplest. Other players get reusable roles, per person and room, optionally with an expiry.
- Rooms can be locked and unlocked by player. Players around the base are monitored. Not every room has a door.
- Doors open automatically for allowed players and stay closed on failure. Players build a button or pressure plate on the inside. Lock-all keeps every door closed for everybody, admins included, until it is ended. Unlock-all only ends it, so the normal rights apply again.
- BaseOS shows where known players are and when they were last seen, without a history of visits.
- Guests don't need a pocket computer.
- Every visit of an unknown player is logged. They raise an alert and can trigger events.
- Some functions are public, e.g. a feeding station or public monitors.
- Each pocket computer is linked to one player. Dangerous actions also need a PIN.
- Later, admins can also pair new devices from their pocket computer, not only on the server.
- Client computers are locked. To use one, a player picks their name from a list and approves the request on their pocket computer. A computer can also be unlocked remotely. Without the server it stays locked.
- Locked computers still show live status; only controls and settings are locked. They relock after 5 minutes of inactivity or immediately from the pocket computer. Later: an action that locks all computers.
- Lost pocket computers can be revoked and replaced. The main terminal in the server room allows this and all other admin work with an admin password. No recovery codes on pocket computers.

### Security level
- The goal is to stop friends from sending fake commands, not to resist determined attackers. Network messages are signed in a simple way. Physical protection of the base is not BaseOS's job.

### Statistics
- Detailed data for one day, hourly for one month, then daily totals.

### Look
- English. Sleek, modern sci-fi, not retro, within what CC monitors can show.

## Testing

- Automated, repeatable tests outside Minecraft, with the CraftOS-PC emulator (`tests/run.sh`). Cover updates, rollback, outages, sync and permissions.
- `just run` starts a test bench in tmux for trying things by hand, see README.md. Emulated modems do not reach other processes, so `bench/bench.py` relays their messages and serves the working tree as GitHub. CraftOS-PC crashes when its terminal is resized quickly, so the emulators run in a hidden tmux server and the visible panes only show them.
- Modded peripherals are simulated in tests. Final checks happen in a real ATM10 installation, which the user will set up.

## Code

- `install.lua`: installer, run with `wget`. It loads some modules from `src/lib` directly from GitHub.
- `src/boot.lua`: boot loader, installed as `/startup.lua`. **Updates never replace it**, so a change reaches existing computers only by reinstalling. Change it only when unavoidable.
- `src/main.lua` starts `src/programs/<program>.lua` (`server`, `farm`, `storage`, `client`, `pocket`). New farm programs go there.
- `src/lib/app.lua`: base of every device program, its settings are data. `src/lib/farm.lua`: base of farms. `src/lib/panel.lua`: shows and changes settings, on the device and on the server.
- `src/lib/ui.lua`: the look of every screen: colors, cards, buttons, header and lists. Screens never pick colors or draw shapes themselves. It changes all colors of the palette except yellow, which the boot loader uses, and `src/main.lua` restores them when BaseOS stops.
- `src/lib/viewer.lua`: screen for a device that is controlled from elsewhere, on the server and on pocket computers, with `src/lib/remote.lua` for its messages. `src/server/relay.lua` passes commands of pocket computers on, if `src/server/access.lua` allows them. Pocket computers never talk to other devices directly.
- `src/server/access.lua`: players, roles, rooms and the admin password, in `data/access.tbl`. `src/server/pages.lua`: the screens for them, as descriptions that `panel.lua` draws. `src/lib/lock.lua`: no Ctrl+T while a computer is locked. New ways to change something must check the rights.
- `src/programs/storage.lua` reads the AE2 stock and sends it straight to the farms, `src/lib/stock.lua` is the farm's side. They share a key from `src/server/stock.lua`, kept by `src/lib/group.lua`. None of this may need the server to be up. `src/lib/rules.lua`: when a farm is wanted. `src/lib/throughput.lua`: what it produces.
- `src/lib/net.lua`: all messages, signed with keys from `src/lib/auth.lua`. `src/lib/pairing.lua`: a device's key and code. `src/server/health.lua`: missing devices.
- `src/lib/link.lua`: device side of reporting and updating. `src/server/rollout.lua`: rollout decisions, without any I/O. `src/server/console.lua`: the server's screen. `src/server/overview.lua`: state of all farms, for the server's screen and pocket computers.
- A release is the `src` folder of one commit. Git's own file hashes verify it, so there is no build step or version file.
- The messages `hello`, `manifest` and `file` must stay compatible, because old and new releases talk to each other during a rollout. So must `ping`, because it also reaches the servers of other players.
- `src/lib/servers.lua`: finds servers. Several players run their own one on the same Minecraft server, so never assume that a message on a channel comes from or is meant for this base.
- On a device, everything lives in `/baseos`: `releases/<commit>`, `boot.tbl` (boot state), `device.tbl` (program, name, the server's port or the device's server), `data/` (survives updates).
- Only signed messages may change anything, see "How signing works" in PLAN.md. New message types must check the trust that `net` returns.
- Keys are in `data/keys.tbl` on the server and `data/key.tbl` on a device, the shared stock key in `data/stock.tbl` on both. Never log them, and never send them unencrypted.
- `.github/workflows/tests.yml` runs `tests/run.sh` for every pull request and every push to `main`, with CraftOS-PC from its author's Ubuntu package source.
- Run `tests/run.sh` after every change. The emulator implements CC 1.112, ATM10 ships a newer version. Emulator crashes and lockups are retried and reported; failed checks never are.

## Verified mod facts

Read from source on 2026-12-28, not yet tested in-game. ATM10 8.8 is the current pack version.

- The pack's mod list names Advanced Peripherals (AP) 0.8.2a and CC:Tweaked 1.120.2 (it also lists 1.113.1, so confirm in-game). AP 0.8 is an alpha series; APIs may change. The points below were read from AP's 0.8.3a source, so check them against 0.8.2a.
- AP smart glasses, in ATM10 since 8.1, contain their own CC computer (39x13 screen) with slots for pocket upgrades and modules. The overlay module draws text, items, shapes and in-world objects. `smartglasses.getOwner()` returns the wearer. They can therefore be an ordinary BaseOS client.
- Player detector: finds players in a range or area, `getOwner()` returns who holds the pocket computer it is installed in, and `player_click` names the player who clicked the detector block. Join, leave and dimension change also fire events.
- Monitor touches do not say who touched the monitor.
- Chat box: chat messages and toasts, and it receives chat.
- ME Bridge: AE2 stock, item export and crafting.
- ATM10's default CC config allows HTTP to public hosts and blocks private addresses. Each computer has 1 MB of storage. `computer_threads` is 1, so all computers share one thread; keep programs event-driven.
- Sources: github.com/IntelligenceModding/AdvancedPeripherals (branch release/0.8-1.21.1), github.com/AllTheMods/ATM-10, github.com/cc-tweaked/CC-Tweaked (branch mc-1.21.x).

## Roadmap

1. Installer, boot loader, updater with rollback, and the test setup
2. Signed network, device registration, health checks
3. Generic farm client and pocket computer control
4. Players, permissions, computer unlocking, doors
5. Events, notifications, statistics, server room displays
6. Stock-based automation and special farms

The order after step 1 is a proposal, not yet confirmed by the user.

### Version one is done when

- One command installs BaseOS on a fresh computer.
- One command updates a server, two clients and a pocket computer.
- A deliberately broken update rolls back without anyone touching those computers.
- Automated tests cover all of this.

## Ideas for later

- High-reliability clients for critical machines such as reactors: two redundant clients that update one after the other, plus a hard kill switch that triggers if both are offline.
