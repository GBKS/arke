# Retire the app's scheduling pass (bark 0.9.1 bump, step 2)

**Status:** DONE 2026-12-12, uncommitted at the time of writing. DECIDED
2026-12-11 as the second half of the bump (Christoph: "Two-step shape
sounds good", "start step 2" 2026-12-12). Planned, built, reviewed (two
adversarial passes, F1 and F2 fixed), full suite green, signet simulator
run with a faucet coin and one phone export, all on 2026-12-12 in one
session on top of step 1 (commits 4e78173, 784f7bc, 24c5875); record in
§8. The app-side dust fold-in drop (§3) was built 2026-12-12 under a
PROPOSED label and DECIDED 2026-12-16, as was the `scheduling` copy
(§7.2). No open calls. Tier 1, funds-adjacent (it removes writers on the
refresh path).

Backlog entry: `Open_Follow_Ups.md`, Tier 1 → Exits, "Retire the app's
scheduling pass". Parent plan: `Scheduled_Refresh.md` (the pass this
retires; its §2 claims are re-based in §1 below). Bump record:
`Migrations/Bark-0.28.0-to-0.29.0/README.md` §B1, §B2.

## 0. The simple outline

1. bark 0.9.1 plans and submits a delegated refresh for every spendable
   VTXO at the end of every `sync`, and the daemon re-plans on every block
   and input change (step 1 README §B1). The app's own height rule
   (`RefreshSchedule.target`), its due-set submission, its dust folding
   and the four passes that drove them (`checkAndRefreshVTXOs` at launch,
   on foreground return, after a wallet event, after a push wake) now
   duplicate bark. They go.
2. What stays, renamed to say what it does: a **reconcile** pass that
   reads bark's round states, its due set, Guard C and the held-back set,
   logs one line, and recomputes the reminder. Same four triggers. It
   writes nothing to the server. **The app cannot tell per coin whether
   bark holds a scheduled refresh** (R8), so the actionable set is bark's
   own due set minus exits, in-flight and held-back coins (R9), never
   "spendable minus Guard C" (review F1, §8).
3. "Refresh now" stays as the escape hatch: one `refreshVtxosDelegated`
   over the actionable set, which under 0.9.1 also pulls bark's
   must/should set into the next round (step 1 review F1). The 24 h
   rejection back-off and its classifier stay with it.
4. The card keeps its states. `scheduling` now means "bark's launch sync
   has not finished scheduling yet"; `refreshNow` means bark calls a coin
   due and nothing has it in flight (the daemon's next maintain takes it
   anyway while the app is open). The fold-in note goes.
5. The reminder keeps both sources: actionable coins a day of grace after
   bark's must-refresh height, never under a day from now (review F2),
   and the renewal reminder before a server-run refresh's output becomes
   due.

## 1. Claims (read 2026-12-12 at bark `712053a`, the rev bindings v0.29.0 pin)

