# Plan

What to do next and what is already known about it. Requirements and decisions are in [CLAUDE.md](CLAUDE.md), commands in [README.md](README.md). Update this file when a step is finished.

## Where we are (2026-12-28)

Step 1 is built: installer, boot loader, updater with rollback and 14 end-to-end tests. The user confirmed installing, updating and an automatic rollback in ATM10 with a server, a client and a pocket computer.

Still open: the user has not yet confirmed that updating to `5bb8b6e` worked. It is the first update after a rollback, and it makes failed updates stay visible on the server.

Client and pocket computers only show their status and update themselves so far.

## Next: step 2, signed network, registration, health

Do this before many computers are set up, because existing ones will need a one-time pairing.

### Done when

- A message from an unpaired or fake computer changes nothing, on the server or on a device.
- A recorded message that is sent again is ignored.
- A new computer cannot join until an admin approves it.
- The server shows an alert when a known device goes missing, and a note when it returns.
- The devices already in use move over through a normal `update`, without reinstalling.
- Tests cover all of this, including rolling back across the change.

### Proposed design (Claude's proposal, not yet discussed with the user)

- **Pairing:** a new device shows a random code. The admin types `pair <id> <code>` on the server. Both sides derive the same secret key from the code, so neither key nor code is ever sent. Every device has its own key.
- **Signing:** HMAC-SHA256 over the serialized message, including sender, receiver and time. All computers share the Minecraft server's clock (`os.epoch("utc")`), so old messages can be rejected by time plus a counter.
- **Where:** `src/lib/net.lua`; all traffic already goes through `send()` and `decode()`. Keys belong in `/baseos/data`, which survives updates.
- **File contents** need no signature of their own if the signed manifest lists their hashes.
- **Health:** the server already stores when it last heard from each device (`seen` in the registry). Add the alert, a grace period after the server itself was off, and `forget <id>` for removed computers.
- **Afterwards:** `update` and `rollback` from the pocket computer become safe to add.

### Watch out for

- **Switching over:** old and new releases talk to each other during a rollout, and a device may roll back to an unsigned release. So first ship a release that understands both, pair the devices, and only then require signatures. Requiring them at once would strand devices.
- **Installer:** a fresh computer downloads from the server before it is paired. That is fine for reading releases, which are public anyway, but not for anything else.
- **Boot loader:** it does no networking, so this step should not need to touch it. Updates never replace it.
- **Speed:** all computers share one thread in ATM10. Measure signing in the emulator with hundreds of devices in mind.
- **Limits:** someone with physical access to a computer can read its key. That is acceptable at the agreed security level.

### Questions for the user

- How long may a device be silent before it counts as missing? Suggestion: 2 minutes, adjustable per device.
- Should pairing be possible only on the server, or later from an admin's pocket computer too? Suggestion: server only for now.

## After that

The order is a proposal.

3. **Generic farm client and pocket control.** Redstone on until item X reaches amount Y, with everything configurable; both on/off switches; throughput; live status and control from the pocket computer. Includes reading AE2 through the ME Bridge. A storage client could broadcast stock levels, so farms still work when the server is down.
4. **Players and access.** Roles, rooms, guests with expiry, doors, lock all and unlock all, locked computers approved from the pocket computer, admin terminal.
5. **Events, notifications, statistics, displays.** Lockdown and power saving, notification routing, smart glasses, chat, server room monitors.
6. **Stock-based automation and special farms.** Later also crafting from the pocket computer and redundant reactor control.

## Small things noticed along the way

- Every commit on `main` counts as a new version, even one that only changes documentation, so `update` then restarts everything for nothing. Better: compare the `src` folder instead of the commit.
- Making a device wait for approval currently means editing `/baseos/device.tbl` by hand. It should become a setting.
- The emulator has CC 1.112, the pack lists 1.120.2. Note any differences found in-game here.
