# Scheduled Refresh: schedule every VTXO's refresh with the server

**Status:** DECIDED 2026-11-29 (Christoph: "Yes", build right away). The
direction — pre-commit refreshes with the server plus reminders as the
backstop — was DECIDED 2026-10-10 (`Open_Follow_Ups_Done.md`, "VTXO expiry
safety net"). Rulings the same day: §3.2 `nil` row as recommended (schedule at
the 144-block threshold and pay); §3.6 **hide** superseded and failed
refresh rows **and** completed refreshes with a zero fee from Activity,
with a full refresh history in X-Ray for development. Tier 1, funds path,
full process (adversarial pass, device day). Build started 2026-11-29;
**built, reviewed, suite-green (838) and checked on the phone and the
signet simulator by 2026-11-30**, every ruling in §8 made; uncommitted,
commit plan proposed. Prompted by Neil (Second) asking why Arké needs a
manual refresh tap and whether it needs a push server.

**bark 0.9.1 (2026-12-11):** bark now plans and submits a delegated
refresh for every spendable VTXO itself, at the end of every `sync`, which
overtakes §3.1 to §3.3 and parts of §3.11; C7, C8, C11 and C12 below are
read at `bark-0.9.0` and move. The bump and its two-planner analysis are
in `Migrations/Bark-0.28.0-to-0.29.0/README.md` (§B1, §B2). **The
scheduling half of this plan was retired on 2026-12-12**
(`Features/Refresh_Pass_Retirement.md`: §3.1–§3.3 and §3.11 are bark's
planner now; the reconcile pass, "Refresh now", the card and the reminder
of §3.5–§3.7 stay, re-based there in §2). Everything below this line
describes the code as built against bark 0.9.0 and is left as written.

Backlog entry: `Open_Follow_Ups.md`, Tier 1 → Exits, "Scheduled refresh".
Companion docs: `Refresh_Deduplication.md` (the current scheduling model and
Guard C), `Exit_Refresh_Coordination.md` (Guard B),
`Background_Execution.md` (why background wakes are not the answer).

## 0. The simple outline

