# Backup Restore

**Status:** DONE 2026-12-11 for the scoped change (the tenure rule, contract
rule 29; built 2026-12-10, two-phone run passed as reported 2026-12-11,
§2.15). The item and the Tier 1 lost-primary item are in the Done log; the
deferred parts (§2.7–§2.9) are a Parked entry, "Backup slot binding". Created
2026-11-10 to hold the evidence for the iCloud Drive `db.sqlite` backup items.
Related open entries that stay short in the backlog: "Savings funds invisible
after a launch-time iCloud restore" (Tier 1 Data safety) and the Tier 2
"Backup import rolled back for a server mismatch". §1 is the relocated
evidence; §2 is the full plan (PROPOSED 2026-12-10), §2.14 the rulings and
the first, withdrawn mechanism, §2.15 what shipped. §2.16 (Tier 0, done
2026-12-22) keeps a failed open from deciding a restore.

Moved verbatim from `Open_Follow_Ups.md` on 2026-11-10 (backlog hygiene pass, relocation only; the open entry is now a stub pointing here).

## 1. Newest-wins restore with no wallet binding

- [ ] **Backup restore is newest-wins with no wallet binding**: one
  `Backups/db.sqlite` slot per iCloud account, written by plain file copy;
  on launch `restoreWalletIfNeeded` (`WalletManager.swift:1339-1360`, primary
  only) replaces the local database when the backup's modification date is
  later. Nothing ties a backup to a wallet hash or a sequence number, so a
  device can start from an older or foreign VTXO database (local-only state
  is what unilateral exit depends on). Fix: bind each backup to the wallet
  hash and a monotonic counter and refuse mismatches; binding also
  neutralises the leftover-backup restore above. Possible field case
  (2026-10-10): Second's hypothesis for the mainnet divergence incident
  below is a restore from backup or a reinstall + iCloud restore, which a
  newest-wins restore of an older `db.sqlite` would produce (the wallet
  forgets a round it already took part in). Unconfirmed — our two log
  exports show "Local wallet file is up to date" and earlier sessions are
  unseen; the user has been asked. If confirmed, this becomes the
  field-evidenced root cause and moves into Train 1. Journal question closed
  2026-10-09: bark 0.7.1 sets no `PRAGMA journal_mode` in
  `SqliteClient::open`, so SQLite's default rollback journal applies and
  there are no `-wal`/`-shm` side files; the remaining copy risk is a backup
  taken mid-transaction, which stopping the daemon first mitigates.
  Addendum 2026-11-12: the delete flow's export step
  (`Features/Wallet_Deletion_Export_Step.md`) copies the live file the same
  way while the daemon may be running, as the background hook does; only
  the shutdown backup stops the daemon first. A `PRAGMA quick_check` on the
  copy before the row shows "Saved" would make the tick honest; noted, not
  built (review F6).

## 2. Plan: bind the slot to the wallet and order it by content

**Status:** PROPOSED 2026-12-10 (plan step of the Tier 0 loop; no code, no
rulings). Trace labels: **verified** = read in the source this session at
the paths named, or at bark `lib-0.9.0` (the tag the built bindings wrap:
`swift/rust/Cargo.toml` pins bark-ffi `773b171`, comment
`v0.32.0+bark-0.9.0`); **derived** = follows from verified facts;
**assumed** = not checked, blocks building on it.

### 2.1 What the trace changed about the premise

The backlog's fix direction ("bind to the wallet hash and a monotonic
counter, refuse mismatches") splits into two hazards with different
weights once the code is read:

- **Foreign wallet in the slot** is already refused one step later. bark's
  `Wallet::open` compares the database's stored fingerprint with the seed's
  and bails `incorrect mnemonic` (verified, `bark/src/lib.rs:1421` at
  `lib-0.9.0`; the row is `bark_properties.fingerprint`, written at create,
  `persist/sqlite/query.rs:39`). With a local database present the D2 park
  puts it back when the slot copy fails to open (verified,
  `WalletManager.initializePrimaryMode`, `rollBackUserBackupRestore`). With
  no local database the failed open leaves the foreign file in place and the
  app shows "Wallet could not be opened" (verified: the catch at
  `BarkWalletFFI+WalletLifecycle.swift` `tryOpenExistingWallet` only logs).
  So today this is a stuck launch, not a funds loss, and reaching it needs
  another wallet's database in this account's slot, which the full wipe
  (`deleteAllBackups`) and the link-record gates make rare (derived).
- **Same wallet, older content in the slot** is the funds hazard, and no
  hash binding touches it: the copy carries the right fingerprint, bark
  opens it, `discardPreservedDatabase` runs in `onOpened` and this device's
  newer database is gone (verified, same two sites). This is the shape of
  the 2026-10-10 hypothesis and of the open Tier 1 item "A live lost primary
  refills the slot until its row deletion arrives".

The plan therefore keeps the hash binding (it turns a stuck launch into a
clear refusal and covers the leftover-slot and placeholder cases) but puts
its weight on **ordering by database content**, which needs no app-side
counter to survive a change of primary.

