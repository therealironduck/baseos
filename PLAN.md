# Plan

What to do next and what is already known about it. Requirements and decisions are in [CLAUDE.md](CLAUDE.md), commands in [README.md](README.md). Update this file when a step is finished.

## Where we are (2027-01-02)

Step 1 is built and confirmed in ATM10: installer, boot loader, updater with rollback. Still open: the user has not yet confirmed that updating to `5bb8b6e` worked, the first update after a rollback.

Step 2 is built: pairing, signed messages and health checks came with #6, and the release after it refuses unsigned messages. The user has not yet confirmed any of it in-game: run `update`, then pair every computer until the server lists none as `unpaired`.

Step 3 is fully designed, see below. Pull requests 1 (#8) and 2 (#10) are merged, and so are several servers next to each other (#9). Pull request 3 is built on the branch `feat/pocket-control`. All of this is tested in the emulator only, with a simulated ME Bridge. Next: merge it, then try steps 2 and 3 in-game before real farms rely on them, and design step 4.

To check in-game first, because the emulator cannot: how long the ME Bridge takes to list a large storage for a search, and whether that causes lag.

## How signing works

- **Pairing:** a device without a key shows a random code. `pair <id> <code>` on the server derives the same key from it, so neither key nor code is ever sent. The device's `hello` contains a proof, which lets the server refuse a mistyped code.
- **Signing:** HMAC-SHA256 over the whole message, with receiver and time. The time of every message must be newer than the last one and at most 60 seconds old.
- **Server:** only signed messages count. Others are answered with `paired = false` and listed for a short time, outside the registry. `manifest` and `file` stay open to everyone, because the installer needs them and releases are public. A rollout does not wait for unpaired devices; they catch up once paired.
- **Device:** with a key, it ignores unsigned messages except the answer `paired = false`, which can only make it show a code. Without one, it never installs an unsigned update offer.
- **Releases from before signing** cannot show a code, so the server offers them the current version without registering them. This can be removed once no such computer is left.
- **Trial:** a release whose signatures are not accepted fails its trial, on the server and on devices.
- **Speed:** in the emulator, about 0.9 ms to check a report and sign the answer, so 300 devices use about 2% of the server's time.

## How the stock reaches the farms

Decided with the user on 2027-01-02: directly, so the rules also work while the server is down.

- **Key:** the server creates one key for the storage computer and all farms. A device reports which one it has, and gets the current one in a signed answer, encrypted with its own key (HMAC as a one-time pad, never the same nonce twice). `forget` creates a new key, because the removed device knows the old one.
- **Amounts:** farms send the storage computer the items they need, every minute and when that changes. It reads them every 10 seconds and sends all amounts in one signed message on channel 60000 + ID % 5000. When it starts, it asks the farms for their items.
- **Reading:** one filtered query per item. Converting the whole storage to Lua is far more work for Minecraft's main thread, so that only happens for a search, at most once a minute.
- **Searching:** typing into `Add item` is a normal `set` on the farm. The farm asks the storage computer, and the results appear in the farm's description. So it works on every screen that shows the farm.
- **Hysteresis:** a farm remembers which items are low in `data/low.tbl`, so it continues after a restart even between both amounts.

## How several servers live side by side

- **Port:** the channel a server listens on, 4210 by default. It only keeps traffic apart; two servers on the same port also work.
- **Finding servers:** every server answers an unsigned `ping` on channel 4209 with its ID, name and port. The installer uses it for the list of servers and to suggest a free port.
- **Belonging:** a device stores its server (`server` in `device.tbl`) and names it in every message. Other servers ignore it, and it ignores unsigned messages from other servers. A valid signature counts more than the ID.
- **Changes:** every signed answer to `hello` contains the server's name and port. If the server is silent, the device looks for it with a `ping`, so it also finds a new port.
- **Earlier releases** always use port 4210. Devices learn their server from the first signed answer after the update.

## Next: step 3, generic farm client and pocket control

Decided with the user on 2027-01-01.

### Pull requests

1. **Shared UI and farm program.** Built. Settings, on/off, pulses, inverted outputs, Redstone Relays, monitor display. The server screen gets a clickable farm list next to its command line. Afterwards farms can be set up and switched at the farm and from the server.
2. **Storage.** Built. `storage` program with the ME Bridge, stock rules, throughput. Afterwards farms start and stop by AE2 stock.
3. **Pocket computer.** Built. Home screen and farm list. Afterwards every farm can be controlled from anywhere.

Each one comes with emulator tests (`tests/run.sh`) and updates README.md. The pocket computer's Commands menu follows after these three.

### Installing
- At the farm itself, the user only installs BaseOS and reads the pairing code. Everything else, including the first setup (name, output side, rule), also works from the server and from a pocket computer.
- `farm` is a new program next to `client`. Existing `client` computers stay as they are. Running the installer again and choosing `farm` converts one and keeps its pairing.
- The installer warns on a computer that is not advanced. Keyboard controls for normal computers are dropped.

### How it is built

- `src/lib/app.lua` is the base of every device program. A program lists its settings as data; the base stores, shows and checks them, and answers the server.
- `src/lib/farm.lua` adds both switches and redstone outputs. `src/programs/farm.lua` is just a list of settings. Rules are in `src/lib/rules.lua`, each with a `type`, so other conditions can follow. Code for special farms (own status lines, own start and stop) is added when the first one needs it.
- `src/lib/panel.lua` draws a device's description and edits its settings, in any size. The device, the server and the pocket computer all use it.
- Messages: the server sends `watch` to get a description and to hear about changes for 10 seconds, and `set` to change one setting. The device answers with `panel`. Every `hello` carries a short `state` for the lists. Devices only accept signed `watch` and `set`.
- `src/lib/viewer.lua` and `src/lib/remote.lua` show one open device, on the server and on pocket computers.
- Pocket computers ask the server for `overview` every 4 seconds: one status line and all farms. To control a farm, they send `relay` with a `watch` or `set` inside. The server checks the sender, signs the message for the farm and sends the farm's answers to every pocket computer that looked at it in the last 10 seconds. Roles from step 4 belong into `src/server/relay.lua`.

### Farm
- One on/off signal or a pulse with configurable timing. Sides are configurable per device, can be inverted, and may belong to a Redstone Relay on a wired modem. No sequences.
- Rule: several items, each with a start and a stop amount, combined with "any is low" or "all are low". No rule means always wanted. Free conditions (time, energy, other farms) come later, so the format must leave room for them.
- A new farm starts switched off. After a restart it returns to its previous state.
- The farm stores its own settings, and that copy is the only real one. Every other screen asks the farm to change them, with the same settings screen everywhere.
- Until step 4, anyone standing at a farm may use it.
- Throughput: increases in a watched chest or drawer. Without one, the change of the AE2 stock, labelled as such. BaseOS never moves the items itself.

### Stock
- One `storage` computer with the ME Bridge reads the items that rules need, about every 10 seconds, and sends the amounts straight to the farms, see above.
- No new amounts for 2 minutes: the farm stops by default. Configurable per farm: stop, stay as it was, or run. Farms without a stock rule are not affected.
- Items are picked by searching AE2 by name. Typing a full item ID also works.

### Capability map
- So far there is only one capability, reading the stock. The server tells every farm which computer provides it. A general map follows once there is a second one. Features without a provider stay visible but disabled, with the reason. If a provider disappears, farms treat the stock as unknown and the server raises an alert.

### Pocket computer
- All commands go through the server, which makes revoking a pocket computer easy. No remote control while the server is down.
- Home screen: one status line, then a menu. Farms is the first entry; Commands follows later, see below.
- Farms: problems first, then by name. A farm opens with an on/off button and all its settings. Every paired pocket computer may control farms until step 4.
- An offline farm shows "not reachable". Commands are never stored for later.

### Shared UI
- Goal: once a client is installed and paired, everything about it can be controlled from the server or a pocket computer. Nothing may exist only on the client's own screen.
- Clients describe their screen and settings as data. The same description is shown on the client, the pocket computer and the server.
- No custom screens for single programs. If a farm needs something special, it becomes a general UI element that every device can show.
- Layouts adapt to the screen: computer, pocket computer, and external monitors of any size.
- Only advanced computers, pocket computers and monitors are supported. Everything is clickable; typing is only needed for names and numbers.
- A monitor at a farm shows name, state, reason and throughput. Display only until step 4, because a monitor does not say who touched it.

### Failures
- If a farm cannot control its output, it shows an error and the server raises an alert. If only the watched chest is missing, it keeps running and shows a warning.

### Later, not part of step 3
- Commands on the pocket computer: the server's command line, including `pair` and `update`. Only on pocket computers marked with `admin <id>`, which works at the server only. A PIN follows with step 4.

### Mod facts for this step

Read from the source of AP 0.8.2a, CC 1.120.2 and AE2 19.2.20 on 2027-01-01, not tested in-game.

- ME Bridge: type `me_bridge`, needs a channel. Check `isOnline()` first: without power, items look absent instead of causing an error. `getItem({ name = ... })` returns only the first match, so add up `getItems(filter)` for items with variants. Absent: `nil`. Unknown name: `nil, "ITEM_NOT_FOUND"`. Every query rebuilds AE2's full stock list, but converting the entries to Lua costs more, so filter. Every call waits for the next tick. `displayName` has brackets: `[Iron Ingot]`. No event for stock changes.
- `craftItem` needs an explicit `count`; the default is 2^31-1.
- Chests and Functional Storage drawers work as CC inventories, also over wired modems. An ME Interface only shows its own slots.
- Redstone Relay: type `redstone_relay`, same methods as `redstone`. CC before 1.121 may lose redstone output when the world loads, so set outputs again at every start.
- Pocket computers have one upgrade slot, which the ender modem takes, so a player detector does not fit as well. They run in the inventory, but not in a chest or a Curios slot.
- Computers stop when their chunk unloads. The user keeps the whole base loaded, also while nobody is online. FTB Chunks allows 25 forced chunks by default and needs a permission or `force_load_mode` for offline loading; list the setting in README.md once it is used.

## After that

The order is a proposal.

3. **Generic farm client and pocket control.** Redstone on until item X reaches amount Y, with everything configurable; both on/off switches; throughput; live status and control from the pocket computer. Includes reading AE2 through the ME Bridge. Designed in detail above.
4. **Players and access.** Roles, rooms, guests with expiry, doors, lock all and unlock all, locked computers approved from the pocket computer, admin terminal.
5. **Events, notifications, statistics, displays.** Lockdown and power saving, notification routing, smart glasses, chat, server room monitors.
6. **Stock-based automation and special farms.** Later also crafting from the pocket computer and redundant reactor control.

## Setting up another computer

- Clone the repository and check out the branch named above. Needed for tests and the bench: Python, `just`, tmux, and CraftOS-PC or Nix to fetch it, see README.md.
- The test bench's computers and their pairings exist only on the computer they were created on. `just run` starts a fresh bench and replaces one that is already running, so check with `tmux has-session -t =baseos-bench` first.

## Small things noticed along the way

- CraftOS-PC sometimes locks up when one computer sends a message while another one restarts, seen in stack traces on 2027-01-02. Not a BaseOS problem. The test harness recognises it on Linux, by emulator threads that wait for a lock for 10 seconds, and repeats the test.
- Pairing, `update` and `rollback` from an admin's pocket computer. The user definitely wants this. It needs a way to tell admins from other players (step 4).
- The emulator has CC 1.112, the pack lists 1.120.2. Note any differences found in-game here.
