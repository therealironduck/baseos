# Plan

What to do next and what is already known about it. Requirements and decisions are in [CLAUDE.md](CLAUDE.md), commands in [README.md](README.md). Update this file when a step is finished.

## Where we are (2027-01-01)

Step 1 is built and confirmed in ATM10: installer, boot loader, updater with rollback. Still open: the user has not yet confirmed that updating to `5bb8b6e` worked, the first update after a rollback.

Step 2 comes in two pull requests. The first one contains signing, pairing and health checks, but unsigned messages are still accepted. It is not yet tested in-game.

Client and pocket computers only show their status and update themselves so far.

## Next: finish step 2, refuse unsigned messages

Before this is merged, the user has to `update` to the first part and pair every existing computer. The server's list must show no `unpaired` device.

### Done when

- A message from an unpaired or fake computer changes nothing, on the server or on a device.
- A new computer cannot join until an admin approves it.
- Tests cover this, including a rollback to the first part.

Already done and tested: repeated messages are ignored, missing devices raise an alert, existing computers move over through a normal `update`, also when they go back and forth.

### How it works

- **Pairing:** a device without a key shows a random code. `pair <id> <code>` on the server derives the same key from it, so neither key nor code is ever sent. The device's `hello` contains a proof, which lets the server refuse a mistyped code.
- **Signing:** HMAC-SHA256 over the whole message, with receiver and time. The time of every message must be newer than the last one and at most 60 seconds old. Signature fields are additional fields that older releases ignore.
- **Losing a key:** a device with a wrong key, or one the server forgot, gets an unsigned answer with `paired = false` and shows a new code.
- **Speed:** in the emulator, about 0.9 ms to check a report and sign the answer, so 300 devices use about 2% of the server's time.

### Switching over: what changes in the second part

- Server: `hello` only counts if its trust is `signed`. Being `paired` is not enough: a correct proof alone can be a recorded one, and then the rest of the message is not authentic. Unpaired devices only get `paired = false`. `manifest` and `file` stay open to everyone, because the installer needs them and releases are public.
- Device: once it has a key, it ignores unsigned messages except the answer `paired = false`, which may only make it show a code.
- An unpaired device still has to be able to finish the trial of a new release.
- A device that is not paired should be visible on the server without entering the registry.

## After that

The order is a proposal.

3. **Generic farm client and pocket control.** Redstone on until item X reaches amount Y, with everything configurable; both on/off switches; throughput; live status and control from the pocket computer. Includes reading AE2 through the ME Bridge. A storage client could broadcast stock levels, so farms still work when the server is down.
4. **Players and access.** Roles, rooms, guests with expiry, doors, lock all and unlock all, locked computers approved from the pocket computer, admin terminal.
5. **Events, notifications, statistics, displays.** Lockdown and power saving, notification routing, smart glasses, chat, server room monitors.
6. **Stock-based automation and special farms.** Later also crafting from the pocket computer and redundant reactor control.

## Small things noticed along the way

- The emulator once froze completely during a reboot in `test_client_crashes_on_start` (2027-01-01). It did not happen again in 22 more runs, nor in 22 runs of the code before signing.
- Pairing, `update` and `rollback` from an admin's pocket computer. The user definitely wants this. It needs step 2 to be finished, and for pairing also a way to tell admins from other players (step 4).
- Making a device wait for approval currently means editing `/baseos/device.tbl` by hand. It should become a setting.
- The emulator has CC 1.112, the pack lists 1.120.2. Note any differences found in-game here.
