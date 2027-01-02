# Plan

What to do next and what is already known about it. Requirements and decisions are in [CLAUDE.md](CLAUDE.md), commands in [README.md](README.md). Update this file when a step is finished.

## Where we are (2027-01-02)

Step 1 is built and confirmed in ATM10: installer, boot loader, updater with rollback. Still open: the user has not yet confirmed that updating to `5bb8b6e` worked, the first update after a rollback.

Step 2 is built: pairing, signed messages and health checks came with #6, and the release after it refuses unsigned messages. The user has not yet confirmed any of it in-game: run `update`, then pair every computer until the server lists none as `unpaired`.

Step 3 is built: farm program (#8), several servers next to each other (#9), stock rules (#10), pocket computer (#11). All screens got a new look in #12. All of this is tested in the emulator only, with a simulated ME Bridge. Try steps 2 and 3 in-game before real farms rely on them.

Step 4 is designed, see "Next". Its pull request 1 is built on the branch `feat/players`.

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

## Next: step 4, players and access

Decided with the user on 2027-01-02: what LOCK ALL and UNLOCK ALL do, locked computers without a server, and what is remembered about players. The rest is a proposal.

### Pull requests

1. **Players, roles and rooms.** Built. `ACCESS` on the server's screen, admin password, pocket computers belong to a player, the server checks every command against the player's rights.
2. **Doors.** `door` and `detector` programs, LOCK ALL, who is where, unknown players.
3. **Locked computers.** Controls are locked, and a request is approved on the player's pocket computer.
4. **Commands on an admin's pocket computer.** `pair`, `update`, `rollback` and access changes, with a PIN.

### Players, roles and rooms
- The server stores them in `data/access.tbl`. A player is a Minecraft name, because that is what the detector returns.
- Every device belongs to one room or to none. Rooms are only names, and not every room has a door.
- A role is a name and a set of rights: **enter** (doors open), **switch** (turn farms on and off), **settings** (change everything else). It starts with `Guest` (enter), `Member` (enter, switch) and `Builder` (all three). Admins can change them.
- A grant gives a player a role in one room or in all, optionally until a date. Several grants add up. Admins have every right everywhere, without a grant.
- A device without a room is covered only by grants for all rooms.
- Players on the list without a grant are known: they raise no alert, but may do nothing.
- As long as there is no admin, nothing is locked and everything works as before. So the update locks nobody out.

### Pocket computers
- Each belongs to one player, chosen on the server. Once there is an admin, one without a player only shows the state of the base.
- `src/server/relay.lua` checks the rights. What a player may not change is shown without buttons, with the reason.

### Server screen
- The lists stay visible, everything else needs the admin password. It locks again after 5 minutes without input, after a restart, or with a button. Ctrl+T does nothing while it is locked.
- The password is set together with the first admin. Only a salted hash is stored. Forgotten: the owner of the Minecraft server deletes `data/access.tbl` in the computer's folder, see README.md. If the file is damaged instead, nobody has any rights.

### Doors
- `door` is a device program with a player detector and one output. It opens while an allowed player is in range (3 blocks by default) and closes 2 seconds after the last one left.
- The server sends every door its own list of allowed players, with expiry, signed. The door stores it and works without the server. Its report says which list it has, as with the stock key.
- Without a detector, or if reading it fails, the door stays closed and raises an alert.
- Players build a button or pressure plate on the inside, wired to the door and not through BaseOS. It therefore always works, also during LOCK ALL.
- **LOCK ALL:** every door stays closed for everybody, admins included, until it is ended on an admin's pocket computer or the server. Doors remember it after a restart. The server repeats it until each door has confirmed, and lists the ones that have not. If the server fails during a lock, the doors stay closed until it is back.
- **UNLOCK ALL:** ends LOCK ALL. The normal rights apply again; no door stands open for everybody.

### Who is where
- `detector` is a device program for rooms without a door, and for the whole base with a large range. Doors report players, too.
- The server remembers where every known player is now, and when and where they were last seen. No history of visits.
- A player who is not on the list raises an alert, and each of their visits is logged. Events that react to it follow in step 5.

### Locked computers
- Locked computers show their state; controls and settings are locked. Somebody picks their name from the players with rights for this computer. Their pocket computer shows the request, with approve and refuse. The rights of that player apply until it locks again, after 5 minutes without input or from the pocket computer.
- A computer can also be unlocked from a pocket computer without a request.
- Without the server, a computer stays locked. Farms go on by their rules.
- A locked computer ignores Ctrl+T. `src/lib/lock.lua` does that already for the server. Only the moment before BaseOS starts stays open, because the boot loader does not know about it.

### PIN
- One per player, 4 to 6 digits, needed for: access changes, `pair`, `forget`, `update`, `rollback`, UNLOCK ALL and devices marked as dangerous. Not for LOCK ALL, which has to be fast.
- Sent encrypted with the pocket computer's key, and only the server checks it. After 5 wrong ones, that pocket computer is blocked until an admin allows it again on the server.

### Mod facts for this step

Read from the source of AP 0.8.2a on 2027-01-02, not tested in-game.

- ATM10 ships no configuration for AP's peripherals, so its defaults apply: unlimited range, all dimensions.
- `getPlayersInRange(r)` checks a cube around the detector, through walls, in its own dimension only, and returns names. Use this one for doors.
- **Never use `getPlayersInCubic` for doors:** with unlimited range it ignores the dimension, so a player at the same coordinates in the Nether counts as present.
- `getOnlinePlayers()` lists everybody on the Minecraft server, so it says nothing about who is in the base.
- `player_click` has the attachment name, UUID and name of the player. Every call to the detector waits for the next tick.

## Step 3, generic farm client and pocket control (built)

Decided with the user on 2027-01-01. Pull requests #8, #10 and #11.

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
- Pocket computers ask the server for `overview` every 4 seconds: one status line and all farms. To control a farm, they send `relay` with a `watch` or `set` inside. The server checks the sender, signs the message for the farm and sends the farm's answers to every pocket computer that looked at it in the last 10 seconds.

### Farm
- One on/off signal or a pulse with configurable timing. Sides are configurable per device, can be inverted, and may belong to a Redstone Relay on a wired modem. No sequences.
- Rule: several items, each with a start and a stop amount, combined with "any is low" or "all are low". No rule means always wanted. Free conditions (time, energy, other farms) come later, so the format must leave room for them.
- A new farm starts switched off. After a restart it returns to its previous state.
- The farm stores its own settings, and that copy is the only real one. Every other screen asks the farm to change them, with the same settings screen everywhere.
- Until locked computers are built (pull request 3 of step 4), anyone standing at a farm may use it.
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
- Farms: problems first, then by name. A farm opens with an on/off button and all its settings. The player's rights decide what can be changed.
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

### Not part of step 3
- Commands on the pocket computer: the server's command line, including `pair` and `update`. Part of step 4, for the pocket computers of admins, with a PIN.

### Mod facts for farms and stock

Read from the source of AP 0.8.2a, CC 1.120.2 and AE2 19.2.20 on 2027-01-01, not tested in-game.

- ME Bridge: type `me_bridge`, needs a channel. Check `isOnline()` first: without power, items look absent instead of causing an error. `getItem({ name = ... })` returns only the first match, so add up `getItems(filter)` for items with variants. Absent: `nil`. Unknown name: `nil, "ITEM_NOT_FOUND"`. Every query rebuilds AE2's full stock list, but converting the entries to Lua costs more, so filter. Every call waits for the next tick. `displayName` has brackets: `[Iron Ingot]`. No event for stock changes.
- `craftItem` needs an explicit `count`; the default is 2^31-1.
- Chests and Functional Storage drawers work as CC inventories, also over wired modems. An ME Interface only shows its own slots.
- Redstone Relay: type `redstone_relay`, same methods as `redstone`. CC before 1.121 may lose redstone output when the world loads, so set outputs again at every start.
- Pocket computers have one upgrade slot, which the ender modem takes, so a player detector does not fit as well. They run in the inventory, but not in a chest or a Curios slot.
- Computers stop when their chunk unloads. The user keeps the whole base loaded, also while nobody is online. FTB Chunks allows 25 forced chunks by default and needs a permission or `force_load_mode` for offline loading; list the setting in README.md once it is used.

## After that

The order is a proposal.

5. **Events, notifications, statistics, displays.** Lockdown and power saving, notification routing, smart glasses, chat, server room monitors.
6. **Stock-based automation and special farms.** Later also crafting from the pocket computer and redundant reactor control.

## Setting up another computer

- Clone the repository. Needed for tests and the bench: Python, `just`, tmux, and CraftOS-PC or Nix to fetch it, see README.md.
- The test bench's computers and their pairings exist only on the computer they were created on. `just run` starts a fresh bench and replaces one that is already running, so check with `tmux has-session -t =baseos-bench` first.

## Small things noticed along the way

- CraftOS-PC sometimes locks up when one computer sends a message while another one restarts, seen in stack traces on 2027-01-02. Not a BaseOS problem. The test harness recognises it on Linux, by emulator threads that wait for a lock for 10 seconds, and repeats the test.
- Pairing, `update` and `rollback` from an admin's pocket computer. The user definitely wants this. It needs a way to tell admins from other players (step 4).
- The emulator has CC 1.112, the pack lists 1.120.2. Note any differences found in-game here.