| # | Claim | Label | Where |
|---|---|---|---|
| R1 | Every `sync` ends with a flush of the refresh schedule; the daemon flushes on every block and refresh-input change, under every strategy. | verified (step 1, B1) | `bark/src/lib.rs` end of `sync`; `daemon/mod.rs` `run_refresh_schedule_process` |
| R2 | A coin under `P2TR_DUST` (330 sats) is **should-refresh**; so is one uneconomical to exit at the fee rate, one within `threshold + 28` blocks of expiry, one at half the max exit depth. Must-refresh is `needs_refresh` (expired or at max depth) or `tip ≥ expiry − threshold`. | verified | `bark/src/vtxo/selection/mod.rs:399-460` |
| R3 | Must- and should-refresh coins are **riders**: placed in the soonest participation whose height is at or below the rider's own due height and that has room (1000 inputs, the server's amount cap); failing that, a fresh participation is opened at the rider's due height, which later riders can join. A rider already placed only moves to an earlier participation. | verified | `bark/src/refresh/planner.rs` `place_riders` (`fits`: `(Some(h), None) => h <= rider.due`), `is_rider`; cap `server-rpc/src/lib.rs:179` via `ark_info.max_round_participation_inputs` |
| R4 | A participation whose input total minus fee is under `VTXO_DUST` fails at bark's own build (`validate_and_subtract_fee_min_dust`), before any server call; "a refused or failed participation waits for the next flush". So a dust-only participation fails once per flush and is retried forever. | verified | `bark/src/lib.rs:2536`; `bark/src/refresh/mod.rs:305-306` |
| R5 | `refresh_vtxos_delegated(ids)` runs the planner with a `Delegated` request: the named ids plus every must-refresh coin and, once that set is non-empty, every should-refresh coin not in a frozen participation, all into next-round participations. | verified (step 1, F1) | `planner.rs` `take_immediate`, `delegate_next_round` |
| R6 | The mailbox push wake calls `WalletManager.refresh()`, whose Step 2a is `sync`; by R1 bark schedules a new coin inside that same wake. | verified | `WalletManager+Notifications.swift` `setupMailboxNotificationObserver`; `WalletManager+Refresh.swift` Step 2a |
| R7 | bark's planner has no 330-sat floor and does not pad a dust-only participation with a real coin. | verified (step 1, B1; feedback ask 27) | grep of `planner.rs` |
| R8 | **A planner-placed scheduled refresh is invisible to Guard C.** `submit_planned_participation` passes a movement only for a next-round participation ("A scheduled refresh gets its movement once the server has run it"); `join_delegated_round`'s doc: "The inputs stay spendable until a round attempt starts, so `pending_round_input_vtxos` does not list them … read the inputs of `pending_round_states`"; and the binding's `RoundState` carries `id`, `ongoing`, `state`, `scheduledHeight` and no inputs. The app has no per-coin coverage read. The 0.9.0 claim C6 ("Guard C sees a scheduled refresh from the moment it is made") held for the app's own calls at 0.9.0 and is false for scheduled heights at 0.9.1, where `refresh_vtxos_scheduled` goes through the same function. | verified (review 2026-12-12, F1, re-read) | `bark/src/refresh/mod.rs:680-699`; `bark/src/round/mod.rs:2112-2121`, `:2519-2535`; `Bark.swift:9787-9802` |
| R9 | `get_vtxos_to_refresh` is `interactive_refresh_set([])`: the planner's immediate set for an empty interactive request, i.e. the must-refresh coins plus, once that set is non-empty, the should-refresh coins, leaving out the inputs of **frozen** participations (within `freeze` blocks of their height, or next-round) and stopping at one participation's caps. What bark would pull into the next round now. A must coin in an open future participation (bark's auto height, 72 blocks after the must boundary on mainnet) is in it until the daemon's next maintain pulls it forward (step 1, F2). | verified | `bark/src/lib.rs:2674-2679`; `bark/src/refresh/mod.rs:386-410`; `planner.rs` `take_immediate` |
| D1 | Hourly dust always has a host while any real coin is scheduled: a real coin that existed before the dust arrived expires earlier, so its participation height is at or below the dust's due height (R3's `h <= due`), and 1000 inputs is forty days of hourly dust. The dust rides at the host's height, fee rounding to zero, which is what the app's §3.11 rule 4 did. | derived from R2, R3 | — |
| D2 | The loss class that remains without the app's pad (§3.11 rule 2): dust **already inside its must window** whose due height no real participation is at or below, or dust overflowing a host's 1000 inputs. It fails at every flush (R4) until the server sweeps it at expiry. Under the app's rule such dust pulled the smallest real coin forward only when that coin's fee was at most the rescued sats, so the rule rescued at most a few hundred sats per occurrence. | derived | — |
| D3 | Neither step 1 run held any coin under 330 sats, so R4 and D1 were not seen live. The phone wallet's smallest coin is 1,185 sats. | verified (step 1 README, phone and simulator records) | — |

Claims from `Scheduled_Refresh.md` §2 that this supersedes: C11 (threshold
defaults 216 / 36 and bark's inclusive rule), C12 (bark now has the
"latest safe height" helper), C8 (`Redelegating` is gone: the planner
re-plans a lost input), C7 (not-found no longer fails a round that may
have sent forfeits). The server claims S1–S6 are unchanged. The app
claims A1–A7 describe the pre-change code and are superseded by §2 here.

## 2. Design

### 2.1 What goes

- `RefreshSchedule.target`, `.plan`, `Plan`, `Candidate`, `Target`,
  `defaultBucketBlocks`, and the `Candidate(Vtxo)` initializer. The two
  card readers (`blocksUntilEarliestScheduledRefresh`,
  `hasRefreshInFlight`) stay; the enum's header says so.
