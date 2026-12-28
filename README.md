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

## Tests

```bash
tests/run.sh
```

Runs emulated BaseOS networks in CraftOS-PC, which is fetched through Nix if it is not installed. Add part of a test's name to run only that one.

GitHub Actions runs the same tests for every pull request and every push to `main`.

## Server config changes

Changes to make on the Minecraft server. Players don't need to change anything.

**Required:** none so far. ATM10's default config already allows downloads from GitHub.

**Optional:**

| File | Setting | Default | Suggested | When |
|---|---|---|---|---|
| `config/computercraft-server.toml` | `computer_threads` in `[execution]` | `1` | `2` | Only if many computers respond slowly. It lets more computers run at once, but the config file warns that it can cause lag and that some mods may not work with more than 1. |