1. Whenever the app is open — at launch, on foreground return, twenty
   seconds after the last wallet event, and at once after a mailbox push
   wake — every spendable VTXO that has no scheduled refresh gets one: a
   delegated refresh registered with the server for the **latest safe
   height** (bark's must-refresh threshold before expiry, or the first free
   block if the server's free window opens later), rounded down to a
   six-block bucket. The server runs it at that height whether or not the
   phone is awake.
2. VTXOs bark flags as due (expired, exit depth, uneconomical to exit, dust
   next to a due coin) are scheduled for the next round instead.
3. Coins under bark's 330-sat floor ride along with a real coin's refresh;
   expired ones pull the smallest real coin forward when its fee is worth
   it (§3.11).
4. A scheduled refresh is detected from bark's pending refresh movements
   (Guard C) plus a ten-minute in-session ledger, so a second launch does
   not re-schedule.
5. The "Refresh now" button stops being the normal path. The card shows
   "Refresh scheduled in N" instead of a countdown; Activity shows a
   refresh only when it completed and cost a fee; X-Ray keeps the history.
6. The wait-for-free-window selection, the signet 10 % lifespan cap and the
   hourly timer are deleted. The reminder notification stays as the
   backstop: for coins a pass could not schedule, and before the output of
   a server-run refresh becomes due in a wallet nobody reopens.

Everything else in this document is the evidence, the edge cases and the
checks.

## 1. Problem

*As it stood on 2026-11-29, before this change.* A VTXO was refreshed by
one of three paths, and all three needed the app open:

| Path | When it acts | What it takes |
|---|---|---|
| `VTXORefreshService.checkAndRefreshVTXOs` | launch, foreground return, hourly | only VTXOs already inside the fee-free window (`findVTXOsForAutoRefresh`) |
| bark's daemon, `join_round_for_maintenance_refresh` | first attempt of each round while the app is in the foreground; Second's rounds are hourly | the must set: expired, or exit depth at the server maximum, or within `vtxo_refresh_expiry_threshold` (144 blocks mainnet) of expiry |
| "Refresh now" (`RefreshModalView` → `refreshManually`) | user tap | bark's `getVtxosToRefresh` set: the must set plus, once any must exists, the should set (half max exit depth, 172 blocks to expiry, uneconomical to exit, dust) |

The button appears the moment bark flags a VTXO, which is before either
automatic path acts, so a user who opens the app in that window sees a
tap to make. A user who does not open the app at all gets one local
notification when the free window opens, and nothing else stands between
a closed app and the server's expiry sweep.

## 2. Claims

Read 2026-11-29 at tag `bark-0.9.0` in `~/workspace/arke/upstream/bark` (both `bark/`
and `server/`; the checkout HEAD is `e9a46aa` on master, every line below
was read with `git show bark-0.9.0:<path>`) and in the DerivedData
bindings checkout (`bark-ffi-bindings`, commit `1c65cc1`,
`swift/Sources/Bark/Bark.swift`). Second's deployed server version is not
visible from here; the server claims hold for the tag our bindings wrap.

### 2.1 The binding and the client

| # | Claim | Label | Where |
|---|---|---|---|
| C1 | `refreshVtxosScheduled(vtxoIds: [String], scheduledHeight: UInt32) async throws -> RoundState?` is on `WalletProtocol` and `Wallet`, next to `refreshVtxosDelegated`. Doc: "the server charges less the closer a VTXO is to expiry, so scheduling further out never costs more than refreshing now." | verified | `Bark.swift:2607`, `:4636` |
| C2 | Nothing in `Shared/` calls it; it is listed as unadopted. | verified | grep; `Bark_Bindings_Unadopted_API.md:399` |
| C3 | `RoundState` carries `state: RoundFlowKind` (`delegatedPending` / `pending` / `ongoing`) and `scheduledHeight: UInt32?`, "only set while state is delegatedPending". `pendingRoundStates()` is on the protocol, the FFI and `WalletManager+Operations`. | verified | `Bark.swift:9722-9736`, `:11929`; `BarkWalletProtocol.swift:150`; `WalletManager+Operations.swift:241` |
| C4 | bark prices a scheduled refresh at the scheduled height: `build_scheduled_refresh_participation(vtxos, height)` → `inner_build_refresh_participation(vtxos, Some(height))`, "with the refresh fee calculated at `height`". | verified | `bark/src/lib.rs:2388-2402`, `:2515-2531` |
| C5 | A delegated scheduled refresh does **not** lock its inputs on the client. Inputs are locked only when an interactive attempt starts. Spending a scheduled VTXO works as normal. | verified | `bark/src/round/mod.rs:2101-2114` ("The inputs are only locked once an attempt starts"), `:749-751` |
| C6 | bark writes the `Pending` refresh movement before the server call and marks it Failed if the call throws (`new_guarded_movement_with_update`, `OnDropStatus::Failed`). Same as the non-scheduled delegated path, so Guard C sees a scheduled refresh from the moment it is made. **False at bark 0.9.1 for scheduled heights** (2026-12-12): a scheduled participation gets its movement only once the server has run it, and `refresh_vtxos_scheduled` now goes through the same path; next-round participations still write it. `Refresh_Pass_Retirement.md` R8. | verified at 0.9.0; superseded | `bark/src/round/mod.rs:2116-2141` |
| C7 | On sync, a `NonInteractivePending` state whose server record is gone gets `RoundNotFound`: inputs unlocked, movement finished as `Failed`, flow `Failed`. | verified for the branch; the mapping of the gRPC not-found status to `HarkProgressResult::RoundNotFound` is **derived** from the branch comment, not traced through `progress_delegated` | `bark/src/round/mod.rs:772-800` |
| C8 | If a scheduled refresh loses some but not all inputs (one spent elsewhere), bark 0.9.0 enters `Redelegating` and resubmits the rest at the same scheduled height on the next sync. Losing all inputs goes through C7. | verified | `bark/src/round/mod.rs:464-520`, `:752-768` |
| C9 | A scheduled refresh cannot be cancelled from the client: `try_cancel` bails for `NonInteractivePending` and `Redelegating` ("not yet possible to cancel pending delegated rounds"). | verified | `bark/src/round/mod.rs:331-336` |
| C10 | The mailbox `RoundParticipationCompleted` message makes bark recover the participation by unlock hash (`recover_delegated_participation`), so a round the app never saw run is still picked up; `Wallet::sync` also runs `sync_pending_rounds`. | verified | `bark/src/mailbox.rs:439-448`, `:586-602`; `Launch_Ark_First_Refresh.md` C2 |
| C11 | The daemon's must rule: `needs_refresh` is `expiry <= tip` or exit depth at the server max; plus "tip > expiry − threshold" with the threshold 144 on mainnet, 12 elsewhere. The app passes `nil` for that config value, so bark's default applies. | verified | `bark/src/vtxo/state.rs:243`, `bark/src/vtxo/selection/mod.rs:409-428`, `bark/src/config.rs:276,292`; `Refresh_Deduplication.md` §1 |
| C12 | bark has no "schedule at the cheapest height" helper. `maybe_schedule_maintenance_refresh_delegated` schedules the due set for the **next** round. The height policy has to live in the app. | verified | `bark/src/lib.rs:2047-2060` |

### 2.2 The server

| # | Claim | Label | Where |
|---|---|---|---|
| S1 | Registration rejects any input whose expiry is at or before the scheduled height ("expires at height X, before the scheduled refresh height Y"). | verified | `server/src/round/mod.rs:2128-2138` |
| S2 | The fee is validated once, at registration, as if the refresh happened at the scheduled height, and never re-checked at round time ("fees only decrease as the tip advances, so a stored participation always still covers them"). | verified | `server/src/round/mod.rs:2140-2151` |
| S3 | A new submission over the same inputs deletes every earlier **not-yet-issued** participation on those inputs before storing (`delete_pending_participations_for_inputs`, `round_id IS NULL`). Issued ones are untouched. Scheduled and next-round scheduled refreshes are treated alike. | verified | `server/src/database/rounds/mod.rs:276-290`, `server/src/database/query.rs:319-346` |
| S4 | When the server records any spend of a VTXO (arkoor, round, offboard) it deletes not-yet-issued participations naming it. | verified | `server/src/database/tree.rs:581`, `:810-824` |
| S5 | A scheduled refresh is loaded into a round once `scheduled_height <= tip` (`get_all_pending_round_participations`). At round time a banned, in-flux or already-registered input **defers** it to a later round; a spent or exited input fails the input fetch and the participation is **deleted** (corrected 2026-11-29 review; a DB read error is the only "check failed" deferral). | verified | `server/src/database/rounds/mod.rs:231-250`, `server/src/round/mod.rs:821-825`, `:859-930` |
| S6 | The status RPC answers not-found for a deleted scheduled refresh. | verified | `server/src/rpcserver/ark.rs:916-935` |

### 2.3 The app (as it stood on 2026-11-29; A2, A4, A5 and A6 describe the pre-change code and are superseded by §3)

| # | Claim | Label | Where |
|---|---|---|---|
| A1 | `FeeSchedule.freeRefreshBlocks` gives the free window size: free while fewer than this many blocks from expiry; `.max` when always free, `nil` when never free. `isFreeRefresh(blocksUntilExpiry:)` is the per-VTXO form. | verified | `ArkeUI/.../FeeSchedule.swift:150-164` |
| A2 | `VTXORefreshService` already computes the free-window start height (`calculateNextFreeRefreshHeight`) for the reminder; it is private and signet-adjusted. | verified | `VTXORefreshService.swift:510-590` |
| A3 | Guard C (`vtxoIdsBeingRefreshed`) is the union of pending `.refresh` movement inputs and `pendingRoundInputVtxos()`; Guard B is `exitingVtxoIds()`; the 24 h rejection back-off is `RefreshRejectionBackoff`. All three are applied in the same order by the service and by `BalanceRefreshStatusViewModel.loadData`. | verified | `VTXORefreshService.swift:319-348`; `BalanceRefreshStatusViewModel.swift:165-182` |
| A4 | The card has six states (`BalanceRefreshCardState`: refreshing, refreshNow, refused, tooSmall, countdown, idle) resolved by one pure function with tests. | verified | `Shared/Views/Balance/BalanceRefreshCardState.swift`; `Tests/Shared/BalanceRefreshCardStateTests.swift` |
| A5 | A Failed refresh movement renders as "Failed refresh" in Activity; nothing filters refresh rows out. | verified | `TransactionModel+DisplayHelpers.swift:47-52`; grep for an Activity filter found none |
| A6 | `MockBarkWallet` implements `pendingRoundStates()` and `refreshVtxosDelegated`, not `refreshVtxosScheduled`. | verified | `MockBarkWallet.swift:615`, `:640` |
| A7 | Second mainnet: VTXO expiry delta 4032 blocks, round interval 3600 s. **Second signet** (simulator log 2026-11-29, `FFI ArkInfo fields`): VTXO lifetime **144** blocks, exit delta 12, round interval 300 s; refresh fee table `[0: ppm 0, 288: 2000, 1008: 4000, 2016: 5000]`, base fee 0 — i.e. free while fewer than 288 blocks from expiry, which on signet is the whole lifetime. The mainnet table is still unrecorded. | verified for signet (log line) and the two mainnet figures (`Ark_Server_Selection.md`); mainnet fee table still owed from a phone export |

No assumed claims remain on the build path. The one derived claim (C7's
status mapping) is confirmed or refuted by the simulator run in §7 step 3.

## 3. Design

### 3.1 One policy, run whenever the app is open

`VTXORefreshService.checkAndRefreshVTXOs` keeps its name and its
`isChecking` gate. It runs at launch, on foreground return, twenty
seconds after the last wallet movement event (`scheduleAfterWalletEvent`,
coalesced), and at once after a mailbox push wake
(`scheduleNowAfterPushWake`, §3.12). `selectCandidates` does Steps 1–2
(data, Guard B, Guard C, back-off); `RefreshSchedule.plan` does the rest:

```
candidates = spendable − exiting − scheduled − held back
plan       = RefreshSchedule.plan(candidates, due: bark's getVtxosToRefresh,
                                  hosts: scheduled real coins alone in their refresh)
             // targets (3.2), due set → next round (3.3), dust folding (3.11)
refreshVtxosDelegated(plan.nextRound)          one call
refreshVtxosScheduled(group, at: h)            one call per height h
```

"Scheduled" is true when the VTXO is in `vtxoIdsBeingRefreshed()` (Guard
C, A3) **or** was scheduled by this session in the last ten minutes
(`recentlyScheduledAt`, see §10, first phone export). By C6 a scheduled
refresh writes the pending movement at once, so Guard C covers it without
a new signal. The round states (C3) are read for the card (3.5), for the
valve switch (3.4) and for the hosts (3.11).

### 3.2 The height rule

With `free = feeSchedule.refresh.freeRefreshBlocks` (A1), the server's
rule "free while `blocksUntilExpiry < free`" and `threshold` = bark's
live must-refresh threshold read back from the wallet config
(`getConfig().vtxoRefreshThresholdBlocks`: 144 on mainnet, 12 on signet;
the 144 constant only if the read throws — §10, simulator finding 1):

| `free` | Schedule at |
|---|---|
| a number | `max(expiry − threshold, expiry − free + 1)` — the threshold, or the first free block if the window opens later |
| `.max` (always free) | `expiry − threshold` |
| `nil` (never free) | `expiry − threshold` — pay the fee the daemon would have paid, but without needing the app open. DECIDED 2026-11-29 |

Capped at `expiry − 1` (S1). A height already behind the tip goes to the
next round (bark's due set has it anyway); a height **at** the tip is still
scheduled, because the app's tip is an estimate that can run a block ahead and
a scheduled refresh at or below the server tip is picked up next round, priced at the
scheduled height (review F6). Fee is fixed at scheduled refresh (S2, C4).

**Changed in review (F3, 2026-11-29):** the first draft scheduled the *first*
free block. That refreshes as often as the free window is long — on a
server whose window covers the whole lifetime, on every launch — which is
the loop the deleted signet lifespan cap existed for. Scheduled refresh the latest
safe height gives one refresh per VTXO lifetime, free whenever the server
offers a free window at all, and lines up with the daemon's own timing.
The signet 10 % cap and the free-window wait both go.

**Buckets (2026-11-30, review gap 2):** the height is rounded down to a
multiple of `RefreshSchedule.defaultBucketBlocks` (6), never below the
first free block and never to expiry, so a wallet with hundreds of
expiries makes a handful of calls. At most an hour of earliness.

Grouping: one `refreshVtxosScheduled` call per distinct (bucketed) height,
so VTXOs with nearby expiries refresh in one round. The 330-sat floor
(`RefreshExclusion.minimumRefreshAmountSats`) applies per call; what a
group under the floor does is §3.11.

### 3.3 The should-refresh reasons go in now

bark's `getVtxosToRefresh` (C11, and `Refresh_Deduplication.md` §10 for
the inclusive rule) flags exit depth, uneconomical-to-exit and dust only
once a must-refresh VTXO exists. Those reasons do not improve with time,
so they are scheduled for the next round with the existing
`refreshVtxosDelegated`, which is the call the tap makes today. The
existing error handling of that call (unusable-inputs classifier,
back-off, refetch-before-classify) is reused unchanged.

### 3.4 Re-scheduling, the valve, and exits

A second launch finds the VTXO in Guard C and skips it. A changed fee table
is no reason to re-schedule: the fixed fee was accepted when scheduled and
S2 says it never rises. The cases that do produce a second submission for
the same input:

- **The dust pad (§3.11, rule 2).** When expired small coins have no real
  coin of their own to join, the smallest scheduled real coin that is
  *alone in its scheduled refresh* is resubmitted for the next round. The
  server replaces its participation (S3); one superseded row, hidden.
- **Guard C's near-expiry valve.** The valve re-admits a Guard C coin
  inside the threshold so a *stuck* pending entry cannot block a renewal.
  A scheduled coin's entry is legitimately weeks old, so the valve is
  **shut whenever bark holds any round state** (future scheduled, next
  round or issued) and whenever the round list cannot be read; it uses the
  live threshold, not the 144 constant (review 2026-11-30, F8/F10). Both
  the service and the card apply the same rule.
- **The daemon got there first.** If the free window opens inside the
  daemon's 144-block threshold and the app is open at a round attempt,
  the daemon refreshes interactively (C11); the server then drops the
  scheduled refresh (S4) and the phone shows one Failed row (C7). Funds are fine.
  Accepted; covered by 3.6.
  **Upstream 2026-12-17 (bark 0.9.2, #2978): does not touch this row.**
  The fix covers interactive rounds only (offboards, onchain sends): a
  wallet that misses the Finished event asks the server for its
  participation status before failing. Since the 0.29 bump the app runs
  `.delegated`, so the daemon's refresh in this bullet is a delegated
  submission, not an interactive round, and the Failed row comes from S4,
  which stands (`Migrations/Bark-0.29.0-to-0.30.0/README.md` B1, review F2).
- **The user spent the VTXO.** Same path: scheduled refresh dropped (S4), one
  Failed row (C7); a multi-input scheduled refresh shrinks and re-delegates on its
  own (C8).

C9 means the app cannot cancel a scheduled refresh, so there is no "unschedule" UI. The
exit pre-flight item that prescribed cancel-and-proceed was already
redesigned to wait/warn for delegated rounds (`Refresh_Deduplication.md`
§8).

**Exits versus scheduled refreshes (review F2, 2026-11-29).** The first draft said
"a scheduled VTXO is not offered for a forced move". With every VTXO scheduled
that would make forced moves impossible, so it is not the rule. What the
source says: the server drops a scheduled refresh only when it records a spend of
the input (S4: arkoor, round, offboard) or when the scheduled refresh's round finds
the input unusable, and an exit counts as unusable only once it has
**confirmed** (`is_exited()` = `confirmed_height.is_some()`,
`server/src/database/model.rs:169`). So a forced move that has not
confirmed by the scheduled height gets its VTXO refreshed under it and
self-cancels, the 2026-07-11 incident shape, no funds lost. A multi-input
scheduled refresh re-delegates without the exiting input on its own (C8); a
single-input scheduled refresh stands. Built as an **advisory**, like the existing
"refresh in progress" note: the exit screen shows "Refresh scheduled in about
N", only when N is within a day, and says the funds stay in the payments
balance either way. DECIDED 2026-11-30 (§8 call 5): never blocks. Also
built: the exit screen's "refresh in progress" advisory now reads bark's
round states instead of the pending-movement signal, which every scheduled
refresh keeps raised (F1).

### 3.5 The card and the modal

`BalanceRefreshCardState` gains `scheduling` and `scheduled(blocks:)`; the
countdown state is gone. As built: refreshing (a pending round that is not
a future scheduled refresh, or a pending refresh movement with no round
state behind it, or rounds present with the height unknown) → scheduling
(unscheduled VTXOs exist and the launch pass has not run yet) → refreshNow
(unscheduled VTXOs after a pass, i.e. a scheduled refresh failed; the only
CTA) → refused → scheduled (earliest future `scheduledHeight` among the
pending round states, C3, as "Refresh scheduled in N") → tooSmall → idle.
The view model's `hasActiveRefresh` reads the round states
(`RefreshSchedule.hasRefreshInFlight`), falling back to the movement signal
only when the round list is empty; `WalletManager.hasActiveRefresh` itself
is unchanged and still means "a pending refresh movement exists" (Guard C
needs that). The card's one line has no room for an explanation, so the
tap carries it: in the scheduled, refreshing and scheduling states the
modal opens on a status note ("Your coins are scheduled for a refresh in
N. The server runs it on its own, even while Arké is closed. Nothing to
do.") with the button disabled (UX review 2026-11-30). "Refresh now"
survives as the escape hatch: the modal runs the same plan as the pass,
its button reads "Schedule", and it reports the existing
`ManualRefreshOutcome` cases plus `belowMinimum` from the plan's
unplaceable dust; missing data throws instead of reading as "nothing to
do" (review F7).

### 3.6 Refresh rows in Activity — DECIDED 2026-11-29: hide

After this change a Failed refresh movement is the normal trace of a spend
or a daemon preemption (3.4), not a fault. Ruling (Christoph): hide them,
and also hide completed refreshes whose fee was zero; keep a full refresh
history in X-Ray for development.

Rule, one pure function (`TransactionVisibility.isHiddenFromActivity`),
applied by both Activity lists before the tag and contact filters, and
read by the X-Ray section only to count what is hidden —
`WalletManager.transactions`, Guard C and the balance card keep seeing
every row:

| Refresh row | Activity | X-Ray history |
|---|---|---|
| pending (a scheduled refresh or a running refresh) | hidden (DECIDED 2026-11-30) | shown |
| confirmed, fee 0 | hidden | shown |
| confirmed, fee > 0 | shown ("Refresh" with the fee as a negative amount; the row's own fee line is commented out, pre-existing) | shown |
| failed or cancelled | hidden | shown |

Amended 2026-11-30 after the first phone launch put five pending
"Refreshing" rows in Activity, one per scheduled height, for the life of
the scheduled refreshes (§10): pending refresh rows are hidden too. The balance card
carries the live state ("Refresh scheduled in ~N", "Refreshing"), so the one
refresh row Activity ever shows is a completed refresh that cost a fee.
A genuine server rejection still reaches the user through the card's
`refused` state and the modal, which is where the remedy text lives. The
X-Ray section lists the refresh movements with date, status, input count,
amount and fee, newest first, forty rows then a count of the rest. The
refresh row's detail explainer now says why only paid ones appear. This
closes the DECIDE line "Hide failed and completed refreshes that were
free?".

### 3.7 The reminder

`scheduleNextRefreshNotification` arms one local notification, from two
sources, whichever comes first, recomputed after every pass:

1. **Coins a pass could schedule but has not** (a failed or offline pass):
   their scheduled height plus a day of grace, naming the amount ("Time to
   Refresh" / "X needs a refresh to stay spendable. Open Arké to schedule
   it."). Coins the plan cannot place are left out.
2. **Renewal after a server-run refresh** (review 2026-11-30, gap 1): the
   scheduled refresh produces a coin the app has never seen and cannot
   schedule until the next open, so remind before that coin becomes due:
   scheduled height + lifetime − threshold − grace, never earlier than the
   refresh itself (F11), as "Refresh due soon" / "Your payments balance
   needs its next refresh scheduled. Opening Arké once does it." One
   notification per lifetime for a dormant wallet.

A read failure keeps the previous reminder armed instead of clearing it
(F4, F12). The Tier 0 "Expiry-critical reminders" item owns the
denied-permission half; this plan does not fix that.

### 3.8 What is deleted

`findVTXOsForAutoRefresh`, `maxLifespanPercentForAutoRefresh`, the hourly
`Timer` and `checkInterval`, `calculateNextFreeRefreshHeight` (the height
rule of 3.2 lives in the new pure `RefreshSchedule`). `triggerImmediateCheck()`
stays: `WalletManager.triggerVTXORefreshCheck` still wraps it (both dead;
not yet in the backlog).

### 3.9 Explicitly unchanged

Guard B, the 24 h back-off and its classifier, the 330 floor, the three
Data/debug force-refresh sites, the daemon (it stays running; it is the
belt to the scheduled refresh's braces), the forced-move start flow and
its candidate list. Changed and described elsewhere: Guard C gained the
valve switch (3.4), the mailbox observer gained the immediate pass (3.12),
the exit screen's two advisories (3.4).

### 3.11 Small coins (DECIDED 2026-11-30)

Christoph's wallet receives a 1 to 3 sat VTXO every hour from his Bitaxe
through Arkpool: about 24 a day, 720 a month, each with its own expiry.
bark refuses to build a refresh whose input total is under 330 sats, the
dust rule refuses them as send outputs, an exit is uneconomical, and bark's
own maintenance refresh fails on them every round ("vtxo amount must be at
least 0.00000330 BTC"). Left alone they go to the server's expiry sweep and
the balance shrinks with no row to explain it. The floor applies to the
input total of one refresh, not per input, so the fix is to fold them into
a real VTXO's refresh. Rules, in `RefreshSchedule.plan`:

In the order the code applies them:

1. **Dissolve.** A scheduled group under the floor is dissolved; its coins
   look for a ride.
2. **Pad.** When the next-round group (bark's due set, usually expired
   small coins) is under the floor, the smallest real VTXO (at or above the
   floor) is pulled into it and pays its ppm now instead of nothing later —
   **only if that fee is at most the sats being rescued** (review
   2026-11-30: a wallet with one large coin must not pay ppm on it for a
   few sats of dust). First choice: a real coin this pass is scheduling
   (the rest of its group dissolves if it falls under the floor). Second
   choice: a **host**, a real coin the server already holds a scheduled
   refresh for, alone in its pending refresh movement (resubmitting
   replaces the whole participation, siblings included — review F9), not
   locked in an issued round, not exiting, not held back. Smallest coin,
   not nearest expiry: least fee, smallest coin at risk. On Christoph's
   wallet the 1,008-sat coin, fee 6 sats (§10).
3. **Ride along with the next round.** When a next-round call is being
   made, every small coin joins it. If the next-round group is under the
   floor and nothing can pad it, its coins become small coins too.
4. **Ride along with a scheduled refresh.** Each remaining small coin
   joins the latest scheduled refresh whose height is still below the
   coin's expiry (the server rejects a scheduled input that expires at or
   before the height, S1). Fee on a 2-sat input rounds to zero at any ppm.
5. **Dust alone.** Small coins with no host still go to the next round if
   they add up to the floor on their own.
6. What is left is `unscheduled`: a wallet whose whole balance is dust.
   Only then does the card say "Too small to refresh".

The manual modal shows the same plan: "Refresh now" offers the folded set
with bark's fee estimate, plus one line naming the coin pulled forward and
how many small coins ride with it. The reminder counts only what the plan
can submit.

**Verified on mainnet 2026-11-30 (§10, third export):** the server accepts
expired but unswept VTXOs as next-round inputs — 93 of them, in one
participation with a 1,008-sat host, fee 6 sats. If dust has been swept
first the server names those ids as unusable and the back-off holds them
for 24 h as today. Upstream ask filed as `Bark_Bindings_Feedback.md` ask 25.

### 3.12 The relay and the notifications (DECIDED 2026-11-30)

The relay plays no part in scheduling: a scheduled refresh is between the
app and the Ark server, and no relay call is added. When the server runs
one it posts a round-completed message to the mailbox, which the relay
forwards as a **silent** push (`mailbox_round_participation_completed`, no
banner) — right for maintenance, and the receive sound and haptic ignore
refresh movements anyway.

What that push does depends on the app's state:

- **Foreground or suspended:** the mailbox observer refreshes, bark picks
  up the completed round, and the pass runs **immediately** after the
  refresh (`scheduleNowAfterPushWake`), under one background activity
  assertion covering the whole wake, so the new VTXO is scheduled inside
  the ~30 s window. The 20 s coalescing of the foreground event path
  would have outlasted it. This turns the relay's existing silent push
  into the thing Neil asked about: refreshes keep chaining without the
  user opening the app, as long as the app is in the switcher.
- **Terminated:** a mailbox push that launches the app reaches no
  observer (`Launch_Init_Deferral.md`, by design). The renewal reminder
  (§3.7) covers this: one local notification per lifetime.
- **Notifications off in the app:** no relay registration, no pushes; the
  renewal reminder covers it too, subject to the system permission (the
  Tier 0 "Expiry-critical reminders" item).

Local notifications: two reminders behind one identifier — "needs a
refresh" for schedulable coins a pass left unscheduled, and the renewal
reminder before a server-run refresh's output becomes due. Whichever is
earlier is armed; every pass recomputes it; a tap lands on the Balance
tab, where the launch pass has already done the scheduling.

Not verified: a real silent-push wake on the phone with the app
suspended, from a completed scheduled refresh. Expect in the export:
`Mailbox update notification received`, the refresh, then `Mailbox push
wake — scheduling new VTXOs now` and one `📅 Refresh scheduled` for the
new coin, all within one wake. `Background_Execution.md` Phase 3 (BGTask
refresh) is moot after this plan; Phase 2's "widen the mailbox wake into
a full pass" is partly done here for the refresh half.

## 4. Adoption surface

- `BarkWalletProtocol`: `refreshVtxosScheduled(vtxoIds:scheduledHeight:) async throws -> RoundState?` — thin mirror, no policy.
- `BarkWalletFFI+VTXO.swift`: wrapper beside `refreshVtxosDelegated`, same logging and error classification.
- `MockBarkWallet`: stub returning `nil` (A6).
- `WalletManager+Operations.swift`: passthrough beside the delegated one.
- `Bark_Bindings_Unadopted_API.md`: move the entry to adopted.
- New pure type `RefreshSchedule` (height rule, grouping) with tests.

## 5. Sibling sweep

| Site | Verdict |
|---|---|
| `VTXORefreshService.checkAndRefreshVTXOs` | changed (3.1) |
| `VTXORefreshService.refreshManually` | changed — schedules instead of refreshing (3.5) |
| `VTXORefreshService.scheduleNextRefreshNotification` | changed (3.7) |
| `BalanceRefreshStatusViewModel.loadData` + `BalanceRefreshCardState.resolve` | changed (3.5); must read `pendingRoundStates()` for the height |
| `RefreshModalView` / `RefreshModalFormView` / `RefreshModalSuccessView` | changed — copy for "scheduled" |
| `BalanceRefreshTag` pill (ArkéUI) | covered via the resolver |
| `RefreshExclusion.filter` / `isExcluded` | changed — `valveEnabled` and `thresholdBlocks` parameters (3.4) |
| `WalletNotificationService` movement created / updated | changed — `scheduleAfterWalletEvent()` after each (3.1) |
| `WalletManager+Notifications` mailbox observer | changed — assertion + `scheduleNowAfterPushWake()` (3.12) |
| `TransactionList_iOS`, desktop `TransactionList`, `RefreshHistorySectionView_iOS`, `DataView_iOS` | changed (3.6) |
| `PendingRoundsListView_iOS` row | changed — "Scheduled for block N" label |
| `BalanceRefreshStatusContainer(Compact)` | changed — colours and icon for the new states |
| `VTXOListView` ×2, `VTXODeveloperActionsView`, `DataView_iOS.maintenanceDelegated()` | exempt — debug force paths, outside the policy by design (`Refresh_Deduplication.md` §3.2) |
| `WalletOperationsService.refreshVtxosDelegated(vtxo_ids:)` (legacy `String` return) | exempt — no caller on the policy path; candidate for the Tier 4 dead-code line |
| `ExitView_iOS` + `NoExitView` (ArkéUI) | changed after review — "refresh in progress" advisory re-based on round states (F1); "refresh scheduled in ~N" advisory added (F2 interim, §3.4); candidates still every uncovered spendable VTXO |
| `ExitProgressionService` (Guard B producer) | unchanged |
| `BackgroundTaskCoordinator` | unchanged; `Refresh_Deduplication.md` §7's rule (route any future background refresh through the service) now reads "through the scheduled refresh policy" |
| Desktop `BalanceView` / `DataView` | compile via Shared; no desktop build (parked) |
| `TransactionModel+DisplayHelpers` refresh explainer | changed — one sentence on why only paid refreshes are listed (3.6) |

## 6. Fault classes

- **Scope (1):** every scheduling site listed in §5; the three debug sites
  stay outside on purpose and are listed as such.
- **Path asymmetry (2):** scheduled refresh call throws → refetch before classifying
  (C6 writes a movement first), same as today; offline launch → nothing
  scheduled, reminder stays armed (3.7); partial batch rejection → the
  existing per-id back-off. The spend-before-height and daemon-preemption
  paths end in one Failed row each, by design (3.4, 3.6).
- **Ownership (3):** the server owns the scheduled refresh; the phone owns the
  decision to schedule and the display. bark's pending refresh movements
  and round states are the source of "scheduled" (C3, C6); the only
  app-side state is the ten-minute in-session ledger that covers Guard C's
  lag, cleared on `stop()`.
- **Boundary assumptions (4):** C1–C12, S1–S6 read at the tag; the fee
  table of Second's server (A7) is read from a live export before
  building; the C7 mapping is exercised in §7.
- **Trusted claims (5):** the binding's "never costs more" doc comment is
  backed by S2 and C4, not taken on faith.

## 7. Verification

1. `XcodeRefreshCodeIssuesInFile` per file, one `BuildProject`.
2. Scoped suites: new `RefreshScheduleTests` (height rule: free number /
   `.max` / `nil`, tip past the free start, expiry edge, bucketing; plan:
   due set, grouping by height, dust folding, fee bound, hosts),
   `RefreshExclusionTests`, `RefreshRejectionTests`,
   `BalanceRefreshCardStateTests` (state precedence),
   `TransactionVisibilityTests`.
3. **Simulator, signet wallet (`iPhone 17e`):** fund one VTXO; launch;
   expect one pending refresh row in X-Ray's history and a "Refresh
   scheduled" card with a height below expiry; relaunch → no second row (Guard C); spend part of the
   wallet so a scheduled VTXO is consumed → within one sync the row flips to
   Failed/superseded (confirms C7's derived mapping); let the height
   arrive → a Refresh row completes without a tap. Signet's 12-block
   threshold and short lifetime make the whole cycle fit in a day.
4. **Device, mainnet, Christoph's wallet:** one launch after the build;
   expect the card to read scheduled with a date about `free` blocks before
   the earliest expiry; export logs for the `FFI ArkInfo fields` line (A7)
   and the scheduled refresh line. No tap required thereafter. Seed-touching rule
   does not apply (no mnemonic path), but it is a funds path: the
   adversarial pass runs before the device day.
5. Fresh-context adversarial pass on the commit range, area "refresh".
6. Full mobile suite once, after the pass.

## 8. Calls Christoph owns

1. ~~Build this plan~~ DECIDED 2026-11-29: build now.
2. ~~§3.2 `nil` row~~ DECIDED 2026-11-29: schedule at the 144-block threshold
   and pay.
3. ~~§3.6~~ DECIDED 2026-11-29: hide failed, cancelled and zero-fee
   completed refresh rows; full history in X-Ray.
4. Whether to file the upstream asks in `Bark_Bindings_Feedback.md`: a
   bark helper that schedules the due set at the latest safe height (C12), and
   a cancel path for pending delegated rounds (C9, bark's own TODO) — the
   latter is what would let a forced move unschedule its VTXO first. Christoph
   2026-11-29: not sending Neil anything for now; the asks stay open.
5. ~~**Exits versus scheduled refreshes (§3.4, review F2).**~~ DECIDED
   2026-11-30 (Christoph): **advisory only, no block.** A user starting a
   forced move may have good reasons and may be in a precarious
   situation; the app must not lock them in. The exit screen keeps the
   "Refresh scheduled in about N" note and the exit fails open, as
   `Exit_Refresh_Coordination.md` always required. Revisit only if the
   upstream cancel path (`Bark_Bindings_Feedback.md` §2.7 / ask 18)
   arrives, which would let a forced move unschedule its coin first.

## 10. Build and review record (2026-11-29)

Built the same day as the rulings. Adoption §4 as written; the service
rewrite (§3.1, §3.3, §3.7, §3.8); `RefreshSchedule` (height rule, grouping,
card inputs) with `RefreshScheduleTests`; `TransactionVisibility` with its
tests; `BalanceRefreshCardState` re-tested; X-Ray "Refresh History" section
and the scheduled label on the pending-rounds row. Build green; the five
refresh suites green (50 tests) before the review, re-run after the fixes.

Fresh-context adversarial pass on the uncommitted diff (general-purpose
agent running the `fault-class-reviewer` body; it read bark and the server
at `bark-0.9.0` and the bindings in DerivedData). Dispositions:

| # | Finding | Class | Disposition |
|---|---|---|---|
| F1 | CONFIRMED: the exit screen's "refresh in progress" advisory keyed on `WalletManager.hasActiveRefresh`, which every scheduled refresh keeps raised for weeks | 2, 5 | fixed: `ExitView_iOS` reads the round states (`RefreshSchedule.hasRefreshInFlight`), movement signal only as fallback |
| F2 | CONFIRMED absent / PLAUSIBLE consequence: scheduled VTXOs offered for a forced move; the server runs the scheduled refresh over an unconfirmed exit | 2 | design corrected (§3.4): exclusion would block all exits; advisory "Refresh scheduled in ~N" built; blocking threshold is §8 call 5 |
| F3 | PLAUSIBLE: scheduled refresh the first free block loops on a server whose window is at least the lifetime, the case the deleted signet cap guarded | 4 | fixed: schedule the latest safe height (§3.2); `alwaysFree` test now expects the threshold |
| F4 | CONFIRMED: the reminder was cancelled before the data guard, so a cold offline launch left no floor | 3 | fixed: read first, cancel second; the previous reminder survives a failed read |
| F5 | PLAUSIBLE: a non-rejection error on a later call discarded earlier scheduled refreshes in the same pass | 2 | fixed: `schedule()` records the first error and continues; the manual path throws only if nothing was scheduled |
| F6 | PLAUSIBLE: a target equal to the estimated tip fell to the next round, priced one ppm step higher if the estimate ran ahead | 4 | fixed: a target at the tip is scheduled (§3.2); `targetAtTipIsScheduled` test |
| F7 | PLAUSIBLE: cold offline launch marked the pass as run, so the card offered a CTA whose tap said "already scheduled" | UX | fixed: no data → `lastCheckTime` stays nil (card stays on "scheduled refresh"); manual path throws "wallet data not available" |

Also from the pass: `RoundFlowKind` has `awaitingConfirmations`, `failed`
and `canceled` besides the three in C3; `hasRefreshInFlight` now treats the
two terminal kinds as not in flight. §3.8's claim that `triggerImmediateCheck`
was removed was false and is corrected above. S5 is partly wrong as
written: a spent or exited input fails the round-time check and the
scheduled refresh is **deleted**, not deferred — good for us (no zombie scheduled refresh after
a confirmed exit).

The reviewer did not verify, and neither has anything here: any execution
on a device; Second's actual fee tables (A7, still unrecorded — the
`FFI ArkInfo fields` log line on the next export); the gRPC status →
`RoundNotFound` mapping inside `progress_delegated`; the movement status
`new_guarded_movement_with_update` leaves on success (Guard C's premise);
whether `start_exit` makes the exiting input "unavailable" to a scheduled refresh's
sync; demote → promote in one session against `checkHasRun` on the rebuilt
service; the desktop target (parked).

Full mobile suite after the review fixes: **827 tests, 822 passed, 5
skipped, 0 failed** (result bundle 2026-11-29 19:06, `Arke Tests`
simulator).

### Simulator, signet wallet (2026-11-29, §7 step 3, first half)

Run on the `iPhone 17e` signet wallet, app driven through the faucet by a
device-interaction agent, logs read from Xcode's console. Three findings,
all fixed in the same session:

1. **The threshold must be bark's live value.** Second's signet VTXOs live
   144 blocks and bark's signet threshold is 12 (C11). With the mainnet
   constant, `expiry − 144` is the boarding height, always behind the tip,
   so every signet VTXO would have gone to the next round on every launch —
   review F3's loop, on the test wallet. `selectCandidates` now reads
   `getConfig().vtxoRefreshThresholdBlocks` (144 on mainnet, 12 on signet),
   falling back to the constant only if the read throws.
2. **No pass between launches.** The faucet paid a 10,000-sat VTXO while
   the app was open; nothing scheduled it, because the hourly timer was gone
   and the pass ran only at launch and foreground. bark's own maintenance
   refresh took it 14 s later (the wallet's stale expired VTXO put the
   wallet in the must set, so the new one rode along as a should). Fixed:
   `WalletNotificationService` calls `scheduleAfterWalletEvent()` after every
   movement created or updated, so received payments and completed rounds
   schedule their new VTXOs at once. Cheap when nothing is new.
3. **Card with rounds but no height.** The view model's in-flight decision
   returned false when the block height was unknown even with pending
   rounds present; now rounds without a height read as refreshing.

Also seen: the wallet's one old VTXO (48,954 sats) is past expiry and held
back by the 24 h back-off from an earlier session, so the pass correctly
logged `Nothing to schedule: 1 spendable VTXO(s), 0 scheduled/in flight/exiting,
1 held back`; the Activity card's orange pill vanished as soon as the new
VTXO was locked into bark's round (correct: the pill shows only the CTA
state; the compact row with "Refreshing" lives on the Balance tab, which
the agent did not open). The scheduled refresh line itself is the second half of
step 3: it needs the interactive round to finish so the fresh VTXO is
spendable and unscheduled (see the next entry when it lands).

### Phone, mainnet (2026-11-29 23:51, Christoph's debug export)

First launch of the build on the phone. The fee table (A7, mainnet):
refresh `[0: ppm 0, 288: 2000, 1008: 4000, 2016: 5000]`, base 0 — free
inside the last 288 blocks; lifetime 4032, threshold 144, so scheduled refreshes land
at `expiry − 144`. The wallet holds 98 spendable VTXOs: 5 real ones and 93
dust VTXOs totalling 146 sats, all 93 in bark's due set (exit depth 46–54
with the limit at 100, expired at 977703). What the pass did:

- Scheduled the 5 real VTXOs, one call per expiry height (heights 979547 to
  981267): **five "Refreshing" rows in Activity at once**, which is what
  Christoph saw. By design under §3.2, but see the open question below.
- Skipped the 93-dust group as below the floor — correct, and the daemon
  cannot refresh them either.
- **Re-scheduleed four of the five two seconds later.** The movement events
  the scheduled refreshes themselves produced triggered `scheduleAfterWalletEvent`,
  whose pass found only one of the five new pending refresh movements in
  Guard C, although the refetch had saved all five and the merge had run
  (`saved 4 new` → `Merged 586 ark` → Guard C read: 1 id). The server
  replaced the earlier four (S3); their local round states will fail on a
  later sync and show as hidden Failed rows. Funds unaffected. **Why Guard
  C lagged is not explained by the log**; the pass now logs the pending
  refresh movement count next to the Guard C count so the next export
  settles it.
- Armed the reminder for the 93 dust VTXOs (146 sats), which no pass can
  ever schedule.

Fixed the same night: a recent scheduled refresh counts as scheduled for ten minutes
regardless of Guard C (`recentlyScheduledAt`, in-session only, cleared on
`stop()`); wallet events coalesce into one pass twenty seconds after the
last event instead of one pass per event (ten passes in six seconds in the
export); the reminder ignores unscheduled sets under the floor.

Five scheduled refreshes meant five pending refresh rows in Activity for up to four
weeks. DECIDED 2026-11-30 (Christoph): hide pending refresh rows too; the
balance card carries the state and X-Ray keeps the list (§3.6 amended,
`TransactionVisibility` and its tests updated). The alternative, one
scheduled refresh at the earliest height, was rejected: it would charge 2000 ppm
on the later VTXOs for a cosmetic gain.

**2026-11-30, dust (§3.11).** The 93 one-to-three-sat VTXOs are Christoph's
Bitaxe payouts through Arkpool, one an hour, so the floor skip was not a
one-off but a permanent state of this wallet. Built the same day:
`RefreshSchedule.plan` replaces `groups` (candidates as a plain id, amount,
expiry triple so the balance card can run the same plan on its models);
small coins ride along with the latest scheduled refresh below their
expiry, expired ones pull the smallest real VTXO into the next round, the
modal explains the fold-in and shows bark's fee estimate for the combined
set, "Too small" is reserved for a wallet that is all dust, the reminder
counts only what the plan submits. Seven plan tests in `RefreshScheduleTests`
(59 across the five refresh suites). Upstream ask 25 filed. Device check:
the next phone launch should log one `Folding 93 small coin(s) into a
next-round refresh of a 1950-sat VTXO` line and one next-round
`📅 Refresh scheduled` with 94 inputs; if the server names the expired
ids as unusable instead, the back-off takes them and the plan retries the
real VTXO alone at its height.

**2026-11-30, review of the policy against user behaviours.** Three fixes,
all DECIDED and built the same night (Christoph: "let's do those fixes"):

1. **Fee-bounded pad (§3.11 rule 2).** The pad pulled the smallest real
   VTXO forward regardless of size; a wallet holding one large coin plus a
   few expired sats would have paid ppm on the large coin for them. The
   pad now happens only when refreshing the pad today costs at most the
   sats it rescues (`feeSatsNow`, from the server's refresh fee table at
   the coin's current distance from expiry). Otherwise the dust waits for
   rule 4. Test `padIsFeeBounded`.
2. **One-lifetime reminder (§3.7).** A scheduled refresh runs with the app
   closed and yields a VTXO the app cannot schedule until the next open,
   so a wallet never reopened was protected for one lifetime only. The
   reminder now also fires before that new coin becomes due: scheduled
   height + lifetime − threshold − grace, with its own copy ("Your funds
   were refreshed while Arké was closed. Open Arké once so the next
   refresh can be scheduled."). Whichever of the two reminders comes first
   is the one armed. On Second that is one notification about every four
   weeks for a dormant wallet.
3. **Height buckets (§3.2).** Heights round down to a multiple of six
   blocks (`RefreshSchedule.defaultBucketBlocks`), never below the first
   free block, so a wallet with hundreds of expiries makes a handful of
   calls instead of hundreds. At most an hour of earliness. Test
   `bucketing`; the exact-height tests pin `bucketBlocks: 1`.

**Phone, 2026-11-30 09:07 (second export).** One pass at launch, as
intended: 112 spendable VTXOs (14 new hourly payouts overnight), the five
real ones recognised as scheduled through Guard C (5 pending refresh
movements, 5 pending rounds — the four superseded participations from the
night before are gone), nothing re-scheduled, the renewal reminder armed
for 2027-01-04 (earliest scheduled height + lifetime − threshold − grace,
5,123 blocks out). The Guard C lag of the first night did not recur; it
stays unexplained and covered by the in-session ledger.

What did **not** happen: the dust fold-in. The log says `107 under the floor
with no host`: §3.11's pad rule looked only for a real VTXO *this pass*
was scheduling, and every real coin was already scheduled, so the 163 sats
of dust had nothing to join. Fixed the same morning: the plan also accepts
**hosts**, real coins the server already holds a scheduled refresh for
(spendable, in Guard C, not locked in an issued round, not exiting, not
held back). Resubmitting one for the next round replaces its participation
(S3), costs its fee once under the same fee bound, and leaves one
superseded row. Fail-closed when the locked-input read fails. Tests
`expiredDustUsesAnAlreadyScheduledHost`, `hostIsSecondChoiceAndFeeBounded`.
On this wallet the next pass should pull the 1,950-sat coin forward:
`Folding 107 small coin(s) into a next-round refresh of a 1950-sat VTXO …
replacing that coin's scheduled refresh`.

**Phone, 2026-11-30 09:14 (third export) — the fold-in ran.** At launch:
`Folding 107 small coin(s) into a next-round refresh of a 1008-sat VTXO so
they can move, replacing that coin's scheduled refresh`, then bark's
`Refreshing 108 VTXOs (total amount = 0.00001171 BTC, fee = 0.00000006 BTC,
output = 0.00001165 BTC)` and `📅 Refresh scheduled: 108 VTXO(s), round
state 22, height next round`. The smallest host was chosen (1,008 sats,
not the 1,950 one), the fee was 6 sats for 163 sats rescued, and **the
server accepted 93 expired inputs** — the "expired but unswept inputs are
accepted for the next round" assumption of §3.11 is now verified on
mainnet. Within a minute the pending rounds went from 6 back to 5 as the
replaced participation failed locally (one superseded row, hidden), and
every later pass logged `Nothing to schedule: 112 spendable VTXO(s), 112
scheduled/in flight/exiting`. The renewal reminder stayed armed for
2027-01-04. Expected next: the next hourly round turns the 108 inputs into
one 1,165-sat VTXO, whose movement event schedules it at its own height.

**2026-11-30 09:35, full mobile suite after the last code change (§3.12):
838 tests, 833 passed, 5 skipped, 0 failed** (`Arke Tests` simulator).

**Simulator, signet, 2026-11-30 09:36 — §7 step 3 second half done, and
the push wake exercised.** Yesterday's faucet coin came out of bark's
interactive round as a fresh 10,000-sat VTXO; at launch the pass logged
`Scheduling pass: 1 unscheduled VTXO(s) … 1 future height(s), tip 333097,
free window 288 blocks, threshold 12` and `📅 Refresh scheduled: 1 VTXO(s),
round state 17, height 333144` — expiry minus bark's signet threshold of 12,
on a six-block bucket, 47 blocks out — then the renewal reminder 35 blocks
from now (height + 144 lifetime − 12 − 144 grace). The old expired coin
stays held back. A simulated `mailbox_round_participation_completed` push
(`xcrun simctl push`, which needs a minimal alert in the payload to accept
it) then produced, in order: `Mailbox notification confirmed`, `Mailbox
update notification received, refreshing`, `Mailbox refresh complete`
two seconds later, `Mailbox push wake — scheduling new VTXOs now`, a pass
and the reminder — the §3.12 path, in the foreground. Not exercised: the
same wake with the app suspended under the assertion, and the height
actually arriving (47 blocks, ~8 h; look for one completed Refresh in
X-Ray's history and the output coin scheduled at its own height).

§8 call 5 DECIDED 2026-11-30: advisory only, no block (users in a
precarious situation must not be locked in). Nothing is owed before the
commit plan; the simulator's scheduled height arriving is a passive look
for later (X-Ray history), and the signet device day (`Release_Process.md`)
is where the phone sees a scheduled refresh *run* for the first time.

### Second review round, 2026-11-30 afternoon (three fresh-context passes)

Christoph asked for one more review "from different angles". Three agents
ran in parallel on the uncommitted diff: the fault-class body again, a
user's-eye UX and copy pass, and a plan-versus-code claims audit. Full
suite afterwards: **839 tests, 834 passed, 5 skipped, 0 failed**; the five
refresh suites 64 tests.

Fault-class findings, all fixed the same afternoon:

| # | Finding | Fix |
|---|---|---|
| F8 | CONFIRMED crash: the card's view model built a dictionary with `uniqueKeysWithValues` over candidates + hosts, and a Guard C coin re-admitted by the valve could be both | hosts exclude candidates; dictionary tolerates duplicates |
| F9 | CONFIRMED: resubmitting a host deletes its whole server participation, siblings included, and the siblings were only re-scheduled by a later pass | hosts must be alone in their pending refresh movement (single input) |
| F10 | CONFIRMED: the valve switch keyed on *future* heights and the 144 constant, so a scheduled coin inside the threshold was re-submitted every pass (on signet, every coin) | valve shut while any round state exists or the round list is unreadable; live threshold passed to `RefreshExclusion` |
| F11 | CONFIRMED: on signet the renewal reminder fired before the refresh it announced (lifetime − threshold ≤ grace) | never earlier than the scheduled height + 1 |
| F12 | CONFIRMED: a failed round-list read cleared the renewal reminder and armed nothing | read failure keeps the previous reminder |
| F13 | PLAUSIBLE: a push-wake pass colliding with a running pass was dropped by the gate | the wake waits for the running pass (up to 10 s) then runs |
| F14 | CONFIRMED low: the card's hosts ignored the back-off, the service's did not | card applies the back-off to hosts |
| F15 | CONFIRMED edge: a one-block free window with bucketing could land on expiry | bucketed height capped at expiry − 1; test `bucketingNeverReachesExpiry` |

UX findings, fixed: tapping the card in the scheduled, refreshing or
scheduling state opened a modal saying "not needed" — it now opens on a
status note explaining the state, button disabled; the renewal
notification got its own title and a body that does not claim a refresh
"was" done; the exit advisory shows only when the refresh is within a
day and says the funds stay in the payments balance either way; the modal
button reads "Schedule" / "Scheduling…", the "temporarily locked" line is
replaced by "The server refreshes these coins on its own. You can still
spend them in the meantime.", the fold-in note says the pulled-forward
coin pays a small fee now, "Already refreshing" for a still-scheduling
check reads "Already scheduling", the error string is localised; the
refresh row's detail explainer says free refreshes are not listed. Noted,
not changed: the compact card has no second line by an earlier decision,
so the explanation lives behind the tap; the "Needs refresh" line in the
Payments breakdown (Tier 0 balance item) sits next to "Refresh scheduled";
two stale sentences elsewhere (delete-wallet copy about opening another
device to refresh; the exit cost card's "Refresh while it is available")
are filed in Tier 3; testers will notice pending refresh rows gone from
Activity — release note.

Claims audit: the plan described the first draft in a dozen places. §0,
§1, §2.3, §3.1, §3.2, §3.4, §3.5, §3.6, §3.7, §3.8, §3.9, §3.11, §5, §6, §7
and §8 were corrected to the code as built; the service's own doc
comments, the adopted-API entry and the rename artefacts in log strings
were fixed with them.

**Phone, 2026-11-30 15:33 (fourth export, on the reviewed build).** The
hourly round had run in the meantime: the 108-input next-round refresh
completed and the wallet now holds **5 coins, 181,986 sats spendable,
0 needing refresh** — the four scheduled real coins plus the 1,165-sat
coin that replaced the 1,008-sat host and the 107 payouts (1,171 − 6 fee).
Every pass logged `5 of 5 VTXO(s) already scheduled … 5 pending round(s)`
and `Nothing to schedule`; no resubmission, so the valve rule holds with
real round states present. Renewal reminder armed for 2027-01-04 (5,089
blocks). The dust story on this wallet is closed; from here the hourly
payouts accumulate to the floor and consolidate on their own (§3.11 rule
5).

Not verified in this round: the suspended-app push wake under the
assertion; the signet scheduled height arriving; the card's status-note
tap on a phone (code and build only); the Guard C lag of the first night,
now masked by the ledger.

## 9. Out of scope, filed separately

Background wakes (`Background_Execution.md` Phases 2–4 stay as written;
this plan removes the refresh use case from them). The Tier 0
"Expiry-critical reminders" denied-permission item. The Tier 4 line for
`refreshVtxosScheduled` closes when §4 lands. The "Hide failed and
completed refreshes" DECIDE line closes with §3.6.