- In `VTXORefreshService`: `makePlan`, `schedule`, `SubmissionResult`,
  `mustRefreshNowIds`, the host selection in `selectCandidates`, the
  `hosts` field, `recentlyScheduledAt` and its grace (it existed for the
  app's own scheduled refreshes racing Guard C; the manual path keeps
  the post-call refetch, which is what Guard C needs), `autoRefreshCount`,
  `lastRefreshTime`, `statusDescription`, `triggerImmediateCheck`, and
  the `WalletManager` wrappers `triggerVTXORefreshCheck`,
  `vtxoAutoRefreshCount`, `isVTXORefreshServiceRunning` (no reader; the
  parent plan's §3.8 already called them dead).
- In `BalanceRefreshStatusViewModel`: the plan, the host selection and
  `foldInNote`; in the modal form the fold-in line and its two strings.
  The due-set read stays and becomes the base set (§2.3, F1).
- `ManualRefreshOutcome.belowMinimum` stays (a wallet whose unscheduled
  candidates total under the floor), computed from the plain sum.

### 2.2 What stays, renamed

| Before | After | Does |
|---|---|---|
| `checkAndRefreshVTXOs()` | `reconcile()` | one read: `selectCandidates` (spendable count, pending round states, bark's due set, Guard C, back-off), then a log line `Reconcile: N spendable VTXO(s), R pending round state(s), D due per bark, F of those in flight or exiting, A actionable (S sats), H held back, tip T, threshold X`; sets `lastCheckTime`; submits nothing |
| `checkAndRescheduleAfterForeground()` | `reconcileAfterForeground()` | reconcile + reminder |
| `scheduleAfterWalletEvent()` | `reconcileAfterWalletEvent()` | same 20 s coalescing, reconcile + reminder |
| `scheduleNowAfterPushWake()` | `reconcileNowAfterPushWake()` | same waits, reconcile + reminder; the scheduling itself happened in the wake's own sync (R6) |
| `refreshManually()` | unchanged name | `selectCandidates`, floor check on the plain sum, one `refreshVtxosDelegated(candidates)`, the existing rejection handling and refetch |
| `scheduleNextRefreshNotification()` | unchanged | source 1: `max(RefreshSchedule.reminderHeight(expiryHeight:thresholdBlocks:) − tip, 0) + grace`, the anchor `max(expiry − threshold, 0)`, the lead never under the 144-block grace; source 2 unchanged. (First cut capped the anchor at `expiry − 1` with `min`, which for a threshold beyond the coin's life moved the reminder *later*; the new test caught it on the first run.) |

`selectCandidates` reads the spendable list (count only), **bark's due
set as the base** (`getVtxosToRefresh`, R9; a throw is an honest
failure, not "nothing to do"), then Guard B, Guard C with its valve, the
back-off prune and filter, the live threshold and the round-state read.
The `Selection` struct loses `hosts` and `refreshFees` and gains
`dueCount` / `inFlightOrExitingCount` for the log line.

### 2.3 The card

`BalanceRefreshCardState.resolve` is unchanged. Inputs change meaning:
`candidateCount` is bark's due set after Guard B, Guard C and the
back-off, no plan (a failed due-set read offers nothing, the safe
direction); `checkHasRun` is the first reconcile. Copy: the
`scheduling` state's "Arké is scheduling your coins for a refresh right
now" becomes "Your coins are being scheduled for a refresh right now."
(bark does it during the launch sync, not Arké's pass); the other strings
stand.

### 2.4 Background execution

`Background_Execution.md` Phase 3 ("Delegated refresh from
`BGAppRefreshTask`, reuse `VTXORefreshService`'s pass") is moot twice
over: a background `sync` is the pass now (R1). Phase 2's refresh half is
done by the same fact. `Refresh_Deduplication.md` §7's constraint ("route
a background pass through `refreshManually()`") no longer applies to
scheduling; it still applies to anything that would call
`refreshVtxosDelegated` directly. Notes added to both docs.

## 3. The dust call (DECIDED 2026-12-16: drop the app-side fold-in)

**DECIDED 2026-12-16** (Christoph: "I agree with your recommendation",
after the walk-through of rules 2 and 4, bark's rider placement and the
no-host loss class). Built as drop since 2026-12-12. The two watch lines
below are a Tier 2 look ("Dust watch lines in phone exports"). The
PROPOSED argument stands as written:

The Tier 1 entry's rule was: keep the fold-in only if step 1's runs show
bark failing unexpired dust every flush. Neither run held dust (D3), so the
rule does not fire; what decides it is the source. R2 + R3 give bark the
ride-along the app's rule 4 did, at the same host height and for the same
zero fee (D1). What bark lacks is rule 2, the pad for dust already in its
must window with no host (R7, D2). Keeping only rule 2 would mean keeping
`hosts`, the fee bound, `getVtxosToRefresh`, the fold-in note and one
next-round writer that, under R5, pulls the whole must/should set with it,
for a case that D1 says the ride-along prevents in the normal course of a
wallet's life. Recommendation: drop it all, keep feedback ask 27 open,
and watch two lines in the next phone exports: bark's `VTXO … is dust,
should be refreshed on next opportunity` and any `Refreshing N VTXOs`
whose total is under 330 sats followed by the floor error. If they
appear for a coin bark never places, the pad comes back as a single
next-round call over `[dust…, smallest real coin]` behind the fee bound;
the deleted code is in git at 24c5875.

What a user would see without the pad, in the D2 case: the balance holds
a few hundred sats the card calls "Too small to refresh" once every real
coin is scheduled, and they are swept at expiry. That state existed
before this plan for a wallet whose coins are all dust.

## 4. Sweep (every site the scheduling pass touched)

| Site | Disposition |
|---|---|
| `VTXORefreshService.checkAndRefreshVTXOs` + the four triggers | covered: renamed, read-only (§2.2) |
| `VTXORefreshService.refreshManually` | covered: plain delegated call |
| `VTXORefreshService.scheduleNextRefreshNotification` | covered: reminder height helper |
| `RefreshSchedule` | covered: policy removed, card readers kept |
| `BalanceRefreshStatusViewModel.loadData` | covered: no plan, no hosts, no due set |
| `RefreshModalView` / `RefreshModalFormView` | covered: `foldInNote` removed |
| `WalletManager+Operations` wrappers | covered: three dead wrappers removed; `refreshVTXOsManually`, `heldBackVtxoIds`, `minimumRefreshAmountSats`, `getVTXOsNeedingRefresh` kept |
| `WalletNotificationService` movement handlers | covered: call the renamed reconcile |
| `WalletManager+Notifications` mailbox observer | covered: call the renamed reconcile |
| `ArkeMobile.swift` foreground hook | covered: calls `reconcileAfterForeground` |
| `BarkWalletProtocol.refreshVtxosScheduled` + FFI + mock + `WalletManager` passthrough | exempt: FFI mirror stays; noted as unused in `Bark_Bindings_Unadopted_API.md` |
| `RefreshExclusion`, `RefreshRejection` | exempt: unchanged, still used by the manual path and the card; `isExcluded` now runs over the due set, not the spendable list (F1) |
| `WalletManager.getVTXOsNeedingRefresh` | covered: back in use, the card's base set (F1) |
| `ExitView` scheduled-refresh advisory, X-Ray pending rounds | exempt: read round states, not the pass |
| Desktop target | exempt by project rule (parked); Shared files compile there unchanged |
| Tests `RefreshScheduleTests` | covered: policy tests deleted with the policy; card tests kept; one new test for the reminder height cap |
| `BalanceRefreshCardStateTests` | exempt: inputs unchanged |
| Strings `balance_refresh_fold_in %@ %lld`, `balance_refresh_fold_in_rescheduled %@ %lld` | covered: dropped by the next build's catalog rewrite, three translations with them |

## 5. Fault classes

1. **Scope:** removes writers only; the one writer left (`refreshManually`)
   is user-initiated. No new writer.
2. **Derived signals:** the actionable set is bark's due set, not
   "spendable minus Guard C" (R8, review F1). A sub-floor dust coin bark
   calls due with nothing else due reads `tooSmall`, as before the fold-in
   existed; `scheduled` outranks it (`resolve`). The reminder's source 1
   counts actionable coins at or above the floor only, else dust would
   nag forever, and never arms under a day out (review F2). Known
   residue: a server-rejected coin (the 2026-10-09 divergence class) is in
   bark's must set for good; the old pass renewed its 24 h back-off by
   re-submitting and failing, the reconcile does not, so after 24 h the
   card offers it again and a tap earns the next 24 h. Truthful, and the
   refused copy already covers it.
3. **Guards and caches:** Guard C's valve rule is untouched. The in-session
   ledger `recentlyScheduledAt` goes; the manual path's refetch after the
   call is what lets the next read see the pending movement, which a
   next-round call does write (R8).
4. **Concurrency / startup:** `isChecking` keeps serialising reconcile and
   the manual path. Reconcile is a pure read, so a reconcile racing bark's
   own flush can at worst log a stale count.
5. **Error paths:** a reconcile read failure logs and keeps the previous
   reminder (unchanged F4/F12 behaviour); the manual path's error handling
   is the same code as before.

## 6. Verification

1. `XcodeRefreshCodeIssuesInFile` per edited file, one `BuildProject`.
2. Scoped: `RefreshScheduleTests`, `RefreshExclusionTests`,
   `RefreshRejectionTests`, `BalanceRefreshCardStateTests`.
3. Adversarial pass over the step 2 diff (Tier 1).
4. Full mobile suite once after the pass.
5. Signet simulator (`iPhone 17e`): launch; expect `Reconcile: 3 spendable
   VTXO(s), 2 pending round state(s), 1 due per bark, 0 of those in flight
   or exiting, 0 actionable (0 sats), 1 held back` (the expired rejected
   coin is due and held back), no `📅` line from the app, bark's own flush
   lines as in step 1; background → foreground cycle logs the reconcile
   and the reminder. **Then faucet one coin** (the scenario step 1 left
   unexercised): expect bark's `Scheduling a delegated refresh of 1 VTXO(s)
   at height …`, the reconcile 20 s later with `3 pending round state(s)`
   and `0 actionable`, and the card staying on "Refresh scheduled in …",
   which is the F1 fix live.
6. Phone export after the next launch: the reconcile line with five
   pending round states and nothing actionable, no app submission, and
   the dust watch lines of §3 absent.

## 7. Calls Christoph owns

1. §3, the dust fold-in: drop (recommended, built) or keep rule 2 only.
   **DECIDED 2026-12-16: drop.**
2. §2.3 copy for the `scheduling` state (and the "already underway"
   result in the same sheet), both now "… being scheduled …".
   **DECIDED 2026-12-16: keep** (Christoph: "The scheduling copy is fine").

## 8. Build and review record (2026-12-12)

Built green on the first pass (scoped suites not yet run at that point).
Adversarial pass (`fault-class-reviewer`, diff only):

| # | Finding | Disposition |
|---|---|---|
| F1 | CONFIRMED, classes 4 and 5: Guard C cannot see a planner-placed scheduled refresh (no movement until the server runs it, no lock, no inputs on `RoundState`), so "spendable minus Guard C" misread every bark-scheduled coin as unscheduled: the card would offer the whole balance as "Refresh now" and a tap would pay a next-round fee on it; the reminder would arm for coins bark refreshes itself. Step 1's §B2 premise "Guard C reports it covered" and the parent plan's C6 were carried from 0.9.0 unverified. Neither step 1 run held a bark-placed participation. | **Fixed:** actionable set = bark's due set (R9) after the guards, in the service and the card; R8 added; ledger row; step 1 README §B2 and the parent plan's C6 annotated. Simulator step 5 now faucets one coin to see it live. |
| F2 | CONFIRMED, class 2: the reminder's minimum lead fell from 144 blocks to 0 for a coin past its height, and with no automatic re-submission the back-off is no longer renewed, so a permanently rejected coin would arm a banner a minute out on every reconcile. | **Fixed:** lead is `max(anchor − tip, 0) + 144`. The back-off residue is accepted and recorded in §5.2. |
| F3 | PLAUSIBLE, low, class 2: the manual floor guard on the plain sum is stricter than bark, which widens a next-round request with the must/should set. | Moot with the due-set base: the candidates *are* the must/should set, so a sub-floor total means bark's own request would fail the floor too. No change. |

Second pass over the fix (same reviewer, changed parts only): no
CONFIRMED finding. Two PLAUSIBLE, low, both accepted:

| # | Finding | Disposition |
|---|---|---|
| P1 | class 2: the due-set read needs the server (`require_server` and the chain tip inside `refresh_snapshot`), so offline every reconcile logs an error and the card's `loadData` awaits a server-touching call on its critical path. Both land safe (no CTA, previous reminder kept); the latency half is the open question. | Accepted; `nextRoundStartTime()` was already such a call on the same path. Settle with an airplane-mode launch when convenient (Tier 2 look, not filed separately: it rides with the phone export). |
| P2 | class 2: a tap over a set holding the permanently rejected coin fails as a whole ("a request that names ids stands or fails as a whole"), and a server error that does not name ids yields a batch verdict that holds the healthy should-siblings back for 24 h; transient, since the daemon's next maintain refreshes them anyway. | Accepted; it is the §5.2 residue's visible form, pre-existing classifier behaviour. |

The pass also confirmed: no writer in the reconcile or the reminder; the
tap submits what the daemon's own maintain submits within a block, so no
new fee class and no loop; the valve is near a no-op over the due set (a
Guard C coin with a live round state is already out of `due`) and only
decides the orphaned-movement case it was written for; `.scheduled` is
outranked only by a truthful `.refreshNow`; R8, R9 and the §5.2 claim
re-read true.

Reviewer's not-verified list carried: nothing built or run by the
reviewer; `isUnusableInputsRejection` against 0.9.1's wrapped error text
not exercised at 0.9.1 in any run; whether the server names rejected ids
precisely at 0.9.1; `require_server` behaviour offline; the launch race
between the daemon's first maintain and the card's first load on a wallet
with a must coin; Second's mainnet amount caps; the mainnet fee a tap
outside the free window would cost; the secondary device's card (does it
reach the due-set read at all); translations beyond `ja` for the two
changed strings.

Tooling note: the IDE build and `xcodebuild` share DerivedData, and this
time the IDE build left `Products/Debug-iphonesimulator/ArkeMobile.swiftmodule`
at yesterday's copy, so the test target compiled against a module without
`reminderHeight` while the app itself had it. Deleting the product
swiftmodule and app before the `xcodebuild` run fixed it (same family as
the unsigned-product trap of 2026-12-11).

### Full suite (2026-12-12, `Arke Tests` simulator, after the second pass)

`xcodebuild test`, scheme "Arke mobile", exit 0, `** TEST SUCCEEDED **`;
`xcresulttool get test-results summary` on
`Test-Arke mobile-2026.12.12_15-18-36-+0100.xcresult`: 854 tests, 849
passed, 5 skipped, 0 failed. Yesterday's run had 873: the 22 policy tests
in `RefreshScheduleTests` went with the policy and 3 came in (§2.1), the
rest of the difference is the two deleted dust-folding cases in sibling
suites. No test touched outside those.

### Signet simulator (2026-12-12 15:20 to 15:50 local, `iPhone 17e`)

The wallet had changed since step 1's run (a round went through
overnight): two spendable coins, one pending round state, the expired
48 954-sat coin (`8f2f…:0`, expiry 332 265 at tip 334 875) still due per
bark and still rejected by the server as unusable.

- **Launch.** bark's daemon, on open and again on its first maintain,
  tried the expired coin and logged `Server rejected 1 unusable input(s)
  of a scheduled refresh ([8f2f…:0]); scheduling the rest` (asks 27/28
  live). The service started with "reconciles bark's refresh schedule at
  launch and on foreground return" and logged `Holding back 1 VTXO(s) the
  server rejected as unusable within the last 24h` then `Reconcile: 2
  spendable VTXO(s), 1 pending round state(s), 1 due per bark, 0 of those
  in flight or exiting, 0 actionable (0 sats), 1 held back, tip 334875,
  threshold 36`. No `📅` line, no app submission anywhere in the session.
  Reminder: "renewal after a scheduled refresh, 106 blocks from now".
- **Card.** Balance screen status row read "Can't refresh from this
  device" / "Held back ₿ 48,954" (the `.refused` state: every candidate
  held back), Payments 20 000 available / 48 954 pending. `.refused`
  outranks `.scheduled` by design (Refresh_Deduplication.md §10 design 5),
  so on this wallet the "Refresh scheduled in …" reading of §6.5 cannot
  show while the rejected coin is in the back-off; what §6.5 is really
  after is below.
- **Faucet one coin (15:32:51).** `Received arkoor (movement 1237) for
  0.00010000 BTC`; within one second bark's daemon ran `Refreshing 1 VTXOs
  (total amount = 0.00010000 BTC …)` and `Delegated round participation
  submitted`, then re-tried and was refused on the expired coin once more.
  Round states 1 → 2. The reminder moved to "renewal after a scheduled
  refresh, 62 blocks from now": the arkoor coin inherits the faucet's
  expiry, so its participation sits about 62 blocks out, not 108. The
  app's wallet-event reconcile 20 s later: `Reconcile: 3 spendable
  VTXO(s), 2 pending round state(s), 1 due per bark, 0 of those in flight
  or exiting, 0 actionable (0 sats), 1 held back`. Eight minutes later the
  card still read "Can't refresh from this device" / "Held back
  ₿ 48,954", Payments 30 000 available: **the new coin never appeared as
  actionable**, which is the F1 fix live (before the fix the card would
  have offered it as "Refresh now"). The planner's own `Scheduling a
  delegated refresh … at height` line did not surface through the FFI
  logger; `Delegated round participation submitted` plus the second round
  state are the evidence.
- **Background → foreground (15:49:19).** `📲 Scene returned to the
  foreground from the background`, `Foreground return — reconciling the
  refresh schedule and recomputing the reminder`, daemon shutdown and
  `🤖 Wallet daemon woken on a fresh server connection`, the reconcile line
  as above at tip 334 880, reminder renewed (59 blocks). The daemon's
  restart and the reconcile interleaved without a trip.
- **Not seen:** any app-side submission, any `⚠️ … due for a refresh and
  not in flight` notice (the one due coin is held back), any error from
  the reconcile. Screenshots: `~/workspace/arke/data/sessions/screenshots/
  2026-12-12/` (152708 before, 153255 receipt, 154050 after).
- **Side findings.** (1) bark's `bark::vtxo::selection` logs `VTXO … must
  be refreshed` at error level four times per card cycle, once per
  `getVtxosToRefresh` call; harmless, noisy, a feedback-doc candidate.
  (2) The balance card's "Refresh now" pill hides with `opacity(0)` only,
  so the accessibility tree still carries the label when the state is
  `.refused` (filed Tier 3, Balance; fixed 2026-12-19 with
  `accessibilityHidden`). (3) The three device-interaction
  sessions died two to three minutes after opening; unrelated to the app.

### Phone, mainnet wallet (2026-12-12 14:57 to 14:59 UTC, verification step 6)

Christoph ran the step 2 build from Xcode (cold launch 14:57:56 UTC) and
exported after a background → foreground cycle at 14:59:11. Info-level
lines from the launch itself had already rotated out (the export says so
in its header), so the launch reconcile is not in it; the foreground one
is:

- `📲 Scene returned to the foreground from the background` →
  `Foreground return — reconciling the refresh schedule and recomputing
  the reminder` → daemon shutdown and `🤖 Wallet daemon woken on a fresh
  server connection` (about 310 ms) → `Reconcile: 5 spendable VTXO(s), 5
  pending round state(s), 0 due per bark, 0 of those in flight or
  exiting, 0 actionable (0 sats), 0 held back, tip 979832, threshold 216`
  → reminder renewed, "renewal after a scheduled refresh, 4430 blocks from
  now", notification scheduled.
- bark: `Processing 5 rounds...`, three spendable coins listed by the sync
  (91 549, 79 856, 1 950 sats; the other two are not in the excerpt),
  `Needs refresh: 0 sats`. No `Refreshing N VTXOs`, no `unusable`, no dust
  line, no app submission: the §3 watch lines are absent and step 1's five
  app-placed participations still stand untouched.
- Errors in the export: the known `[OPEN] Server connection FAILED` (ask
  29), `Called Wallet::start_daemon while daemon was already running`
  (bark-ffi starts it at open; the app's call is redundant, noted in the
  step 1 README), and "Notifications disabled in settings" twice (his
  setting; the reminder still scheduled, pre-existing behaviour).
- Launch timing: verdict 27.9 s, wallet ready 42.9 s after the anchor.
  The export's own cold-launch table shows 6 s to 103 s over the last
  week for debugger-attached launches, so this is within the device's
  range, not a step 2 effect.

All six verification steps are done. Open: the dust call (§7.1), the
`scheduling` copy (§7.2), and the Tier 2 offline look from P1.
