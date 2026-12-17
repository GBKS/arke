# Bark FFI Bindings Migration: v0.29.0 → v0.30.0

**Date:** 2026-12-17
**Status:** DONE 2026-12-17. DECIDED 2026-12-17 (Christoph: "Yes, let's
do it now", on the four calls below). Tier 1 by the two funds-path gains
(B1, B2). Package switched, built green, adversarial pass returned five
findings (F1–F5: three doc corrections applied in place, two accepted and
recorded), full mobile suite green (889), signet simulator passed, phone
launch passed (Christoph, pending round count unchanged), all 2026-12-17;
see the record sections at the end. Uncommitted at the time of writing;
commit plan proposed. Done log entry under "Moved from the open list
2026-12-17".
**Bark Version:** v0.9.1 → **v0.9.2**
**FFI Bindings Version:** v0.29.0 → v0.30.0 (tag `v0.30.0+bark-0.9.2`,
annotated tag object `7f114130c08180ffa6ea118cccdfcc200bc0ca6b` on commit
`c853090c67dec6ff9c2fd297a48905f8c31e19ba`, which is also
`golang/v0.30.0`; the project pins the tag object as for v0.29.0). bark-ffi
is pinned by bark tag commit `b4eecb2b7c8e40b052b1630d41d1b310b41a347a`
(`bark-0.9.2`, `swift/rust/Cargo.toml`); uniffi stays 0.31.2. Binary
XCFramework checksum
`5caac0eca1d05e8eff7d01cdb9426a9790b1e5aa18e75dba394c81ef05e5a568`
(`Package.swift` at the tag).

Everything below was read on 2026-12-17 at tag `bark-0.9.2` in
`~/workspace/arke/upstream/bark` and at the two bindings tags in
`~/workspace/arke/upstream/bark-ffi-bindings` after `git fetch --tags`
(diff of `swift/Sources/Bark/Bark.swift`, diff of `ffi/src/`, diff of
`CHANGELOG.md`). Nothing was executed. The bindings repository itself
changed only generated files and a Kotlin POM license line between the
tags; the bump is a re-cut against bark 0.9.2.

## The four calls (DECIDED 2026-12-17)

1. Take the bump now, as Tier 1: the round-status fix (B1) and the
   daemon-driven recovery resume (B2) sit on funds paths.
2. The three schedule knobs stay `nil` (bark defaults), recorded with a
   comment at the `Config` site.
3. Nothing from `ArkInfo` is adopted in the bump. Filed: Tier 3 board
   pre-check against `maxBoardAmountSats` and `minBoardAmountSats`; Tier 4
   note that `tosLink` is the server's terms, not Arké's.
4. One Tier 2 backlog entry for the 0.9.1 arkoor-receive pending state
   (#2845, see "0.9.1 changelog corrections"). Not part of the bump.

## API changes (generated `Bark.swift`, the two tags diffed 2026-12-17)

All **verified** by reading the diff.

| Change | Repo impact |
|---|---|
| `maintenanceRefresh()` returns `MaintenanceRefresh?` instead of `String?`. New enum `MaintenanceRefresh { selfSigned(status: RoundStatus), delegated(roundStateId: UInt32) }`. | **Compile break, three sites:** `BarkWalletProtocol`, `BarkWalletFFI+Maintenance`, `MockBarkWallet`. Type change plus a log line per case; no caller on the policy path (the former X-Ray button was removed in the 0.29 bump). |
| `refreshVtxos(vtxoIds:)` returns `RoundStatus?` instead of `String?`. New enum `RoundStatus { confirmed(fundingTxid), unconfirmed(fundingTxid), pending, failed(error), canceled }`. | None: the only references are inside commented-out blocks in `BarkWalletFFI+VTXO`. The Unadopted doc's §3 table listed it as used; corrected. |
| `Config.init` gains three required fields between `vtxoRefreshExpiryThreshold` and `vtxoExitMargin`: `vtxoRefreshScheduleMargin`, `vtxoRefreshParticipationDelta`, `vtxoRefreshScheduleGrace` (`UInt16?`). `nil` = bark defaults 72 / 144 / 24 blocks on mainnet, 12 / 6 / 12 elsewhere (`config.rs` doc at the tag). Upstream reason: a custom `vtxo_refresh_expiry_threshold` that did not fit the defaults made the wallet fail to open with an error about fields apps could not set. | **Compile break, two sites:** `BarkWalletFFI.makeConfig` and the scratch `Config` in `BarkWalletFFI+ServerProbe`. Both pass `nil` (call 2). The app passes `nil` for the threshold too, so the open-failure case never applied. |
| `ArkInfo` gains `mailboxPubkey: String`, `maxBoardAmountSats: UInt64?` (zero = boards disabled), `maxOffboardInputs: UInt32`, `maxRoundParticipationInputs: UInt32?`, `maxRoundAmountSats: UInt64?` (zero = rounds disabled), `tosLink: String?`. | None at compile time: the app only reads `ArkInfo` from the FFI and never constructs one. Not mapped onto `ArkInfoModel` (call 3). |
| `BoardFundingInfo` gains `session: BoardCosignSession?` (`ephemeralServerPubkey`, `serverPubNonce`), defaulted `nil`. Fixes `boardPsbt` refusing the PSBT for an address from `boardFundingAddress` (0.9.1 dropped the session, so `board_psbt` expected the legacy script). New contract in the docs: call `boardPsbt` soon after `boardFundingAddress`, broadcast the funding transaction only after it returns, one cosign per session, a changed funding transaction needs a new address. | None: external-funding boards are unadopted. Recorded in the Unadopted doc. |
| Doc only: `stopDaemon` ("does not wait"), `stopDaemonWait` ("call this, then release the wallet, before you open the same datadir again; an open in that time fails with 'another process is already using datadir'"), `WalletOpenArgs.runDaemon` (what the daemon does and what to call without it), `RecoveryReport.skipped` (an exited VTXO goes in `exited`, not `skipped`; `skipped` is spent, in flight or invalid). The uniffi checksums of the two daemon methods changed because docstrings are part of the metadata; `ffi/src/muniffi/wallet.rs` shows no code change for them. | None. Deletion (`BarkWalletFFI+WalletCreation`) and `shutdownWallet` already call `stopDaemonWait` before the datadir is reused. The takeover reconcile in `WalletManager` reads `skipped` as "no longer spendable", which the corrected doc still supports. |
| Internal: `ffi/src/core/onchain.rs` wraps the chain source in `CachedChainSource` (bark #2957 era, `9be58c7d3`). | None visible; a new cache layer on the Esplora path. Watch the onchain sync lines in the simulator run. |

Not in the Swift surface: `createHtlc` / `claimHtlc` / `htlcPreimage`
(bark-only HTLCs between users), the `FlushReport` (ask 28 still open),
`metadata.destination_vtxos`, `bark-json`'s `payment_hash` /
`expires_at` on invoice info.

## Behaviour changes that matter to the app

### B1 — a round the wallet failed but the server finished now completes (#2978)

**Verified** in commit `37cc74a40` ("Ask for the round status after a
missed Finished event"). Before: a wallet that saw an event of a later
round before its own round's Finished event marked the round failed,
unlocked input VTXOs the server had already spent, and dropped the round
state it needed to claim the new VTXOs. Now: on a later-round event the
wallet asks the server for its participation status with the attempt's
unlock hash; when the server has it, the wallet checks the new VTXOs and
continues as after a Finished event; not found fails the round as before;
a failed request leaves the attempt ongoing and retries on the next round
event. The wallet has the unlock hash from the moment the server accepted
its payment, so a wallet that stopped while sending cosign signatures is
covered too.

Server side of the same MR: the server stores the mailbox id of
interactive participations; with `round_status_attestation_required` it
answers only when it stored that id. **Assumed:** Second's signet and
mainnet servers run that server version (they have been ahead of the
client at every bump so far). Not verifiable offline.

App relevance: the fix applies to the interactive rounds the app still
joins, offboards and onchain sends (`RoundState::process_event`'s attempt
branch, `round/mod.rs`; review F2). Delegated refreshes never enter that
branch, so the Failed row in `Scheduled_Refresh.md` §3.4 ("the daemon got
there first"), which under `.delegated` comes from the server dropping a
scheduled refresh (S4), is **not** affected; the first version of this
section and of the §3.4 note said otherwise and were corrected. In the
same MR, `sign_vtxo_tree` now tolerates a non-rejection error from
`provide_vtxo_signatures` (review, verified at `round/mod.rs`).

**Review F4 (PLAUSIBLE, accepted):** on a server error other than
NotFound the attempt stays ongoing with its inputs locked and is retried
on every later-round event; `participate_ongoing_rounds` loops until no
participation is ongoing, so an interactive FFI call could block on a
server that does not implement the status RPC (tonic Unimplemented). The
RPC exists since bark-0.9.0 and both the 0.9.1 and 0.9.2 server handlers
answer NotFound when the attestation filter fails, so only a pre-0.9.0
server triggers the stuck shape. Second's servers have answered the 0.9.1
client's calls since 2026-12-11, which needs 0.9.1 or later (#2848), so the
assumption above is bounded; not verifiable offline.

### B2 — the daemon resumes an interrupted recovery from seed (#2986)

**Verified** in `ae68a6555` and `b4d3165ec`. Before: only `Wallet::sync`
drove a recovery left in progress, and the daemon called it once at
startup (not at all when the server was unreachable then); the missing
VTXOs stayed locked until the next restart, and while the recovery had
yet to read the regular mailbox, the mailbox process left every received
arkoor package to it, so incoming payments waited too. Now: the periodic
daemon sync calls `sync_pending_recovery` and `catchup_recovery_vtxos` on
every tick (`daemon/mod.rs`; both functions already existed at 0.9.1 and
were only reached from `Wallet::sync`), after Lightning receives and
HTLCs with claim deadlines. The change is within a session; between
launches the startup sync already covered it (review F5 corrected the
first wording here and in the backlog entry).

App relevance: `openImportedWallet` switches on `recoveryStatus()` and
keeps `.inProgress`; `retryRecoveries` in `BarkWalletFFI+WalletCreation`
re-runs `recoverVtxos` for `failed` ids right after import. Both stay.
The takeover reconcile's `recoverVtxos` call (`WalletManager`) fails only
while a drive holds the recovery lock, which the daemon's tick holds for
microseconds when nothing is pending (review, class 2 sound). The Tier 4
"lost `foreign` retry pass" item and the Unadopted `pendingRecovery()`
entry should reference this. Nothing changes in the app for the bump.

### B3 — HTLCs between two users (bark, not the FFI)

**Verified** in the changelog and `m0045_htlc_preimage.rs`. New
`HtlcVtxoPolicy`, new movement subsystem `bark.htlc` with `send` /
`receive` kinds that stay pending until settled. `MovementCategory` maps
unknown subsystems to `.unknown`, so a `bark.htlc` movement would render
as unknown without trapping. No creator exists in the app, and the server
would only deliver one if a third party built on it. Nothing to do now;
recorded in the Unadopted doc.

### B4 — database schema 44 → 45

**Verified:** migration 45 adds the `bark_htlc_preimage` table;
`m0021` widens a policy match to `_ => false` (lightning-HTLC migration
only; a re-run on an existing wallet does not happen). The first version
of this section derived that a 0.29 build could not reopen a schema-45
database; **false** (review F3, CONFIRMED): `try_migration` in
`persist/sqlite/migrations/mod.rs` bails only when the database is
*behind* a migration's `from_version`, a database ahead of the build
skips every migration and `SqliteClient::open` has no ceiling check, so
the 0.29 build opens a schema-45 database and ignores the extra table.
Harmless in both directions. Same rule as always: never recreate from
seed to fix a database problem.

### B5 — `CachedChainSource`

Internal to the FFI's onchain wallet. **Derived** (review): tip and
transaction status are cached for 10 s; the exit transaction manager
bypasses the cache through `refresh_tx_status`. App-side block height
reads may lag by up to 10 s plus the poll interval; nothing in the app
acts on a height within that precision. The simulator run checks the
onchain sync lines look as before.

### B6 — `sync_force_exited_vtxos` rewritten (review F1, PLAUSIBLE, accepted)

Not in the changelog. **Verified by the reviewer** at `bark/src/lib.rs`
and `exit/mod.rs` (`Exit::release_vtxo_without_exit`): the per-block scan
that notices a VTXO's exit transaction on-chain without this wallet (same
seed on another phone, a third party) now claims the VTXO as `Exited`
*before* starting its own exit, starts exits one at a time and leaves a
VTXO whose start failed as "exited without an exit" to retry next block,
and moves such a VTXO back to Spendable when its exit transaction leaves
the mempool. In the window between a failed start and the next block's
retry the VTXO is `.exited` with no entry from `getExitVtxos()` and no
`pending_exit` contribution. App side: `VTXOListView_iOS` maps `.exited`
into its spent bucket, `DeletionForfeitWarning` drops it from the at-risk
set, and the balance total falls by its amount until the retry. Transient,
bounded by one block, and only on the resurfaced-phone or third-party
shape. Accepted and recorded; not traced through `ExitClaimSequence` or
`PersistentExitCache` (both read exit entries, which this VTXO has none
of, so they do not see it).

## 0.9.1 changelog corrections (already in the current build)

Upstream added twelve entries to the **0.9.1** section (`d49e76f1c`,
"Correct 7 0.9.1 entries and add 12 missing entries"). They describe
behaviour the 2026-12-11 bump already shipped to `main` without the
migration doc knowing. **Verified** that each sits in the 0.9.1 section of
the changelog at `bark-0.9.2` (old-file hunk offsets 43 to 245 fall inside
`# v0.9.1`, which started at line 9). Two matter:

- **Received arkoor payments are credited only once the server registers
  their VTXOs** (#2845). Until then they are a pending movement; a payment
  whose VTXOs were double spent on-chain is never credited.
  `WalletActionCheckpoint` has a new `ArkoorReceive` variant. **Verified**
  present at `bark-0.9.1`: `bark/src/actions/arkoor_receive.rs` exists at
  `712053a`. The Activity list, the balance card's Pending figure and the
  payment-received sound and notification were never reviewed against a
  pending receive. Filed as Tier 2 (call 4), not part of the bump.
- **Locking VTXOs on a movement is deprecated** (#2848); "the new protocol
  needs a server on 0.9.1 or later". Informational.

The rest: server pubkey refused as a client pubkey (#2915, new
`ArkoorConstructionError::ServerKeyAsUserKey`), a waiting drive waits for
an action another driver holds (#2905), `bark exit start --vtxo` reports
VTXOs it cannot exit (#2911, CLI), `BARK_DATADIR` (#2912, barkd), the
Docker image (#2903), the `refresh_server` → `reconnect_server` rename
(#2880, already in the 0.29 doc), NWC service-key binding (#2898),
`/notifications/wait` (#2836, bark-rest), on-chain exit metric rename
(#2741, server). Corrections: `bark create --force` can still delete the
old wallet when a later step fails (chain source unreachable); the
`PaymentRequest` option kind is passed to `send` as `method`; MR numbers
2885 → 2918 on three entries. None touch the app.

## Sweep (every site the diff touches)

| Site | Verdict |
|---|---|
| `BarkWalletFFI+Configuration.makeConfig` | changed: three schedule knobs `nil` with the defaults in a comment |
| `BarkWalletFFI+ServerProbe` scratch `Config` | changed: three `nil`s |
| `BarkWalletProtocol.maintenanceRefresh` | changed: returns `MaintenanceRefresh?`, doc updated |
| `BarkWalletFFI+Maintenance.maintenanceRefresh` | changed: returns the typed value, one log line per case |
| `MockBarkWallet.maintenanceRefresh` | changed: return type, still `nil` |
| `WalletManager` and views | exempt: no caller of `maintenanceRefresh`; `getArkInfo` reads the FFI struct and maps a fixed field list, so the new fields are ignored |
| `BarkWalletFFI+VTXO` commented-out `refreshVTXOs` / `refreshVTXO` | exempt: dead code inside `/* */`; left as is |
| `ArkInfoModel` (ArkéUI) | unchanged by decision (call 3) |
| `BoardFundingInfo` / `boardFundingAddress` / `boardPsbt` | exempt: never called |
| Deletion and `shutdownWallet` `stopDaemonWait` | unchanged; already satisfy the corrected doc |
| `MovementCategory` | unchanged: `bark.htlc` falls to `.unknown` (B3) |
| `.exited` consumers (`VTXOListView_iOS`, `DeletionForfeitWarning`, balance total) | missed by the plan, found by review F1; unchanged, transient state recorded in B6 |
| Takeover reconcile `recoverVtxos` (`WalletManager`) | exempt: non-fatal catch; the daemon's recovery lock is held for microseconds when nothing is pending (B2) |
| `Scheduled_Refresh.md` §3.4 | note corrected after review F2: #2978 does not touch that row |
| `Bark_Bindings_Unadopted_API.md` | baseline, "New in v0.30.0", 0.29 "not exposed" list corrected, §3 row corrected |
| `Open_Follow_Ups.md` | Tier 1 Exits entry for the bump; Tier 2 arkoor-receive entry; Tier 3 board pre-check; Tier 4 `tosLink` note and baseline line |
| Desktop targets | compile via Shared; no desktop build (parked) |

## Verification

1. Package switched in Xcode (Christoph): `bark-ffi-bindings` revision
   `7f114130c08180ffa6ea118cccdfcc200bc0ca6b`. Confirm `Package.resolved`
   shows commit `c853090…` and the DerivedData checkout has the new
   `Bark.swift` (grep `MaintenanceRefresh`).
2. `XcodeRefreshCodeIssuesInFile` per edited file, one `BuildProject`.
3. Scoped suites: whatever mocks the protocol (`MockBarkWallet` compiles
   into the two DEBUG suites), `RefreshExclusionTests`,
   `BalanceRefreshCardStateTests`.
4. Fresh-context adversarial pass on the uncommitted diff, area "bindings
   bump / rounds and recovery".
5. Full mobile suite once, after the pass.
6. **Signet simulator (`iPhone 17e`)**: launch on the existing wallet
   (first wallet to cross schema 45, B4); expect a clean open, bark's
   flush lines as on 0.9.1, onchain sync lines as before (B5), no new
   warning class. Faucet one coin if the faucet cooldown allows.
7. **Phone, one launch export**: clean open on schema 45, pending round
   count unchanged, `wakeDaemon` line on a foreground return.
8. Record: this file's status, Unadopted doc, Done log entry, rework
   ledger line if anything above had to be revisited.

## Build and review record (2026-12-17)

Package switched in Xcode (tag object `7f11413`), `Package.resolved` at
`c853090`, the active DerivedData checkout at the same commit (`enum
MaintenanceRefresh` present in the generated `Bark.swift`). IDE build
green (14 s incremental); live diagnostics clean on the protocol, the
mock and `BarkWalletFFI+Maintenance`; `BarkWalletFFI+ServerProbe` shows
one pre-existing warning at its `finish` call, not in the edited lines;
the diagnostics call on `BarkWalletFFI+Configuration` returned a tool
error, the build covers it. The two scoped refresh suites ran through
`xcodebuild test` on `Arke Tests` (TEST SUCCEEDED; the XCTest summary line
reports Swift Testing suites as 0 executed, so the full-suite log is the
count that matters).

Fresh-context adversarial pass (`fault-class-reviewer` agent, read-only,
on the uncommitted diff; it read the generated Swift diff
`f7df465..c853090`, bark `712053a..b4eecb2` for `ffi/`, `bark/src/`, the
server's RPC handler and protos, and the changelog). Dispositions:

| # | Finding | Class | Disposition |
|---|---|---|---|
| F1 | PLAUSIBLE: `sync_force_exited_vtxos` rewritten; a VTXO can be `.exited` with no exit entry for one block after a failed exit start, so the X-Ray list, the forfeit warning and the balance total treat it as gone until the retry | 4 | accepted, recorded as B6 and in the sweep |
| F2 | CONFIRMED: the §3.4 note in `Scheduled_Refresh.md` and this doc's B1 said #2978 fixes the "daemon got there first" Failed row; under `.delegated` that row comes from S4 and the fix covers interactive rounds only | 5 | fixed: note and B1 rewritten; rework ledger line |
| F3 | CONFIRMED: B4 claimed a 0.29 build cannot reopen a schema-45 database; `try_migration` skips migrations a database is already past and `open` has no ceiling check | 5 | fixed: B4 corrected; same ledger line |
| F4 | PLAUSIBLE: the #2978 status request never fails an attempt on a non-NotFound server error, so an interactive call could block on a server without the RPC; bounded to pre-0.9.0 servers | 4 | accepted, recorded in B1 |
| F5 | minor: "between launches" in the backlog entry and B2; the change is within a session, on every daemon tick | 5 | fixed in both |

Also from the pass, sound where checked: `nil` for all four schedule
knobs validates on both networks (`check_refresh_schedule`: mainnet
144 ≥ 36, signet 24 ≥ 24, strict less-than); bark's `config.rs` changed by
one doc comment between the tags, so validation is identical to what the
0.29 build ran; `maintenanceRefresh` has exactly the two conformers plus
the `ExitClaimWallet`-only recording stub in `ExitProgressTests`, no
other caller; every datadir reuse path goes through `shutdownWallet` →
`stopDaemonWait` → `wallet = nil`, and the import wipe-and-retry's `try?`
on the stop would make the next open throw, not hang (pre-existing);
`ArkInfo` is never constructed by the app; the 0.9.0 → 0.9.1 `types.rs`
diff shows no `Movement`, `Vtxo` or `Balance` field or status-string
change, so #2845 and #2848 did not move the FFI surface the app reads.

The reviewer did not verify, and neither has anything here: any
execution; Second's server version and whether
`round_status_attestation_required` is set; F1's app-side handling in
`ExitClaimSequence` / `PersistentExitCache` beyond the two filters;
`tip_watcher/*` and `chain/cache.rs` beyond the policy header; `htlc/*`;
whether a failed or canceled self-signed round makes `refreshVtxos` /
`maintenanceRefresh` throw (doc claim only; the app runs `.delegated`).

### Full mobile suite

**889 tests in 122 suites passed** (`xcodebuild test` on `Arke Tests`,
2026-12-17 14:38, after the review; no code changed after the pass, the
review's fixes were all doc corrections). The count includes the sibling
session's What's New suite in the same tree.

### Simulator, signet wallet (2026-12-17 14:44 to 14:46, `iPhone 17e`)

Built with `xcodebuild` for the 17e destination, installed and launched
with `simctl` over the existing wallet (the same three-coin wallet as the
0.29 run: two 10,000-sat coins with pending participations, one
48,954-sat coin expired at 332265 that the server rejects), logs read
with `log show --info --debug`.

- **Schema 45 crossed**: `bark_htlc_preimage` exists in the wallet's
  `db.sqlite` after the launch (read-only `sqlite3` query); no migration
  or panic line, no `another process is already using datadir`.
- Open sequence identical to 0.9.1: `Starting daemon for wallet 8bda8beb`,
  `[OPEN] Seed recovery not run`, the known `[OPEN] Server connection
  FAILED` lazy-cell line (feedback §2.13), `start_daemon while daemon was
  already running`, Step 1 reconnect successful 1.5 s later, `[SYNC] Sync
  completed`, onchain wallet synced and history stabilized after two
  rounds (B5: nothing visibly different on the Esplora path).
- bark's flush: `Server rejected 1 unusable input(s) of a scheduled
  refresh ([8f2f…:0]); scheduling the rest` twice within 1.3 s, and the
  delegated maintain `Refreshing 1 VTXOs (0.00048954 BTC, fee = 0)` for
  the expired coin, both exactly as on 0.9.1 (same planner, same
  defaults with the three knobs at `nil`).
- The app's reconcile: `3 spendable VTXO(s), 2 pending round state(s), 1
  due per bark, 0 of those in flight or exiting, 1 actionable (48954 sats),
  0 held back, tip 335548, threshold 36`; the balance card offers the
  manual refresh for the expired coin; reminder scheduled 66 blocks out.
  No resubmission, no new warning class in the 100 s watched.

Not exercised: a faucet coin arriving, a foreground cycle (`wakeDaemon`
was checked on 0.9.1 and the FFI code for it did not change), any
interactive round (B1), a recovery in progress (B2), an exit (B6).

### Phone, mainnet wallet (2026-12-17, verification step 7)

Christoph launched the working-tree build on his phone (mainnet wallet,
primary): clean open on schema 45, **pending round count unchanged**
across the bump, so bark's planner kept the five app-placed
participations as it did on 0.9.1. Reported by Christoph, no log export
read for this step; the simulator run above is the executed log evidence
for the open sequence.
