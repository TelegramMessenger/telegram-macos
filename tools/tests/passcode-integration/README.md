# Passcode hook integration

```sh
python3 tools/tests/passcode-integration/run.py --configuration debug --repeat 2
python3 tools/tests/passcode-integration/run.py --configuration release --repeat 2
```

Add `--scratch /tmp/passcode-integration-validation` for incremental builds.

The runner compiles the real BuildConfig Objective-C module, PasscodeCore crypto,
and SwiftSignalKit. It reads the current app hook, AccountManager setup, and
PasscodeCredentialHooks source files directly. Only the credential-storage
singleton, app preferences, and platform/account scaffolding are substituted.
Credential bytes use an in-memory PasscodeStorage adapter; database envelopes and
transaction files use unique temporary directories. The tests never open the
user's Keychain, account database, or preferences.

The suite exercises the actual installed asynchronous callbacks for install,
change, disable, wrong codes, reserved codes, failures before and after credential
commit, pending-transaction recovery, legacy wallet adoption, key preservation,
main-queue completion, and account-challenge reconciliation.

Legacy account challenges remain available until the existing database key is
successfully protected. Regressions cover both legacy challenge kinds, read-only
migration failure and retry, and an obsolete challenge beside a newer protected
envelope without changing that envelope's passcode.
The actual legacy-unlock helper also runs against read-only envelopes and a
read-only plaintext legacy profile, including incorrect/default-code rejection
and a later writable migration preserving both database key and salt.
Desynchronized stores are covered too: a wallet credential that still holds a
passcode beside an unprotected database key (install), and a database key that
opens with a code the wallet credential rejects (change, disable, and a legacy
migration over an old wallet passcode). Each is reported as its own error, leaves
both stores untouched until the user confirms, resets wallet secrets exactly once
on confirmation and then retries the original operation. An undecided passcode-change
journal is reported as recovery rather than a desync, a credential that can't be
checked (damaged attempt record, unreadable Keychain) refuses the reset, and a
cooldown started by the detection itself still allows it. A legacy-unlock migration
adopts the wallet credential for the migrated code by itself.
The passcode-check and disappearance methods of `PasscodeLock` and `ColdStartLock` run with the real
`ColdStartLockModel` and deferred metadata delivery. Which buttons the lock screen shows for a
recovery reason is the document's rule (`passcode.coldstart.test.loom`). They verify that the public default
key cannot bypass a legacy challenge and that retry or disappearance cancels
earlier pending unlock work.

`LocalWipeTests` cover the lock-screen Log out wipe with the real
AccountManagerSetup helpers on synthetic profile folders and the in-memory
keychain (its `delete` hook stands in for `SecItemDelete`; no real item is
touched): the marker's exact name, contents and staged write; that no other
entry at that name causes a wipe, that the next launch removes such an entry
(a symlink, not its target) and the Share extension refuses while it exists;
that the launch wipe empties the profile folder without following symlinks or
hard links out of it (also through a symlinked profile folder and read-only
subfolders); that a v3 envelope cannot be opened after the shred and a fresh
profile then gets a new device key; that a crash after the marker or after the
shred resumes on the next launch; that the launch wipe only renames entries to
`.wipe-leftover-<UUID>` (400 media files are still in the leftover afterwards),
the fresh profile gets a new key and never sees the old data, a later login
survives the next launch and the background pass removes the leftovers; that a
leftover which cannot be removed has its files truncated except hard-linked and
locked ones; that an entry which can be neither renamed nor removed fails the
wipe and keeps the marker; that a launch wipe waits for the profile's wipe lock
and a non-blocking try reports it busy; that a device key which cannot be
deleted does not keep the marker and the fresh profile opens with the surviving
key or with v2; and that the device key is deleted from both stores, skipping the
data-protection keychain without its entitlement. Source checks pin the launch
wipe (lock wait panel after about 1 s with Quit, then the wipe, then the
locked-items alert with Try Again, Show Folder and Quit) before the device-key provider,
envelope and AccountManager, the background leftover cleanup, the Share refusal,
both lock screens taking the wipe lock and aborting without shredding when the
marker cannot be written, the in-app order (marker, shred, server logout with a
5 s timeout, relaunch), and the destructive "Log Out and Erase" confirmation on
both lock screens. The runner passes the repository root as
`PASSCODE_INTEGRATION_ROOT` for them.

The cold-start and Share controller fixtures and `ProfileDataFormatTests` (with `ColdStartLockStateTests` in the
`FeatureScreensUITests` scheme, which also runs the model, recovery and Loom bridge tests)
pin the lock screen to the real passcode state: the passcode field and the log out link
appear only when the envelope header says a passcode is set; an unreadable device key,
a lock-file failure or a recovery without a passcode shows "Opening Telegram…" or a
neutral message with Try Again, Quit and "Log Out and Reset…" (the erase confirmation
says no passcode is set; a confirmed erase checks the data once more and wipes nothing
if it now opens, and the confirmation closes when the profile unlocks). The Share
extension follows the same rule. `ProfileDataFormatTests` cover `.data-format` (a
data-format floor, written atomically, never lowered; only a build whose
`ProfileDataFormat.current` is lower than the recorded one is refused, before any data
is opened, also in the Share extension; a FIFO or symlink there never blocks or locks
launch) and the selection of older app copies below build 283507 (same `SOURCE`
channel only, App Store copies skipped).

`SessionSignals` stands in for the system's wake, unlock and session notifications.
The AccountManager metadata container and native UI views are not instantiated;
the resolver/prepare callbacks are the actual app source with lightweight metadata
types. Full Xcode integration remains a separate check.