### 2.2 Writers of the slot

One function writes the slot file: `WalletBackupService.performBackup()`
(verified: it is the only `copyItem` whose destination is
`Backups/db.sqlite`; every other site below reaches it through
`BarkWalletFFI.runBackupNow()`). It knows the wallet directory and nothing
about the wallet. The FFI object that calls it holds `cachedMnemonic` while
a wallet is open (verified: set in `tryOpenExistingWallet`, `createWallet`,
`importWallet` and the mnemonic store; cleared in `shutdownWallet`), so the
wallet hash is computable at every backup (`SecurityService.hashMnemonic`,
PBKDF2, the same value the KVS key, the link record and the registry rows
carry; verified).

| # | Site | When | Daemon | What it knows |
|---|---|---|---|---|
| W1 | `shutdownWallet(backingUp:)` → `runBackupNow()` | guided demote (`MigrationCloseReason.handover`), local-only delete; not on `primaryConflict`, `leavingWallet` or a full wipe | stopped, final `sync()` done (verified) | handle still set, mnemonic cached |
| W2 | `backupWallet()` from the iOS `.background` hook (`ArkeMobile.swift`) and the macOS scene-phase hook | every backgrounding | running (plain copy of a live file, §1) | same |
| W3 | `backupWallet()` from the manual button (`BackupStatusSectionView_iOS`, desktop `ManualBackupView`) | user tap | running | same |
| W4 | `backupWallet()` after a successful import (`importWallet`, `importWalletWithBackup` step 6c) and after `createWallet` (`BarkWalletFFI+WalletCreation.swift`) | once | running | same; the import sites already run after the phrase and server checks (I2) |
| W5 | `restoreWalletFromBackup()` shuts down *with* backup if a handle is open | never today: both callers sit under the `wallet == nil` guard (§1 addendum, `Wallet_Deletion_Backup_Skip.md` §9) | — | latent |
| W6 | `stampBackupTime` | every pass, including byte-identical ones | — | sets the slot's mtime to the writer's `Date()` (verified, §14.3 F2) |
| W7 | `createTimestampedBackup` | every changed pass; keeps five `db.sqlite.<ISO>` copies | — | write-only: no reader exists (verified by grep; only `cleanupOldBackups` and `deleteAllBackups` match the prefix) |
| W8 | `deleteAllBackups()` | full wipe only | — | the emptier; skips hidden `.icloud` placeholders (§9 side finding) |

`backupWallet()` is refused while `opportunisticBackupsSuspended` (deletion
window); `runBackupNow()` is not (verified).

### 2.3 Readers of the slot and what each knows about the wallet

| # | Site | What it reads | Wallet identity available |
|---|---|---|---|
| R1 | `WalletManager.restoreWalletIfNeeded` (launch step 0c, primary only, after the access verdict; also the promoted secondary, since `.devicePromotedToPrimary` → `initialize(forceReadOnly: false)` → the same function; verified) | existence, mtime, bytes (`backupMatchesLocal`) | handle nil. Readable: `DeviceLinkStore.record()?.walletHash` (UserDefaults), `securityService.getUbiquitousHash()` (KVS), the keychain mnemonic via `loadMnemonic()`; the access verdict two steps earlier already uses `record ?? KVS` as the expected hash (verified, `WalletManager.swift` layer 3) |
| R2 | `BackupSlotMonitor` (handover wait in `MakePrimaryFlowView_iOS`, branch B/C `ensureSlotIsLocal`, demote-side `waitForUpload` in `MakeSecondaryView_iOS`) | iCloud metadata only: upload/download status, content change date; never bytes | none needed; it gates timing, not identity |
| R3 | `getShareableWalletFileURL` / `DeleteExportStepView.exportWalletFile` | newer of local file and slot by mtime | none |
| R4 | `getBackupInfo` / `hasBackupAvailable` for the Backup status section and the make-primary copy ("backup made on …", H7) | mtime, size | none |
| R5 | `importWalletWithBackup` | a user-picked file, which may be an exported slot copy (`arke-backup-*.sqlite`); not the slot itself | the typed phrase; bark's fingerprint check → `backupBelongsToAnotherPhrase` with rollback (verified) |
| R6 | phrase-only `importWallet` | nothing: the import-time slot check mentioned in older docs is gone (verified: `hasBackupAvailable` has one caller, R1) | — |
| R7 | `deleteAllBackups`, `cleanupOldBackups` | directory listing | — |

### 2.4 What "newer" means today

- The slot's date is the **writer's clock at the end of the backup pass**
  (W6), not the database's last write. The local date is the file's mtime:
  bark's last write on **this device's clock**, or, right after a restore,
  the slot's stamp carried over by `copyItem` (derived from the F2 note; the
  comment at `performBackup` states it).
- R1 restores when `backupDate > localDate` strictly, with no tolerance,
  unless the bytes are identical (verified). On one device the slot is
  always "newer" than the file it was copied from, which is why the
  identity guard exists. Across devices the rule compares two clocks and
  says only "a backup pass finished later than this device's last write".
  It says nothing about which database holds more of the wallet's history.
