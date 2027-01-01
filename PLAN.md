# Plan

What to do next and what is already known about it. Requirements and decisions are in [CLAUDE.md](CLAUDE.md), commands in [README.md](README.md). Update this file when a step is finished.

## Where we are (2027-01-01)

Step 1 is built and confirmed in ATM10: installer, boot loader, updater with rollback. Still open: the user has not yet confirmed that updating to `5bb8b6e` worked, the first update after a rollback.

Step 2 is built: pairing, signed messages and health checks came with #6, and the release after it refuses unsigned messages. The user has not yet confirmed any of it in-game: run `update`, then pair every computer until the server lists none as `unpaired`.

Client and pocket computers only show their status and update themselves so far.

## How signing works

- **Pairing:** a device without a key shows a random code. `pair <id> <code>` on the server derives the same key from it, so neither key nor code is ever sent. The device's `hello` contains a proof, which lets the server refuse a mistyped code.
- **Signing:** HMAC-SHA256 over the whole message, with receiver and time. The time of every message must be newer than the last one and at most 60 seconds old.
- **Server:** only signed messages count. Others are answered with `paired = false` and listed for a short time, outside the registry. `manifest` and `file` stay open to everyone, because the installer needs them and releases are public. A rollout does not wait for unpaired devices; they catch up once paired.
- **Device:** with a key, it ignores unsigned messages except the answer `paired = false`, which can only make it show a code. Without one, it never installs an unsigned update offer.
- **Releases from before signing** cannot show a code, so the server offers them the current version without registering them. This can be removed once no such computer is left.
- **Trial:** a release whose signatures are not accepted fails its trial, on the server and on devices.
- **Speed:** in the emulator, about 0.9 ms to check a report and sign the answer, so 300 devices use about 2% of the server's time.

## Next: step 3, generic farm client and pocket control

See below for the scope. It still needs a design and the user's answers to open questions.

## After that

The order is a proposal.

3. **Generic farm client and pocket control.** Redstone on until item X reaches amount Y, with everything configurable; both on/off switches; throughput; live status and control from the pocket computer. Includes reading AE2 through the ME Bridge. A storage client could broadcast stock levels, so farms still work when the server is down.
4. **Players and access.** Roles, rooms, guests with expiry, doors, lock all and unlock all, locked computers approved from the pocket computer, admin terminal.
5. **Events, notifications, statistics, displays.** Lockdown and power saving, notification routing, smart glasses, chat, server room monitors.
6. **Stock-based automation and special farms.** Later also crafting from the pocket computer and redundant reactor control.

## Small things noticed along the way

- The emulator once froze completely during a reboot in `test_client_crashes_on_start` (2027-01-01). It did not happen again in 22 more runs, nor in 22 runs of the code before signing.
- Pairing, `update` and `rollback` from an admin's pocket computer. The user definitely wants this. It needs a way to tell admins from other players (step 4).
- Making a device wait for approval currently means editing `/baseos/device.tbl` by hand. It should become a setting.
- The emulator has CC 1.112, the pack lists 1.120.2. Note any differences found in-game here.
