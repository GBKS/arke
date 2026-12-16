# Bark FFI Bindings Migration: v0.28.0 → v0.29.0

**Date:** 2026-12-11
**Status:** DECIDED 2026-12-11 (Christoph: "let's do the bump next",
two-step shape, `delegated` strategy from the start, the two upstream gaps
go into the feedback doc). **Built, reviewed (eight findings, three fixed,
five accepted and recorded), full suite green (873), signet simulator
cycle passed the same evening, phone launch export read 2026-12-12 (step
7) and passed**, see "Build and review record", "Simulator, signet
wallet" and "Phone, mainnet wallet". Step 1 is DONE 2026-12-12 and in the
Done log; uncommitted, commit plan proposed. Step 1 (this document) is the
bump itself; step 2 (retire the app's own scheduling pass down to display,
reminders and whatever dust handling bark's planner leaves open) is a
separate change, filed in `Open_Follow_Ups.md` Tier 1 → Exits. Tier 1,
funds path: adversarial pass, then the full suite, then the signet
simulator and one phone launch before it is recorded as done.
**Bark Version:** v0.9.0 → **v0.9.1**
**FFI Bindings Version:** v0.28.0 → v0.29.0 (tag `v0.29.0+bark-0.9.1`,
annotated tag object `97f19ca1320c742aa7eeeeea2a5bfb16e76f1f59` on commit
`f7df465727beadd293d260a790da35af436d9208`, which is also
`golang/v0.29.0`; the project pins the tag object as it did for v0.28.0).
`bark-ffi` moved into the bark repository as its `ffi/` crate and is pinned
by bark tag commit (`712053abb69190c6a6a622ec4a6655ac8be84333` for
`bark-0.9.1`, `swift/rust/Cargo.toml`); uniffi stays 0.31.2. Binary
XCFramework checksum
`cb09977f53dfa9a36afd053411599413e181bfdbdb540c54b9b4585bfa48260d`
(`Package.swift` at the tag).

Everything below was read on 2026-12-11 at tag `bark-0.9.1` in
`~/workspace/bark` (`git show bark-0.9.1:<path>`; the checkout HEAD is
`dea6b00a8` on master) and in the stale bindings checkout at
`~/workspace/bark-ffi-bindings` after `git fetch --tags`, by diffing the
two release tags' `swift/Sources/Bark/Bark.swift`. Nothing was executed.
The DerivedData checkout gets the new tag only after the package switch.

## Why this bump

From the bark 0.9.1 CHANGELOG, all **verified** at the tag:

1. **Two vulnerability fixes on paths Arké uses.** A delegated round whose
   new VTXOs bark held only in memory could be lost when the server
   reported it not found (#2811); every refresh Arké makes is delegated.
   A repeated HTLC VTXO in a Lightning receive could extract the preimage
   for a partial payment (#2821). A Lightning receive could fail when the
   tip advanced after the grant (#2877).
2. **Mailbox reconnection.** The daemon resubscribes to the mailbox within
   seconds after the stream breaks, and `wakeDaemon` replaces a connection
   that died while the app was suspended (#2774, #2935). Upstream filed
   this as the fix for Lightning receives that took minutes to arrive, a
   shape we have seen in the field.
3. **bark schedules refreshes itself** (#2885, #2940): a delegated refresh
   for every spendable VTXO, planned on every `sync`. This overlaps
   `Features/Scheduled_Refresh.md` and is why step 2 exists.

## API changes (generated `Bark.swift`, the two tags diffed 2026-12-11)

| Change | Repo impact |
|---|---|
| `Config.init` loses `serverAccessToken` and gains a required `autoRefreshStrategy: AutoRefreshStrategy?` between `vtxoExitMargin` and `boardLifetime`. New enum `AutoRefreshStrategy { delegated, selfSigned, disabled }`, `nil` = self-signed. | **Compile break, two sites:** `BarkWalletFFI.makeConfig` (`.delegated`, DECIDED 2026-12-11) and the scratch wallet in `BarkWalletFFI+ServerProbe` (`nil`, it never refreshes). `NetworkConfig.arkServerAccessToken` stays on the Codable struct (stored configs decode it) and is no longer passed anywhere. |
| `WalletProtocol.maintenanceDelegated()` removed. `maintenance()` and `maintenanceRefresh()` follow the strategy; `maintenanceRefresh` still returns `String?`, now the round state id under `delegated` instead of a round status. | **Compile break:** `BarkWalletProtocol`, `BarkWalletFFI+Maintenance`, `MockBarkWallet`, `WalletManager+Operations.maintenanceDelegated` and the commented-out X-Ray button that called it. Removed, not rerouted: nothing on the policy path called it (`Scheduled_Refresh.md` §5). |
| `WalletProtocol.refreshServer()` removed; `reconnectServer()` added. **Not the same contract** (review F3): 0.9.0 `refresh_server` reused the existing channel and let tonic reconnect underneath; 0.9.1 `reconnect_server` always dials a new connection, runs `check_server` (fee schedule, safety limits, pinned keys) and swaps it in, keeping the old one on failure. | **Compile break:** protocol, `BarkWalletFFI+Server`, mock, `WalletManager+Refresh.refreshServer` (launch Step 1) and the backup-import server check in `WalletManager+Wallet`. Renamed through; every `performRefresh` now opens a fresh connection, and a foreground return does it twice (`wakeDaemon` reconnects as well). Accepted for step 1; the phone export is the check for Step 1 reporting disconnected more often than before. |
| `WalletProtocol.wakeDaemon()` added: restart the daemon on a new connection, or start it; returns at once; the previous daemon gets **2 s** (`RESTART_DRAIN_TIMEOUT`, `daemon/mod.rs`) then is aborted. | Adopted: on the protocol, called when the scene returns to `.active` from `.background` (`ArkeMobile.swift`) through `WalletManager.wakeDaemonAfterForeground`, which skips read-only mode, a missing handle and a wallet not yet open (review F4). Launch keeps `runDaemon` after the open. |
| `OnchainBalance` gains `immatureSats` (coinbase); `totalSats` now includes it. | None at compile time (read only). Logged next to confirmed and pending. |
| `stopDaemonWait` semantics: a second waiter waits for the first; a start made while a call waits goes ahead. | None at compile time. Teardown paths (`shutdownWallet`, deletion) do not start the daemon; `wakeDaemon` on foreground must not run on a closing wallet, so it goes through the same `wallet` guard every other call uses. |
| `NotificationHolder.nextNotification` while another call is pending now throws instead of returning `nil`. | None: one consumer loop (`WalletNotificationService`). |
| `walletExists` also throws when the directory cannot be inspected; `clearLogger` doc; `barkAttachOSLogger` can now be called again to replace the logger. | None. |
| Not in the Swift surface: the three schedule knobs (`vtxo_refresh_schedule_margin` / `participation_delta` / `schedule_grace`), the `FlushReport` (stale, unrefreshable, rounds-disabled), the new `ArkInfo` limits (`max_round_participation_inputs`, `max_round_amount`, `max_board_amount`), `metadata.destination_vtxos` on arkoor sends, `MaintenanceRefresh` as a type. | Recorded in `Bark_Bindings_Unadopted_API.md` and, for the flush report, as feedback ask 28. |

## Behaviour changes that matter to the app

### B1 — bark plans and submits scheduled refreshes on every sync

`Wallet::sync` ends with `flush_refresh_schedule_after_round`
(`bark/src/lib.rs`, the last statement of `sync`), which runs the pure
planner in `bark/src/refresh/planner.rs` and submits what the server does
not hold yet. The daemon also flushes on every refresh-input change and
every new block (`daemon/mod.rs`, `run_refresh_schedule_process`). This
runs under **every** strategy; it cannot be turned off from the config.

Planner rules, verified in `planner.rs`:

- Auto height: `expiry − (threshold − margin)`. Defaults 216 − 72 = **144
  blocks before expiry on mainnet**, 36 − 12 = **24 on signet**
  (`WalletSnapshot::auto_height`, `config.rs` defaults).
- Clusters: unassigned VTXOs join a participation while the expiry spread
  stays within `participation_delta` (144 blocks mainnet, 6 signet) and
  the server's input and amount caps allow; the cluster takes the soonest
  height (`join_clusters`).
- Existing participations: "A pending participation changes only for a
  request naming its inputs, a lost input, a VTXO joining it, a rider
  leaving it for an earlier one, or an earlier height. It is never
  dropped." A participation within `freeze` blocks of its height (12
  mainnet, 2 signet) is left alone. An app-placed participation at an
  earlier height than the auto height is kept (`keeps_requested`,
  `keep_open`).
- Riders: must- and should-refresh VTXOs are placed in the soonest
  scheduled participation with room, whatever its expiry spread
  (`place_riders`). Expired dust therefore rides along with the next real
  coin's scheduled refresh, which is our §3.11 rule 4.
- **No 330-sat floor anywhere in the planner** (grep for dust / P2TR / 330
  found nothing). A cluster of unexpired dust is submitted alone, fails at
  bark's own participation build with the "vtxo amount must be at least
  0.00000330 BTC" error, and "a refused or failed participation waits for
  the next flush": one warning per sync. Feedback ask 27.
- A flush reports `stale` participations (past height + grace, 24 blocks
  mainnet) with "exit their VTXOs", and `unrefreshable` ones (over the
  server's per-participation amount cap). Logged only; nothing crosses
  the FFI. Feedback ask 28.

### B2 — the app's pass after the bump

Our pass (`VTXORefreshService.checkAndRefreshVTXOs`) runs after a sync or
a movement event, so bark has already scheduled any new VTXO by then and
Guard C reports it covered. What remains of our pass:

> **Corrected 2026-12-12 (step 2 review, F1):** "Guard C reports it
> covered" is false. A planner-placed scheduled refresh writes no pending
> movement until the server runs it and locks no input
> (`bark/src/refresh/mod.rs` `submit_planned_participation`,
> `round/mod.rs` `join_delegated_round` doc), and the binding's
> `RoundState` has no input list, so the app cannot see per coin what
> bark scheduled. Under this step's code the pass would therefore have
> re-submitted every bark-scheduled coin at its own earlier height, one
> superseded participation per coin per lifetime (not a loop: the app's
> participation does carry a movement). Neither run below showed it
> because both wallets held only app-placed participations from 0.9.0.
> Step 2 (`Features/Refresh_Pass_Retirement.md`, R8/R9) removes the pass
> and bases the card on bark's due set instead.

| Our rule | After the bump |
|---|---|
| §3.2 height, `expiry − threshold` | read live, so it becomes `expiry − 216` on mainnet: 72 blocks **earlier** than bark's auto height, still inside Second's 288-block free window (fee 0 either way). bark keeps the earlier schedule, so no height fight. **But (review F2):** with the app open, the daemon's maintain under `delegated` submits a next-round refresh for every must-refresh VTXO whose participation is not frozen, as soon as the must window opens (216 blocks out). bark's own auto-height participation (144 out) is not frozen then and is pulled forward; the app's participation at 216 out is at or below the tip by then, hence frozen and kept. bark's planner height only matters for a wallet closed through the must window. Step 2's premise "bark's height rule equals ours" therefore holds only for a closed wallet; on a fee-charging server the daemon's next-round pull is what an open wallet pays. |
| §3.3 due set to the next round via `refreshVtxosDelegated` | under `delegated`, the daemon's flush does the same submission itself (`flush_refresh_schedule_and_maintain_if_due`). **Changed upstream (review F1, CONFIRMED):** 0.9.1 `refresh_vtxos_delegated` no longer refreshes only the ids it is given. It runs the planner with a `Delegated` request, which adds every must-refresh VTXO and, once that set is non-empty, every should-refresh VTXO (threshold + 28 blocks, uneconomical to exit, exit depth at half the max) that is not in a frozen participation, pulling them out of their scheduled participations and superseding those states. So every next-round call the app makes, the §3.3 one and the dust pad, submits more than it names, and the §3.11 fee bound on the pulled-forward coin does not bound what bark adds. Not a funds path: a fee and accounting path, and the daemon's own maintain does the identical pull as soon as the must set is non-empty, so the app's calls add no cost class of their own. Accepted for step 1, recorded here; the log line understates the inputs. |
| §3.11 dust: ride along (rule 4) | bark places expired dust as riders itself. Unexpired dust: bark fails each flush (B1); ours still folds it into a scheduled refresh. |
| §3.11 dust: pad with a host (rule 2) | ours names a bark-scheduled host in a next-round request; the planner opens the host's participation, resubmits its siblings at the same height superseding it, and the new next-round participation is frozen from then on, so bark's next flush matches everything: **no churn** (review F7, traced in `keep_open` / `finish`). Hosts are single-input by F9 of the first plan anyway. |
| §3.11 dust: ride along at a scheduled height (rule 2c / 4) | ours appends dust to a `Scheduled` request at the real coin's height; the planner re-clusters the requested ids by expiry span against `participation_delta` (144 mainnet, 6 signet), so dust whose expiry lies further from the real coin than that forms its own cluster, is submitted alone, fails bark's 330-sat check, and `request_delegated_refresh` returns the failure for the whole call although the real coin's participation was already submitted. The app logs a failed call and does not record `recentlyScheduledAt`; Guard C covers the coin on the next pass. One failed call per pass, not churn, not loss (review F7, PLAUSIBLE). The signet run shows whether hourly dust spans more than 6 blocks from its host. |
| "daemon got there first" Failed rows (§3.4) | gone under `delegated`: the daemon no longer joins rounds interactively, it submits delegated refreshes from the schedule. |

Premises in `Scheduled_Refresh.md` that move: C8 (`Redelegating` is
removed; stored states load as canceled; the planner re-plans a lost
input on the next flush), C7 (not-found no longer fails a round that may
have sent forfeits, #2811; a scheduled refresh the server dropped before
any round still fails as before), C11 (threshold defaults; the inclusive
rule "threshold blocks or fewer left" is now bark's, #2941), C12 (bark
now has the "schedule at the latest safe height" helper we said it
lacked). Feedback ask 18 is two thirds delivered: selection excludes live
participations (`interactive_refresh_set` leaves out scheduled inputs) and
lost inputs self-heal; `try_cancel` still bails for `NonInteractivePending`
(`round/mod.rs:330`).

### B3 — the must-refresh threshold doubles

Default `vtxo_refresh_expiry_threshold` 144 → **216** on mainnet, 12 → **36**
elsewhere; `is_htlc_near_expiry` follows it. The app passes `nil`, reads
the live value back (`liveExpiryThresholdBlocks`), and keeps
`RefreshExclusion.hardExpiryThresholdBlocks` as the fallback when the read
throws: that constant becomes 216. Visible effects: "needs refresh"
appears a day and a half before expiry instead of a day; the card's
"Refresh scheduled in N" moves earlier on the next pass that schedules
anything (existing participations are kept). `check_ark_info_safe`
requires lifetime > 2 × threshold on mainnet: 4032 > 432, holds.

### B4 — `delegated` strategy (DECIDED 2026-12-11)

With `.delegated`, bark's `maintenance` and the daemon submit a delegated
next-round refresh for the must set (plus the should set once the must
set is non-empty) and return at once; nothing joins a round interactively
any more. This is what our §3.3 does by hand and what an app that is
rarely open at round time needs. `maintenanceRefresh` returns the round
state id. `maintenance` under `delegated` no longer cancels pending
participations first (the self-signed branch did, to make room for its
own round).

### B5 — boards

`boardAmount` / `boardAll` use the new board protocol internally; the
app's calls are unchanged. The legacy flow finishes boards started under
0.9.0. `requiredBoardConfirmations` stays in `ArkInfo`. The signet
simulator's faucet board is the check.

## Sweep (every site the diff touches)

| Site | Verdict |
|---|---|
| `BarkWalletFFI+Configuration.makeConfig` | changed: `serverAccessToken` out, `autoRefreshStrategy: .delegated` in |
| `BarkWalletFFI+ServerProbe` scratch `Config` | changed: same shape, `nil` strategy |
| `BarkWalletProtocol` | changed: `maintenanceDelegated` out, `refreshServer` → `reconnectServer`, `wakeDaemon` in |
| `BarkWalletFFI+Maintenance` | changed: `maintenanceDelegated` removed; doc on `maintenanceRefresh` return |
| `BarkWalletFFI+Server` | changed: `reconnectServer` |
| `BarkWalletFFI+WalletLifecycle` | changed: `wakeDaemon` beside `runDaemon` |
| `BarkWalletFFI+Balance.getOnchainBalance` | changed: logs `immatureSats` |
| `MockBarkWallet` | changed: mirrors the protocol |
| `WalletManager+Refresh.refreshServer` | changed: calls `reconnectServer`; keeps its name and Bool contract for launch Step 1 |
| `WalletManager+Wallet` backup-import server check | changed: `reconnectServer` |
| `WalletManager+Operations.maintenanceDelegated` | removed |
| `DataView_iOS` commented-out "Run maintenance" block | removed (dead since the X-Ray rebuild) |
| `ArkeMobile.swift` scene phase `.active` from `.background` | changed: `wakeDaemon` through `WalletManager` |
| `RefreshExclusion.hardExpiryThresholdBlocks` | changed: 144 → 216, doc comments in `VTXORefreshService`, `RefreshSchedule`, `RefreshRejection` updated; `RefreshExclusionTests` read the constant |
| `RefreshRejectionBackoff.shouldSkip` / `filter` valve (review F6) | changed: `thresholdBlocks:` parameter, the live value passed from `VTXORefreshService.selectCandidates` (both back-off sites) and from the card through `heldBackVtxoIds(among:currentBlockHeight:thresholdBlocks:)`; the constant stays the default for callers without the config (tests). Before, the valve was the constant unconditionally, which on signet (live 36, lifetime 144) kept every batch rejection inside the valve, so a server-rejected coin was resubmitted every pass; pre-existing at 144 |
| `VTXOHealth` / `ProcessStateService.refreshVTXOHealth` defaults (review F5) | changed: 144 → the constant (216); the live per-network value is not threaded in (`vtxosExpiringSoon` is display only); pre-existing on signet |
| `WalletManager.runDaemon` after open | unchanged |
| `shutdownWallet` / deletion `stopDaemonWait` | unchanged; no start during teardown |
| Desktop targets | compile via Shared; no desktop build (parked) |
| `Scheduled_Refresh.md` | status note pointing here; premises rewritten in step 2 |

## Verification

1. Package switched in Xcode (Christoph): `bark-ffi-bindings` revision
   `97f19ca1320c742aa7eeeeea2a5bfb16e76f1f59`. Confirm `Package.resolved`
   shows commit `f7df465…` and the DerivedData checkout has the new
   `Bark.swift` (grep `wakeDaemon`).
2. `XcodeRefreshCodeIssuesInFile` per edited file, one `BuildProject`.
3. Scoped suites: `RefreshExclusionTests`, `RefreshScheduleTests`,
   `RefreshRejectionTests`, `BalanceRefreshCardStateTests`, plus whatever
   mocks the protocol.
4. Fresh-context adversarial pass on the uncommitted diff, area "bindings
   bump / refresh".
5. Full mobile suite once, after the pass.
6. **Signet simulator (`iPhone 17e`)**: launch on the existing wallet,
   expect in the log: bark's own `Refresh schedule flushed` / scheduling
   lines at the end of the first sync, then our pass reporting everything
   as already scheduled; no resubmission loop over three passes (the
   B2 host question); the card reads "Refresh scheduled" with a height
   consistent with expiry − 24 (bark) or expiry − 36 (ours, if our pass
   got there first on an older coin). Faucet one coin: it must be
   scheduled by bark's flush before our movement-event pass runs. Note
   the dust warning if the wallet holds any sub-330 coins.
7. **Phone, one launch export** (Christoph's wallet): the five real coins
   keep their participations (kept, not superseded); the hourly Arkpool
   dust shows what bark's planner does with it in a real wallet; no
   churn across the launch and the following passes; `wakeDaemon` line
   on a background → foreground return.
8. Record: this file's status, `Bark_Bindings_Unadopted_API.md` baseline
   and "New in v0.29.0", feedback asks 27 and 28, Done log entry, rework
   ledger line if anything above had to be revisited.

## Build and review record (2026-12-11)

Package switched in Xcode (tag object `97f19ca`), `Package.resolved` at
`f7df465`, DerivedData checkout at the same commit (`wakeDaemon` present
in the generated `Bark.swift`). Build green; live diagnostics clean on
every edited file. Five refresh suites: **64 tests passed** before the
review.

Fresh-context adversarial pass (`fault-class-reviewer` agent, read-only,
on the uncommitted diff; it read bark and the FFI at `bark-0.9.1`, the
generated Swift diff `1c65cc1..f7df465`, and `bark-0.9.0` `lib.rs` for the
two changed entry points). Dispositions:

| # | Finding | Class | Disposition |
|---|---|---|---|
| F1 | CONFIRMED: `refreshVtxosDelegated` now pulls the whole non-frozen must and should set into every next-round call, superseding scheduled participations; the §3.11 fee bound does not bound what bark adds | 4, 5 | accepted, recorded in §B2; fee and accounting path, the daemon's own maintain does the same pull; step 2 removes the app's calls |
| F2 | CONFIRMED: under `delegated` the daemon's maintain pulls bark's own auto-height participation forward at the must boundary while the app is open; the app's earlier participation is frozen and kept | 4 | accepted, recorded in §B2; corrects the step-2 premise |
| F3 | CONFIRMED claim / PLAUSIBLE impact: `reconnectServer` dials a new connection and re-runs the server check on every refresh; the old call reused the channel | 5, 2 | accepted, API table corrected; phone export watches Step 1's disconnect rate |
| F4 | CONFIRMED low: `wakeDaemonAfterForeground` ran on read-only secondaries and warned on every foreground; the mid-open skip was silent | 3 | fixed: read-only gate, `isWalletOpen` gate, notice on skip |
| F5 | CONFIRMED low: `VTXOHealth` and `ProcessStateService` defaulted to 144 | 2 | fixed: defaults read the constant |
| F6 | PLAUSIBLE: the rejection back-off valve used the constant unconditionally; the new comment claimed otherwise | 5, 2 | fixed: live threshold threaded through `shouldSkip` / `filter` and the card helper; comment corrected |
| F7 | PLAUSIBLE: the scheduled-height dust ride-along can be split by the planner into a failing dust-only cluster; the next-round host case does not churn | 4 | accepted, recorded in §B2; simulator shows the span |
| F8 | PLAUSIBLE: `wakeDaemon` aborts the previous daemon after 2 s, crash-equivalent mid-flush; a wallet opened by a background launch gets its first sync aborted on foreground | 3 | accepted; background launches build nothing (`Launch_Init_Deferral.md`), phone export checks the wake line |

Also from the pass: feedback row 18(a) was overstated and is corrected
(only frozen participations' inputs are left out); `maintenance()` under
`delegated` no longer cancels pending participations or blocks on a
round, so the diagnostic call in `BarkWalletFFI+WalletCreation` returns
promptly; teardown paths reset `isInitialized` before `stopDaemonWait`,
so no wake lands during a stop; `isServerKeyMismatch`'s substring matches
both key-change messages at the tag.

Review fixes built green. **Full mobile suite after the fixes: 873 tests
in 117 suites passed** (`Arke Tests` simulator, 2026-12-11 18:24). The
first two full-suite attempts failed to launch the test host: the IDE
build and `xcodebuild` share the products folder and the IDE build had
left `ArkeMobile.app` unsigned ("code object is not signed at all");
deleting the product so `xcodebuild` relinked and signed it was the fix.

The reviewer did not verify, and neither has anything here: any
execution (the signet cycle, the phone export, the wake line); whether
the server ever charges a superseded participation; abort safety of
`wake_daemon` mid-flight; two-device slot restore against pending round
states the server holds for the other device; the C8 `Redelegating`
removal and B5 boards beyond the changelog.

### Simulator, signet wallet (2026-12-11 18:24 to 18:40, `iPhone 17e`)

Built with `xcodebuild` for the 17e destination, installed and launched
with `simctl`, logs read with `log show --info --debug`. The wallet holds
three spendable coins: two 10,000-sat coins with app-placed scheduled
participations (2 pending refresh movements, 2 pending rounds) and one
48,954-sat coin expired at 332265 (tip 334757) that the server rejects as
unusable and the app has held back for 24 h.

What the launch showed, in order:

- The old binary's last pass logged `threshold 12`; the new one logs
  **`threshold 36`**, bark 0.9.1's signet default read live (B3).
- bark's own flush at the end of the first sync: `Server rejected 1
  unusable input(s) of a scheduled refresh ([8f2f…:0]); scheduling the
  rest`, **twice within 200 ms** (sync end and the daemon's flush). The
  planner excludes a rejected input for one flush only and retries it on
  every sync; the app's 24 h back-off is what bark lacks. Added to
  feedback §2.11 as a note.
- `[OPEN] Server connection FAILED` at open, then the app's Step 1
  `reconnectServer` succeeded 1.5 s later and everything after it worked.
  Not a network problem (corrected 2026-12-12 after the phone showed the
  same line on a live network): bark-ffi's open calls `Wallet::ark_info()`,
  which only reads the lazy connection cell and returns `None` while
  nothing has connected yet (`bark/src/lib.rs` `ark_info` vs
  `require_ark_info`, verified at `712053a`); the daemon it started one
  line earlier has not dialled yet, so the warning fires on practically
  every open. The same lazy cell exists at `bark-0.9.0`, so this is
  derived pre-existing noise, not verified against a 0.9.0 log. Feedback
  §2.13. `Called Wallet::start_daemon while daemon was already running` is
  the FFI open starting the daemon and the app's `runDaemon` following;
  the same warning exists at 0.9.0, pre-existing.
- Our pass, four times in the first 80 s: `2 of 3 VTXO(s) already
  scheduled …`, `Holding back 1`, `Nothing to schedule`. **No
  resubmission, no churn** between the two planners (B2 host question,
  F7): nothing in this wallet is dust, so the fold-in paths did not run.
- No daemon maintain on the first launch (the must set is the rejected
  coin alone, and the should coin's participation was frozen).

The foreground cycle (Settings launched over the app, then the app
launched again) found a pre-existing bug: the scene-phase hook's
`.active` branch required `oldPhase == .background`, but SwiftUI reports
the return as background → inactive → active, so **the block never ran**:
no `wakeDaemon`, and no exit check-in, relay-auth renewal or
reschedule-after-foreground either, since the hook was written. Fixed
with a `resumedFromBackground` flag set on `.background` and consumed on
`.active`; rework ledger line 2026-12-11. The second cycle, on the fixed
build, logged in order: `📲 Scene returned to the foreground from the
background`, the relay check, `Foreground return — scheduling new VTXOs`,
bark's `Shutdown signal received!` for all six daemon processes, `🤖
Wallet daemon woken on a fresh server connection`, `Daemon gracefully
stopped`, `Starting daemon for wallet 8bda8beb`. The whole restart took
about 200 ms, inside the 2 s drain.

The restarted daemon's first flush then showed F1 and F2 live: `Refreshing
1 VTXOs (total amount = 0.00048954 BTC, fee = 0 BTC)` (the scheduled
refresh retry of the rejected coin, rejected again) and `Refreshing 2 VTXOs
(total amount = 0.00058954 BTC, fee = 0 BTC)`, the delegated maintain
taking the expired must coin plus the 10,000-sat should coin ("about to
expire") out of its participation into the next round; the server
rejected the expired input and kept the rest, the pending round count
stayed at 2 (superseded, not added), and the pass twenty seconds later
again logged `Nothing to schedule`. Fee 0 on signet's free window.

Not exercised: a faucet coin arriving while open (the "bark schedules it
before our movement-event pass" claim), unexpired dust (this wallet has
none), the scheduled height arriving.

### Phone, mainnet wallet (2026-12-12 13:14 to 13:15 UTC, verification step 7)

Christoph's phone (iPhone18,3, iOS 27.2.1, primary, Bitcoin mainnet), the
working-tree build (version header still 1.0 (28), not bumped per build),
one cold launch plus one background → foreground cycle, read from the
in-app debug log export (notice+ persisted; info and debug lines only
from about 13:14:48 on, so bark's own planner lines at the first sync at
13:14:39 are not in the export).

The wallet: five spendable coins, 182,006 sats, no coin under the app's
330-sat floor, no exits, 100,000 sats onchain.

| Coin | sats | Expiry | Blocks left at tip 979817 |
|---|---|---|---|
| ae4e0728… | 91,549 | 980734 | 917 |
| 77125adf… | 79,856 | 980944 | 1,127 |
| 6fea2c2f… | 1,950 | 981411 | 1,594 |
| c9b59702… | 1,185 | 982522 | 2,705 |
| fda213bb… | 7,466 | 983580 | 3,763 |

What it showed:

- **Threshold 216 read live on mainnet** (B3): `Scheduling pass: 0
  unscheduled VTXO(s), 0 for the next round, 0 future height(s), 0 under
  the floor with no host, tip 979817, free window 288 blocks, threshold
  216`. Refresh reminder recomputed for 2027-01-12 (4,445 blocks out).
- **Five app-placed participations survived the bump, no churn** (B2, F7
  host question): `5 of 5 VTXO(s) already scheduled, in flight or exiting
  (… 5 id(s) in Guard C from 5 pending refresh movement(s) and 5 pending
  round(s) …)` and `Nothing to schedule: 5 spendable VTXO(s), 5
  scheduled/in flight/exiting, 0 held back`, on both passes. Pending
  round count stayed 5 across the launch and the daemon restart, so bark's
  planner kept the app's earlier participations and added none (derived
  from the counts; the planner's own lines are missing from the export).
- **No must/should pull-forward** (F1/F2): the nearest expiry is 917
  blocks out, far outside 216, so neither `Refreshing N VTXOs` nor a
  daemon maintain appeared after the restart. Expected on this wallet.
- **Foreground wake on a live network:** `📲 Scene returned to the
  foreground from the background` 13:15:02.746, bark's six `Shutdown
  signal received!` lines, `Daemon gracefully stopped` and `Starting
  daemon for wallet a4bffdf5` at 02.835, fresh TLS dial to the server,
  `🤖 Wallet daemon woken on a fresh server connection` at 03.089. About
  340 ms end to end; the mailbox and round streams came back (`Ark server
  has 0 mailbox messages for us`, `Syncing 5 pending round states`,
  `Processing 5 rounds`). The same cycle also ran the relay check and
  `Foreground return — scheduling new VTXOs`, the first time those tasks
  have run through this hook on a phone.
- **`[OPEN] Server connection FAILED` on a live network** at 13:14:38,
  Step 1 reconnect fine 1.3 s later. Confirms the lazy-cell reading above:
  the line is not a connectivity signal.
- **Launch timing:** wallet ready 14.9 s after the anchor (launch verdict
  5.0 s). The journal's two previous cold launches on the old build took
  13.2 s and 59.5 s, so not a regression from the bump; not pursued here.
- **Slot restore line** (`⏭️ … Local database written during this
  device's primary tenure (local 13:13:36, primary since 13:13:32; slot
  date 13:14:07) — keeping the local file`): rule 29 kept the local file
  against a slot stamp that was newer, which is the rule working. The
  tenure start of 13:13:32 the same day is **derived** to be a wallet
  import on this phone that morning (first launch of this build 13:12:24,
  the three `allowPrimaryClaim: true` callers are the create/import paths,
  database written four seconds later, the slot stamped by the first
  launch's background hook, 617 movements and 1,626 VTXOs from the
  restored database), not a tenure that moves by itself; no launch-path
  writer of `becamePrimaryAt` exists (`git blame`, all three writers are
  claims). Confirmed by Christoph 2026-12-12: the phone had run the
  signet wallet for the two-phone tests and the mainnet wallet was
  imported fresh that morning. Not a finding.

Not exercised on the phone either: dust under 330 sats (none in the
wallet), a coin arriving while open, a scheduled height arriving, the
must boundary. Those stay as step 2's soak items.

## Step 2 (filed, not built here)

Retire the app's scheduling policy to what bark does not do: the balance
card and X-Ray read bark's round states as today; the reminders stay
(bark has no notification path); the dust fold-in stays only if the
simulator and phone runs show bark's planner leaving unexpired dust
failing every flush (ask 27 would remove it upstream). Delete
`RefreshSchedule.plan`'s height rule and the `refreshVtxosScheduled`
calls, re-base `Scheduled_Refresh.md` §2 on bark 0.9.1, and reconsider
`Background_Execution.md` Phase 2 now that bark's flush is what a push
wake should trigger. Tier 1 → Exits entry in `Open_Follow_Ups.md`.