- The restore path parks the local file and the open decides (D2); a copy
  that opens wins, and for the same wallet every copy opens.

### 2.5 Which direction loses what

- **Slot older than local, same wallet (restored today):** lost are all
  offchain changes since the backup. Incoming state mostly comes back, as
  long as the server still holds the mailbox rows (the slot's
  `bark_mailbox_checkpoint` is behind, so the replay re-reads them;
  `Device_Linking.md` §4.3, verified at 0.8.0, retention unverified).
  Outgoing state does not: spent VTXOs show as spendable until the server
  rejects them, a round the wallet already joined is forgotten (the
  2026-10-10 shape), and exit progress (`bark_exit*` tables, local only)
  regresses to the backup's point. This is the direction that costs funds
  or a forfeit.
- **Slot from another wallet:** no funds effect (§2.1), a stuck launch
  without a local file, a wasted restore with one.
- **Slot newer and ahead on every axis (the handover):** the restore is
  right and must keep working; branch A depends on it.
- **Divergent (each side has history the other lacks):** either choice
  loses something; only a server reconcile settles it. Today the slot wins
  silently.

### 2.6 Counter or content: what survives a change of primary

An **app-maintained counter** (incremented per backup pass, carried with
the slot) orders one linear lineage and nothing else: two primaries, or a
live lost primary, both continue from the same N and both write N+1, N+2,
so the counter cannot tell "older content" from "other branch", and it adds
a store that has to move with the primary (takeover adopts the slot's
value; a reinstall starts from nothing). It solves no case the database
itself does not already expose:

- **SQLite file change counter**, header bytes 24–27, incremented on every
  committed write transaction in rollback-journal mode (SQLite file format,
  "derived": bark sets no `journal_mode` anywhere under `bark/src` at
  `lib-0.9.0`, so the default rollback journal applies, which also closes
  the §1 journal question for 0.9.0). A 100-byte read, no SQLite API,
  readable on the slot file and on the local file. Monotonic along one
  lineage; carried by every copy.
- **`bark_movements` sequence** (`id INTEGER PRIMARY KEY AUTOINCREMENT`,
  verified at migration m0020; `sqlite_sequence` keeps the high-water mark
  even after deletes) and **`bark_mailbox_checkpoint.checkpoint`**
  (verified at m0023, written by `store_mailbox_checkpoint`; that bark only
  moves it forward is **assumed**, check the callers at the tag before
  building). Two semantic axes: "more wallet actions" and "read further in
  the mailbox".

Rule shape (the decision this plan proposes, pure and table-testable):

1. Identity first: the slot's binding hash must equal the expected hash
   (`record ?? KVS`, R1). Not equal → refuse, never park.
2. No local file → restore (nothing to order against). This is the
   reinstall and the first-promotion case; see §2.8 for what it means for
   the incident.
3. Local file present → compare content: slot **ahead on the change
   counter and not behind on either semantic axis** → restore (handover,
   branch C after a lost primary's last honest backup). Slot **behind or
   equal on the change counter** → keep local, no park (covers the lost
   primary's late backup when this device has moved on, the identical-bytes
   case, and every same-device relaunch). **Mixed** (counter ahead but a
   semantic axis behind, or the axes disagree) → refuse as divergence and
   surface it (§2.9); keep local.

This is a strict improvement on the two candidates in the Tier 1 item
(stamp vs `becamePrimaryAt`, mirror check in the hook): a lost primary's
backup is restored exactly when it is a later point of the same lineage and
nothing happened here since, and refused otherwise.

### 2.7 Binding format

**Sidecar, never in-file.** Writing into bark's database (an app table,
`PRAGMA user_version` / `application_id`) is off the table: foreign schema,
bark's migrations own the file. The sidecar is one JSON file next to the
slot, named **without** the `db.sqlite.` prefix so neither
`cleanupOldBackups` (which deletes beyond five by that prefix) nor the
timestamp filter mistakes it for a copy; proposed name `db.binding.json`,
added explicitly to `deleteAllBackups` and to the export step:

```
{ "format": 1,
  "walletHash": "<PBKDF2 hash, as in KVS>",
  "fingerprint": "<bark_properties.fingerprint of the copied file>",
  "changeCounter": 1234, "movementSequence": 87, "mailboxCheckpoint": 41,
  "fileSize": 1572864, "sha256": "<of the slot copy>",
  "writerDeviceId": "<local keychain device id>", "writtenAt": "<ISO>",
  "appBuild": "29" }
```

- The facts are read from the **copy** after `copyItem`, not from the live
  file, so sidecar and slot agree by construction; a `PRAGMA quick_check`
  on the copy before writing the sidecar makes the §1 F6 note real and
  turns a torn mid-transaction copy into "backup failed, slot unchanged"
  instead of a corrupt slot (the copy goes to a temp name and is renamed
  in only after the check).
- Reading `bark_properties`, `sqlite_sequence` and the checkpoint needs
  `import SQLite3` read-only (system library; not used in the project yet,
  verified by grep). At R1 the daemon is not running (the `wallet == nil`
  guard); at W2/W3 the copy is read, not the live file.
- iCloud Drive syncs the two files independently, so a reader can see a new
  sidecar with an old slot or the reverse. The `sha256` (or, cheaper,
  `fileSize` + `changeCounter` re-read from the local slot copy) decides
  whether the pair is consistent; an inconsistent pair is "not ready",
  treated as no restore on this launch, logged, retried next launch.
  `BackupSlotMonitor.ensureSlotIsLocal` gains the sidecar as a second item
  so branches B/C wait for both.
- Rejected: binding by the registry row or a new `DeviceRegistration`
  field (CloudKit-mirrored `@Model`, permanent once deployed; and the slot
  is per account, not per device). **This plan changes no CloudKit-mirrored
  `@Model` field.** The sidecar lives in the ubiquity container like the
  slot, scope `.fullWipeOnly`, one new `SharedStateWipeCoverage` entry.

### 2.8 Migration for slots written before the binding

A slot with no sidecar is **unbound** (every slot in the field today, builds
≤ 28). Facts readable without a sidecar: the slot file's own change counter
and `bark_properties` row, and the local file's, so rule 3 (content order,
same fingerprint on both files) works for unbound slots whenever a local
file exists. Only rule 1 (hash) is unavailable, and with no local file the
restore has no identity check beyond bark's own refusal on open, which is
exactly today.

- Proposed: unbound slots are restored under rules 2–3 for **one release
  train**; the first backup pass after the update writes the sidecar (W2
  fires on the first backgrounding; add one bound pass on the first open
  when `backupMatchesLocal()` is true, so an idle primary binds without
  waiting for a changed pass). After that train, unbound slots are refused
  with the §2.9 notice. A secondary promoting against an un-updated
  primary's slot during that train is the case the grace period exists
  for.
- The W7 timestamped copies are unbound forever and have no reader;
  proposed: stop writing them and delete the existing ones on the next
  bound pass (DECIDE, §2.12).

### 2.9 What the user sees when a restore is refused

Today the restore is silent either way. Proposed, smallest honest surface:

- **Keep local (slot behind or equal):** nothing visible; one notice-level
  log line with both counters and both dates, the field fingerprint for
  this change.
- **Refused (wrong hash, divergence, unbound after the grace train,
  inconsistent pair):** the wallet opens from the local file as today, and
  the Backup status section (`BackupStatusSectionView_iOS`, desktop twin)
  shows a persistent row "iCloud backup not used" with the reason and the
  two dates, plus a one-time banner on the Data screen on the first launch
  it happens. Divergence additionally offers "Check with the server", which
  runs the existing `reconcileAfterTakeover()` (recoverVtxos over the
  spendable ids) on the local database. No modal, no choice between the
  two databases offered to the user: the local one is the one bark can
  reason about, and the slot copy is not deleted, so a later session can
  still reach it through the export step.
- **Refused with no local file:** the launch open creates a fresh wallet
  (verified: the bindings' `WalletOpenArgs.createIfNotExists` defaults to
  `true` and the launch open passes nothing), which today runs the seed
  recovery scan. That is contract rule 3 behaviour and stays; the Backup
  status row says why the backup was not used.

### 2.10 Sweep: every writer and reader

| Site | Status |
|---|---|
| W1 shutdown final backup | covered: `performBackup` writes the sidecar on every pass |
| W2 background hooks (iOS, macOS) | covered: same function; the mnemonic is cached while open |
| W3 manual buttons (iOS, macOS) | covered: same |
| W4 post-import and post-create first backups | covered: same; no change to their ordering after the I2 checks |
| W5 `restoreWalletFromBackup` shutdown-with-backup | exempt-because: unreachable with an open handle today; gets `backingUp: false` in the same change so the latent trap closes (`Wallet_Deletion_Backup_Skip.md` §9, Tier 4) |
| W6 mtime stamp | covered: kept, the handover predicates still read it |
| W7 timestamped copies | DECIDE: stop writing (recommended) or bind each |
| W8 `deleteAllBackups` | covered: deletes the sidecar; the `.icloud` placeholder gap stays as filed in §9, now with the binding making a leftover harmless on the next device (wrong hash → refused) |
| R1 launch / promotion restore | covered: the decision in §2.6 replaces the date comparison |
| R2 `BackupSlotMonitor` | covered: waits for the sidecar too (B/C); the handover predicate unchanged |
| R3 export step newest-wins | covered: picks by change counter and same fingerprint, mtime as the tie-breaker, so a demoted device still exports the promoted device's newer slot |
| R4 status copy | covered: reads the sidecar's `writtenAt` when present, mtime otherwise |
| R5 backup-file import | partially covered: bark's fingerprint check stays the identity gate; the content order is **not** applied (the user chose the file). With a link record the picked file can be older than the linked wallet's database on this device; proposed: apply rule 3 there as a confirmation ("the file you picked is older than the wallet on this device"), DECIDE |
| R6 phrase-only import | exempt-because: does not read the slot |
| R7 listings | covered: sidecar excluded from the copy filter |
| Desktop target | exempt-because: parked; shares every Shared site above, no desktop build or test run |

### 2.11 Tests, device check, definition of done

**Unit (Swift Testing, `ArkeMobileTests`):**
- `SlotRestoreDecisionTests`: the pure rule over (expected hash, binding?,
  local facts?, slot facts?) → restore / keepLocal / refuse(reason), one
  row per branch of §2.6 including unbound-in-grace and unbound-after-grace,
  inconsistent pair, missing expected hash.
- `DatabaseFactsReaderTests`: fixture databases built in the test with
  SQLite3 (`bark_properties`, `bark_movements` + `sqlite_sequence`,
  `bark_mailbox_checkpoint`); the header change counter increments across
  committed transactions and survives a byte copy.
- `WalletBackupService` through the existing `backupDirectory` seam
  (`UserBackupRestoreTests` pattern): a pass writes slot and sidecar
  consistently; a failing `quick_check` leaves the slot untouched;
  `deleteAllBackups` removes the sidecar; `cleanupOldBackups` never does.

**Device check (two phones, signet; the Tier 0 definition of done):**
1. Must proceed: guided handover A → B. B's log shows the decision
   "restore: same wallet, counter a→b ahead, axes ahead"; B opens with A's
   last payment visible.
2. Must be refused: live lost primary. A in airplane mode still primary;
   B takes over (branch B) and makes one payment; A comes online and
   backgrounds, writing its older database into the slot stamped newer; B
   relaunches. Today B restores A's copy; after the change the log shows
   "keep local: slot behind on counter/axes" and B's payment is still
   there. This is also the device check the Tier 1 lost-primary item
   needs, so both close on one run.
3. Wrong hash: simulator only, via the test seam (a sidecar with another
   hash); the launch shows the Backup status row and the wallet opens from
   the local file. Not seed-touching, so simulator evidence is allowed
   here.

**Done means:** the two device runs recorded here with log lines, the
contract gains a rule ("the slot is restored only when bound to this
wallet and not behind the local database; divergence is surfaced, never
resolved by date"), `SharedStateWipeCoverage` lists the sidecar, the
fresh-context adversarial pass has returned and its findings are fixed or
filed, one ledger line per confirmed rework. Full mobile suite once, after
the pass.

### 2.12 The 2026-10-10 incident, honestly

Facts this plan would have changed: none that are known. Both log exports
show "Local wallet file is up to date" (§1), so no restore ran in the
sessions we have. If the user's earlier sessions held a reinstall followed
by a restore, that is rule 2 (no local file): the only copy is restored
under any rule, and the forgotten round comes from the backup being older
than the server, which no local check can see. What would have helped
there is a server reconcile after every slot restore, not only after a
takeover: `reconcileAfterTakeover()` already exists and marks server-spent
VTXOs as spent (verified at 0.8.0 in `Device_Linking.md` §14.1; the 0.9.0
re-read and the H4 in-flight caveat are the open Tier 1 item). Proposed
as a separate DECIDE below, because H4 means it can also remove a coin in
a failing round. The server-side mailbox paging bug (`dfd425d4a`) is
unaffected by anything here.

### 2.13 Calls Christoph owns

1. **Direction:** content ordering (change counter + two bark axes) instead
   of an app counter, with the hash sidecar as the identity gate (§2.6,
   §2.7). The alternative is the backlog's literal wording, an app counter,
   which §2.6 argues cannot order a change of primary.
2. **Refusal surface** (§2.9): silent keep-local, a Backup status row plus a
   one-time banner on refusal, no user choice between databases.
3. **Grace train for unbound slots** (§2.8): restore unbound slots under
   rules 2–3 for one train, refuse afterwards; or refuse from the first
   build.
4. **Timestamped copies** (W7): stop writing them and delete the existing
   five, or bind each (five more sidecars, no reader).
5. **Server reconcile after every slot restore**, not only after a
   takeover (§2.12), knowing H4 is open at 0.9.0.
6. **Backup-file import ordering** (R5): confirm-before-open when the picked
   file is older than the linked wallet's database, or leave the user's
   choice unguarded as today.
7. **Scope of the device day:** fold the Tier 1 lost-primary item into
   device run 2, which this plan recommends.

Before any build: verify the one assumed claim (bark only advances
`bark_mailbox_checkpoint`; read the `store_mailbox_checkpoint` callers at
`lib-0.9.0`), and confirm the change-counter behaviour on a real bark
database in the simulator (commit, copy, read bytes 24–27) before the
decision table is written against it.

### 2.14 Rulings and the scoped change (DECIDED 2026-12-10, Christoph)

**Rulings.** The item moves from Tier 0 to Tier 1 Multi-device, beside the
lost-primary item, and is downscoped to the content-order check alone. The
reasoning that carried both calls: the foreign-wallet half is already
refused by bark's open and undone by the D2 park (§2.1); the real paths to
a same-wallet older restore are the live lost primary after a takeover and
a device clock that was ahead when a backup was stamped (§2.4: the slot
then reads newer by date on every launch until the local file's date
catches up, and after bark's next write the bytes differ, so the identity
guard no longer saves it); no field evidence is confirmed; and the full
plan's cost (sidecar, iCloud pair consistency, migration, new wipe entry)
buys nothing against those two paths that the counter check does not.
Calls 1 and 7 of §2.13 are thereby decided (content ordering, lost-primary
item folded in); calls 2 to 6 are **deferred with the rest of §2**, not
rejected, and come back only if a field case or the sidecar work is
scheduled.

**In scope** (as decided; the change-counter mechanism below was built,
reviewed and withdrawn the same day for the tenure rule, §2.15. The scope
boundary, the deferred list and the device check stand; only the signal
changed).

- `restoreWalletIfNeeded`, the branch where both a local file and a slot
  exist: before the date comparison, read the SQLite file change counter
  (header bytes 24–27, big-endian) of the slot file and of the local file.
  Slot counter **behind or equal** → keep the local file, no park, one
  notice-level log line with both counters and both dates. Slot counter
  **ahead** → today's rule continues (date check, identical-bytes guard,
  D2 park and open). An unreadable header on either side → today's rule,
  logged, so the handover never regresses on a read error.
- The same comparison in `WalletBackupService.newerFile(preferred:other:)`
  for the export step (R3), with mtime as the tie-breaker, so a demoted
  device still exports the promoted device's newer slot and never an older
  one.
- A pure decision function for the first bullet (`SlotRestoreOrder` or
  similar, Shared), table-tested; a header reader tested on a real SQLite
  file whose counter is advanced by committed transactions and copied.
- One contract rule under Multi-device: "The launch restore never replaces
  a local database with a slot copy whose change counter is behind or
  equal; the date decides only among copies that are ahead."
- `MigrationCloseReason` and every writer stay as they are. No sidecar, no
  new file in the ubiquity container, no `SharedStateWipeCoverage` change,
  no CloudKit-mirrored field.

**Out of scope (deferred, §2.7–§2.9, §2.12).** Hash sidecar and identity
refusal, the semantic axes and divergence surfacing, the timestamped-copy
cleanup, the unbound-slot grace train, the Backup status row, the
post-restore server reconcile, the backup-file import confirmation, and W5's
`backingUp: false` (stays Tier 4).

**Change-counter premise, verified 2026-12-10** on the `iPhone 17e`
simulator wallet (header bytes read with a 100-byte Python read, no SQLite
API; screenshots `~/workspace/arke/data/sessions/screenshots/2026-12-10/` 151258–151738):

| Reading | Bytes 18/19 | Counter (24–27) | Version-valid-for (92–95) | After |
|---|---|---|---|---|
| 1 | 1 / 1 | 4580 | 4580 | app not running |
| 2 | 1 / 1 | 4586 | 4586 | launch, open and first sync |
| 3 | 1 / 1 | 4586 | 4586 | Receive tab, address generated (no write) |
| 4 | 1 / 1 | 4594 | 4594 | signet faucet receive, +₿10,000 |
| 5 | 1 / 1 | 4600 | 4600 | a later round/sync write |
| copy | 1 / 1 | 4600 | 4600 | `cp` of the live file |

So: bark runs the database in rollback-journal mode (bytes 18/19 = 1, no
`-wal`/`-shm` side files; this also closes the §1 journal question for
0.9.0 by evidence rather than by source), the counter advances on bark's
committed writes and a byte copy carries it unchanged. The §2.6 "derived"
label on the change counter is now **verified**. Observation worth keeping:
generating a receive address wrote nothing, so an idle wallet's counter can
stay flat across a session; the rule's "behind or equal → keep local" is
the right reading of equality.

**Device check (two phones, signet; Tier 1, but the Release Process keeps
the on-device check for anything touching funds).** Run 2 of §2.11 as
written: A in airplane mode still primary, B takes over and makes one
payment, A comes online and backgrounds, B relaunches and keeps its own
database with the "slot behind" log line. Then the handover A → B as the
restore that must still proceed. The clock case is pinned by the unit
table, not reproduced on device. The lost-primary item closes on the same
run if run 2 passes.

### 2.15 Build record (2026-12-10): the counter withdrawn, the tenure rule built

**What was built first, and why it went.** §2.14's change-counter check
was implemented as planned (`SQLiteFileHeader`, `SlotRestoreOrder`, the
counter comparison in `restoreWalletIfNeeded` and in `newerFile`, 30 tests
green). The fresh-context adversarial pass returned one CONFIRMED finding
that broke the premise: the SQLite change counter orders points on **one
file lineage**, and every scenario the rule targets is a **fork**. After a
takeover both devices continue committing from the same backup point, so
comparing counters compares write volume on each branch, not recency.
Three consequences, all traced in the source: (a) the lost-primary case
is caught only when the new primary out-wrote the lost one; (b) a relinked
ex-primary keeps its stale database on the hand-back whenever its counter
is higher, where today's date rule restores the slot correctly, a
regression on the designed flow; (c) a takeover that started a fresh
lineage from the seed is refused on hand-back by the counter gap. The
export step inherited the same fault. Ledger row 2026-12-10. The
simulator verification (§2.14 table) stands as a fact about bark's
database; it was the wrong fact to build on. §2.6's "lineage" wording
already said as much and this session did not read it against the fork
case.

**The rule that replaced it.** While a device is primary it is the
wallet's only writer, so a database it wrote *as primary* cannot be
behind anything. Only a database frozen when the device stopped being
primary (demoted, unlinked, conflict-lost) can be superseded, by the
device that was primary in between. So the question is not "which copy is
further along" but "did this device write the local file during its
current tenure":

- `SlotRestoreDecision.decide(localModified:primaryTenureStart:)` (Shared,
  pure): local file written **after** `becamePrimaryAt` →
  `.localIsAuthoritative`, nothing restored whatever the slot's date;
  written **before** → `.localPredatesTenure`, today's date rule and
  identical-bytes guard; either date unknown → `.undetermined`, today's
  date rule. Both dates are read on this device's clock.
- `DeviceRegistrationService.currentPrimaryTenureStart()`: the own row's
  `becamePrimaryAt` while the row is primary, `registeredAt` for a primary
  row older than the field (2026-05-12), nil otherwise. **Verified** that
  every path from not-primary to primary writes a fresh `Date()`: the
  vacant-primary claim and the wallet-changed claim in
  `registerCurrentDeviceUnprotected`, the new-row insert,
  `promoteThisDeviceToPrimary` (which `takeOver` ends in); demote and the
  conflict loser leave the old date but clear `isPrimaryDevice`, which the
  helper checks first.
- `WalletManager.restoreWalletIfNeeded`, both-exist branch: the decision
  runs before the date comparison; `.localIsAuthoritative` logs
  `⏭️ [WalletManager] Local database written during this device's primary
  tenure (local …, primary since …; slot date …) — keeping the local file`
  and returns. The other two cases log and fall through.
- `WalletBackupService.getShareableWalletFileURL(primaryTenureStart:)`
  and `shareableWalletFileURL(primaryTenureStart:)`: the same gate before
  `newerFile`; `DeleteExportStepView.exportWalletFile` reads the tenure
  start and guards against a second tap while the read is in flight.
- Contract rule 29 rewritten for the tenure rule. `newerFile` is back to
  its original form.

**Scenario walk (derived, the device run confirms):** lost primary alive
after takeover → B's local file was written after B's `becamePrimaryAt` →
kept, A's late slot copy ignored. Hand-back B → A → A's `becamePrimaryAt`
is fresh from the promote and its database's last write predates it →
date rule → B's final backup restored. First promotion with no local file
→ unchanged no-local branch, restored. Same-device relaunch → authoritative
(the slot is this device's own backup anyway). Clock ahead at backup time
→ authoritative, as long as the tenure start itself was stamped by a sane
clock (finding 3 below).

**Second adversarial pass (on the tenure rule), dispositions:**

- Finding 1 CONFIRMED, class 5: rule 29, the backlog entry and §2.14 still
  described the counter, and the rule cited this section before it
  existed → fixed: rule 29 rewritten, the backlog entry reworded, §2.14
  "In scope" marked superseded, this section written. Ledger row (same
  line as the counter withdrawal).
- Finding 2 PLAUSIBLE, class 2: a promotion whose slot restore fails or is
  skipped lets bark open the frozen database, after which it reads as this
  tenure's and is never retried → **not a regression**: under the date
  rule the first write already outdated the slot's stamp, so no retry
  happened there either; the difference the tenure rule makes is only
  that a *later* foreign stamp can no longer trigger a restore, which is
  the fix. Pre-existing hazard filed Tier 4 (Device registry cleanup),
  mitigated by the guided flow's download gates.
- Finding 3 PLAUSIBLE, class 4: a clock ahead at the primary claim and
  corrected later leaves a window equal to the skew in which writes read
  as predating the tenure → accepted and the rule's claim narrowed; no
  cheap signal distinguishes it.
- Finding 4 PLAUSIBLE, class 3: a primary row from before the field has
  no `becamePrimaryAt`, so the gate was inert on the oldest wallets →
  fixed with the `registeredAt` fallback (rule 15's own fallback; such a
  row can only have been primary since registration, since promotion and
  the field arrived in the same commit).
- Finding 5 CONFIRMED low, class 5: "both dates on this device's clock" is
  false right after a restore, because `copyItem` carries the other
  device's stamp until bark writes; no wrong outcome (it reads as
  predating and resolves to the slot's own bytes) → the doc comment and
  rule 29 now say so.
- Finding 6 low, class 3: the export's new unstructured task allowed a
  double presentation → in-flight guard added.
- Classes found sound by the pass: scope (reads only, own row and a local
  file date), stale tenure on a re-promoted device (none found), frozen
  mtime across every park/put-back move (all renames), registry
  unavailable at step 0c (undetermined → date rule), hand-back and
  lost-primary walks, export on a demoted device and a secondary.

**Tests:** `SlotRestoreDecisionTests` (4: during, before, at the instant,
missing dates), `WalletFileExportTests.tenureBeatsSlotDate` (export
through the backup-directory seam: tenure beats a newer slot date; no
tenure and a frozen database take the date rule). The counter tests went
with the counter. Scoped suites green; full mobile suite run once after
the second pass: 873 tests in 117 suites, all passed (`Arke Tests`
simulator, 2026-12-10).

**Device check (two phones, signet), owed, unchanged in shape from §2.14:**

1. Must be refused: A in airplane mode still primary; B takes over and
   makes one payment; A comes online and backgrounds (its hook writes the
   slot with a newer stamp); B relaunches. Expected log on B:
   `⏭️ [WalletManager] Local database written during this device's
   primary tenure … — keeping the local file`, and B's payment still in
   Activity. Closes the Tier 1 lost-primary item on the same run.
2. Must proceed: guided hand-back B → A afterwards. Expected log on A:
   `ℹ️ [WalletManager] Local database predates this device's primary
   tenure … — the date rule decides`, then the existing restore lines, and
   B's payment visible on A.
3. Read both launch logs for `⚠️ … Could not judge the local database
   against this device's primary tenure` (finding 4's inert case); it must
   not appear on either phone.

**Not verified in this session:** anything on a device; bark's `open`
alone (offline) writing the database; `copyItem` mtime preservation on
iOS 26 APFS (taken from the project's own comment, outcome-neutral per
finding 5); the desktop target, parked.

**Device check passed, 2026-12-11** (Christoph, two phones, signet, the
working-tree build on both; passed as reported, log lines not pasted into
this record): step 3 sanity launch on the primary showed the `⏭️ …
primary tenure … keeping the local file` line, so the tenure start is
readable on a real row; run 1 (A offline as the lost primary, B takes over
and receives from the faucet, A backs up manually and comes online, B
relaunches once the slot date on B showed A's backup time) kept B's
database with the `⏭️` line and the receive intact; run 2 (B hands back,
A promotes) logged `ℹ️ … predates this device's primary tenure … the date
rule decides` and the existing restore lines, with B's receive visible on
A; neither phone logged `Could not judge the local database`. Both backlog
entries closed into the Done log the same day.

### 2.16 A failed open leaves no trace (DECIDED and BUILT 2026-12-22, Tier 0)

**The hazard, reproduced.** `SqliteClient::open` creates and migrates
`db.sqlite`, then `Wallet::create` connects to the Ark server, writes the
identity row, and only then come the chain source and the recovery from seed
(**verified**, `bark-0.9.3` `lib.rs`, and by running the real `Wallet.open`
against closed ports, `FailedOpenTracesTests.barkLeavesATrace`). A failure in
between left:

- an empty file where there was none, or a frozen database with a new date;
  the tenure rule then read it as this primary's own and skipped the slot on
  every later launch;
- an identity without a recovery, which bark never makes up for;
- after a failed phrase import, a file every retry opened with
  `createIfNotExists: false`, so the import could not succeed again.

**Reach (derived).** The app opens `OnchainWallet.default` first, which already
fails without internet, before the database is touched. So the trigger is a
reachable chain source with an unreachable Ark server, or a connection lost in
between, not airplane mode.

**The change.**

- Every `Wallet.open` runs in `openLeavingNoTraces`
  (`WalletBackupService.beginOpen` / `endOpen`). After a failure an existing
  file gets its date back if it is still the same file, and one the open
  created is moved to `db.sqlite.unused`.
- `setAsideDatabaseWithoutWallet()` does the same for a killed process: at
  every launch, before a phrase import, before parking and before a headless
  open. It moves only a readable file without an identity, or one with the
  `db.sqlite.creating` marker beside it and no keys, coins, history or
  running action, and never while an open uses the directory.
- The headless relay open never creates a wallet and leaves a missing or
  frozen database to the next launch. A launch waits for a headless open.

**Reviews.** Three rounds, 2026-12-22. The first corrected the trigger and
found the import and headless siblings and a race that could move a restored
copy; the second found that the first redesign let a wrong picked file replace
the device's own database; the third an ordering gap after a killed import. All
fixed; the last fix (the set-aside before the stranded check in both imports)
is tested but had no further review.

**Recorded, not fixed.**

- A fresh or just restored database reads older than the tenure until bark's
  next write, so relay renewals wait for the next launch in that window.
- An `initialize()` during a backup-file import could move a wrong picked file
  before bark refuses it; no route found.
- A hot journal makes a leftover unreadable, so it is kept as if a wallet.
- A launch can wait up to about two minutes for a headless open that hangs.

**Tests.** `FailedOpenTracesTests`. The wiring in the launch, the import and
the headless path has no test.

**Device check passed 2026-12-22** as reported by Christoph, two phones on
signet: handover and back, phrase import after a reinstall, wrong then right
backup file. The Ark-server-down open itself was not provoked on a phone.
