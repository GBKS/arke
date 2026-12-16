# VTXO Refresh Deduplication

**Status: APPROVED 2026-09-21 — code IMPLEMENTED same day (Phases 2-5;
Phase 1 partial, see below); on-device signet verification (§6) still
pending, and it is the gate that decides whether symptom 2 is actually
fixed.** **2026-11-29:** the scheduling model this doc describes (wait for
the free window, hourly check, signet 10 % cap) was replaced by server-side
scheduled refreshes — `Scheduled_Refresh.md` is now the guiding doc for *when* a
refresh is scheduled. Guard C, the valve (now switched off while a live
scheduled refresh exists), the back-off (§9) and the card resolver (§10) carry over;
§6's device steps still apply with "scheduled" in place of the old "scheduled by the tap".

Implementation notes (2026-09-21):
- Phase 1 (**partial**): `RefreshModalView` now routes through
  `refreshVTXOsManually()`, and `refreshAfterVTXOChange()` republishes into
  the unified transaction list — without that second half the refetch never
  reached the readers and Guard C's primary signal was inert (details in the
  §4 Phase 1 note). Of the two halves
  of the parsing check, only **status** was verified statically —
  `mapMovementStatus` lowercases and handles `pending`, unknowns default to
  `.pending`; the stale status comment in `MovementData.swift` corrected. The
  **category** half is still unverified and is the one that can silently
  break the whole signal — see the §6 gate.
- Phase 2: `RefreshExclusion` (pure, unit-tested 9/9) + Guard C in both
  service paths + `WalletManager.vtxoIdsBeingRefreshed()`;
  `pendingRoundInputVtxos()` adopted on the protocol.
- Phase 3 (**with a deliberate deviation**): the orange "Refresh now" side is
  implemented as specified; the blue "Refreshing" side still keys on
  `hasActiveRefresh` (pending `.refresh` movements) rather than the full
  `vtxoIdsBeingRefreshed()` union — see §3.1.
- Manual refresh now returns a `ManualRefreshOutcome`
  (`scheduled` / `nothingToDo` / `alreadyInProgress`) and
  `refreshVTXOsManually()` throws when the service is missing. Without this,
  the modal reported success for the `isChecking` skip introduced by Phase 2.
  (Correction 2026-09-21: originally justified as "a plausible tap given
  `start()` runs a check on every foreground" — the check is per *launch*,
  so this is a cold-launch race, not a foreground one. Narrower than
  claimed, but the modal still must not report a refresh it didn't start.)
- Scope decision: the three Data/debug force-refresh paths stay direct
  callers by design (`VTXOListView` ×2 platforms,
  `VTXODeveloperActionsView`, `DataView_iOS`'s `maintenanceDelegated()` —
  full list in §3.2). They force the server's hand as a power tool, and the
  replace semantics is the point there. Not routed through the service, and
  therefore also outside the `isChecking` gate. Accepted cost: such a tap can
  strand a local pending round state that does not self-heal at 0.7.1 (F9).
  Acceptable for a debug affordance; it would not be for a user-facing
  button.
- `refreshAfterVTXOChange()` now republishes the unified transaction merge —
  see the §4 Phase 1 note. Pre-existing staleness bug, but Guard C's primary
  signal depended on it.

Companion to `Exit_Refresh_Coordination.md` (which coordinates refresh vs
*exit*; this doc coordinates refresh vs *refresh*). Facts below feed three
corrections back into that doc — see §8.

## 1. Problem

Two observed symptoms, one root cause:

1. **Double-scheduling.** The app can call `refreshVtxosDelegated` for VTXOs
   that already have a live delegated refresh request. Nothing app-side
   excludes them, and bark-side selection doesn't either (fact F2).
2. **"Refresh now" during an ongoing refresh.** The balance card shows the
   orange call-to-action while a refresh is already scheduled or running,
   inviting the user to trigger the duplicate manually.

Three independent writers schedule refreshes from overlapping VTXO pools:

| Writer | Selection | Trigger |
|--------|-----------|---------|
| `VTXORefreshService.checkAndRefreshVTXOs()` | `spendableVtxos()` + fee-schedule free window (+ signet 10% lifespan cap) | immediate check on `start()` — **once per app launch**, from `performInitialization()` — then an hourly `Timer` |
| Manual UI (`RefreshModalView`, `VTXOListView`) | `getVtxosToRefresh()` via `BalanceRefreshStatusViewModel.vtxosNeedingRefresh` | user tap on the balance card |
| bark daemon | `get_vtxos_to_refresh()` (expiry threshold, exit depth, dust) | first attempt event of **every** round (F6) |

"Three" counts *classes* of writer; the manual-UI row covers four distinct
app-side call sites, of which two end up gated — enumerated in §3.2.

The windows overlap by construction: the fee-free window sits near expiry,
exactly where the daemon's `vtxo_refresh_expiry_threshold` kicks in. We do
**not** pin that value — the FFI config passes `nil` ("use defaults"), so it
is bark's default; 144 blocks is the figure our own code mirrors
(`RefreshExclusion.hardExpiryThresholdBlocks`,
`ArkConfigModel.vtxoRefreshThresholdBlocks`), pinned against drift by a test
but not actually under our control. Root cause: the app has no notion of
"this VTXO is already being refreshed", and only bookkeeps a per-check
`isChecking` flag that does nothing across checks or writers.

**Check cadence (corrected 2026-09-21 — earlier text here said "every
foreground", which is wrong).** `vtxoRefreshService.start()` is called once
from `WalletManager.performInitialization()`, so the immediate check runs
**per app launch**, not per foreground: no `.active` /
`willEnterForeground` handler touches the service, and
`triggerVTXORefreshCheck()` has no caller anywhere in the app. After launch
only the hourly `Timer` fires, and a main-run-loop timer doesn't fire while
the app is suspended. `stop()` happens only on wallet deletion / migration
reset. Net cadence: **once per launch, then hourly while not suspended.**
This matters both for reasoning about how often a check races another
writer, and for how to force a check during device verification (§6).

## 2. Verified bark facts

Source-read at the **bark-0.7.1 tag** — the release our bark-ffi 0.24
bindings wrap — by a spike agent in the bark repository (2026-09-21; first
pass against master `bark-0.7.1-67-ge80b807ee`, then re-verified against the
tagged release). Line refs are bark-repo paths as reported by the spike.

| # | Fact | Where (bark @ 0.7.1) |
|---|------|----------------------|
| F1 | `refresh_vtxos_delegated` creates the **refresh movement at scheduling time**, `Pending` status, input VTXO ids included — before server registration | `round/mod.rs:2058-2074` |
| F2 | `get_vtxos_to_refresh()` / `spendable_vtxos()` do **not** exclude VTXOs with a pending delegated request; inputs stay spendable until the server issues the participation into a round | `lib.rs:1743-1755`, `lib.rs:2314-2320`, test `round.rs:635-657` |
| F3 | `pending_round_input_vtxos()` is **empty before issuance**; only after the round is issued are inputs locked and listed | `round/mod.rs:2410-2429`, test `round.rs:660-680` |
| F4 | A local `NonInteractivePending` round state is stored after successful server registration (movement first, round-state row second — tiny crash window with movement but no row) | `lib.rs:2279-2291`, `round/mod.rs:2146-2160` |
| F5 | On duplicate delegated requests for the same inputs, the **server deletes the older pending participation**; if the first was already issued, the second is rejected with `unusable_inputs`. No local dedupe exists | `round/mod.rs:275-288`, `round/mod.rs:1965-1977` |
| F6 | The daemon performs maintenance refresh by **interactively joining the first attempt event of every round** (`join_round_for_maintenance_refresh`); it does *not* use delegated scheduling. It creates a movement, locks inputs, and stores round state before acting — fully visible via F1/F3 signals | `daemon/mod.rs:111-125`, `lib.rs:1856-1871` |
| F7 | Pending round states are cleaned up on final Confirmed/Failed/Canceled from `sync_pending_rounds()`; sync errors leave rows persisted (retried by the daemon's periodic sync) | `round/mod.rs:2440-2505` |
| F8 | `cancel_pending_round` / `try_cancel()` **errors for `NonInteractivePending`** — a pending delegated refresh cannot be cancelled through that API | `round/mod.rs:328-340` |
| F9 | bark-0.7.1 has **no re-delegation machinery** (added later upstream): when a newer request steals inputs from an older pending participation, the older local state does not re-delegate or self-cancel — it lingers until a later sync reconciles it | release diff vs master |

### Consequences of double-scheduling on our release

Not fund loss (F5: server validates spendability and replaces rather than
double-accepting), but concretely harmful:

- duplicate `Pending` refresh movements → duplicate rows in Activity;
- orphaned local pending round states with **no self-healing** (F9) — the
  exact "lingering pending round states" identified as the race **amplifier**
  in the 2026-07-11 exit-cancellation incident
  (`Exit_Refresh_Coordination.md`);
- if the first request was already issued, the second call surfaces
  `unusable_inputs` to the user as "Refresh Failed" — for a refresh that is
  in fact running. **Fixed 2026-09-21:** `ManualRefreshOutcome
  .alreadyIssuedByServer` maps this to "Already refreshing", and the auto
  path stops recording it in `lastError`. Detection is by message text
  (`isAlreadyIssuedRejection`; **superseded 2026-10-11 by §9** — the tag
  also fires for spent, exited or banned inputs) because the FFI collapses every `Bark.Error`
  into `BarkWalletFFIError.configurationError(_:)` and discards the variant
  — deliberately narrow, anything unrecognised stays an error. Surfacing
  typed FFI errors is an Open_Follow_Ups item.

Prevention app-side is the only mitigation until a bindings bump picks up
upstream's re-delegation logic.

## 3. Design: one canonical "being refreshed" signal

Because one writer (the daemon) is not app code, the signal must be derived
from wallet-level state, never app-side bookkeeping. From F1/F3/F6 the
complete signal is:

```
vtxoIdsBeingRefreshed =
      input ids of pending `.refresh` movements   // covers scheduled-not-issued,
                                                  // in-round, and daemon windows (F1, F6)
    ∪ pendingRoundInputVtxos()                    // belt-and-braces for the issued
                                                  // window (F3); NOT sufficient alone
```

The movement component is **primary** — it is the only cover for the
scheduled-but-not-issued window (F3) and it is data we already fetch
(`transactions()`). `pendingRoundInputVtxos()` adoption is belt-and-braces
and could ship later without weakening the fix. An app-side "ids I already
submitted" ledger was considered and rejected: F1 makes it redundant, and it
could never see daemon activity.

Every consumer uses one `WalletManager` helper; no view-local variants.

**Safety valve — near-expiry overrides the exclusion.** F7/F9 mean a
`Pending` refresh movement can get stuck (sync error, or a replaced
duplicate with no self-healing at 0.7.1). If Guard C honored a stuck entry
forever, its VTXOs would be permanently excluded from auto-refresh and could
expire — the exact fund-loss Guard B's fail-open stance exists to prevent.
Rule: when a VTXO is inside the hard expiry threshold
(`vtxoRefreshExpiryThreshold`, ours pinned at 144 blocks), the auto-refresh
path ignores the being-refreshed exclusion and schedules anyway. Worst case
is a benign duplicate the server resolves by replacement (F5); the
alternative is a missed renewal. The card may keep showing "Refreshing" in
this state — acceptable.

**The valve is auto-path-only in practice.** As built it lives in
`RefreshExclusion`, so both service paths honour it — but the user cannot
reach it: `hasVtxosToRefresh` ANDs `!hasActiveRefresh`, so a stuck pending
movement hides the "Refresh now" button entirely, and the modal's own list
(`BalanceRefreshStatusViewModel.loadData()`) filters by the being-refreshed
and exiting sets (since 2026-09-24 it applies Guard B too, fail-open, so its
list and amount match what the service will schedule) with no valve, which
would disable the confirm button anyway. Net: a near-expiry VTXO behind a
stuck entry is rescued only by the auto check.

Whether that suffices depends on the real cadence, which is **once per app
launch, then hourly while not suspended** (see §1 — the earlier claim of
"at least once per foreground" was wrong). Against a 144-block window
(≈24h on mainnet, ≈6h on signet) an hourly foreground check clears it
easily, and any launch does too. The residual case is an app left suspended
for the whole window with no launch — then nothing fires. Recorded rather
than fixed: the user-visible fallback is that a stuck entry keeps the card
on "Refreshing", and the UI offers no manual override.

### 3.1 Deviation: `hasActiveRefresh` stays movement-only

Phase 3 specifies blue "Refreshing" whenever `vtxoIdsBeingRefreshed()` is
non-empty. As built, that state keys on `hasActiveRefresh` — the movement
half only. Reason: `hasActiveRefresh` is a synchronous computed property read
from view bodies, and the round-input half needs an `await` on the FFI.
Wrapping it would push an async fetch into every consumer for a component
that F1 makes near-redundant (the movement is written first, at scheduling
time, so it is present whenever round inputs are locked; the only documented
divergence is F4's crash window, which goes the other way).

The asymmetry is deliberate but worth knowing: **Guard C uses the union, the
card's "Refreshing" state uses half of it.** If a case ever turns up with
locked round inputs and no pending movement, the card will under-report while
the exclusion still holds.

### 3.2 Signal completeness ≠ gating completeness

Two different claims, easy to conflate:

- **Signal** is writer-complete. F1 means bark writes the movement at
  scheduling time, so `vtxoIdsBeingRefreshed()` sees *any* writer's work,
  including ones this app doesn't route.
- **Gating** is not. Five app-side sites can schedule a refresh; two consult
  the signal:

| Site | Consults Guard C |
|------|------------------|
| `VTXORefreshService.checkAndRefreshVTXOs()` | yes |
| `VTXORefreshService.refreshManually()` (balance modal) | yes |
| `VTXOListView.swift` + `VTXOListView_iOS.swift` force-refresh | no |
| `VTXODeveloperActionsView.swift` single-VTXO `refreshVtxoDelegated` | no |
| `DataView_iOS.swift` `maintenanceDelegated()` | no |

All three ungated sites are Data/debug surfaces, and the scope decision in
the status notes covers them: they exist to force the server's hand, and the
replace semantics is the point. Recorded here because the decision was
originally written as if `VTXOListView` were the only one.

`maintenanceDelegated()` is the notable one — it's bark-side selection
(`maybe_schedule_maintenance_refresh_delegated`), so it can schedule VTXOs we
never saw. Fine for a debug button, not fine if it ever moves to a
user-facing surface.

**Prerequisite for the signal to work at all:** `vtxoIdsBeingRefreshed()`
reads `WalletManager.transactions`, i.e. the unified service's *stored*
merge. `refreshAfterVTXOChange()` must republish it (it calls
`mergeTransactions()`); the Ark-only `transactionService.refreshTransactions()`
alone does not, and for a while didn't — see the §4 Phase 1 note.

Two further conditions, both found on review 2026-09-21 and both fixed:

- **Read-your-own-writes.** `TransactionService.refreshTransactions()` runs
  through `TaskDeduplicationManager`, which *joins* an in-flight task rather
  than starting a new one. A refresh started before our write would satisfy
  the call with pre-write data. Real producers of the `"transactions"` key:
  `WalletNotificationService` on a bark event (the likeliest, since round
  progression emits them), `performRefresh()`'s task group at launch, any
  pull-to-refresh, and `WalletManager+Notifications`' push-driven
  `refresh()`. (Correction 2026-09-21: an earlier draft said
  "`performRefresh()`'s task group on foreground" — no foreground path calls
  `refresh()`; the app-level triggers are launch, pull-to-refresh, and
  notifications.)
  `refreshAfterVTXOChange()` now uses `refreshTransactionsAfterWrite()` →
  `TaskDeduplicationManager.executeFresh`, which drains any in-flight task
  and then fetches fresh. Draining rather than bypassing matters:
  `upsertTransactionsFromServerData` awaits mid-loop while holding a
  pre-fetched snapshot, so two concurrent runs could both insert the same row.
  (Fixed 2026-09-24: the drained task's own `execute` creator used to remove
  the key unconditionally on completion, deregistering the still-running
  fresh task — so an `execute` arriving during the fresh run started a
  concurrent one, the exact double-insert hazard the drain exists to prevent.
  Both `execute` variants now remove the key only if it is still their own
  task; pinned by `executeJoinsFreshTaskAfterDrain`.)
- **The error path writes too.** Per F1 bark creates the `Pending` movement
  *before* server registration, so a throw from `refreshVtxosDelegated` can
  leave a movement behind. Both paths now refetch before propagating —
  scoped to the scheduling call, so read-only failures earlier in the check
  (e.g. offline) don't trigger an hourly refetch. Without this, a failed
  schedule left the app blind to a lingering `Pending` entry and re-offering
  "Refresh now" for it, which F5/F9 turn into stranded local round state.

## 4. Plan

### Phase 1 — App-side visibility bugs (likely explains symptom 2)

Given F1, a pending refresh movement exists from the moment of scheduling,
so `hasActiveRefresh` *should* flip promptly. Two suspects on our side:

- `RefreshModalView.performRefresh()` never triggers a transaction refetch
  after scheduling (the refetch only happens via the dismiss completion's
  `manager.refresh()`). Fix: call `refreshAfterVTXOChange()` on success,
  like the auto path does.

  **This diagnosis was incomplete, found 2026-09-21 on review.** Routing
  through `refreshAfterVTXOChange()` was *not* sufficient, because that
  method refetched the wrong layer: it called the Ark-only
  `transactionService.refreshTransactions()`, while every reader
  (`hasActiveRefresh`, `vtxoIdsBeingRefreshed()`, the balance card) goes
  through `WalletManager.transactions` →
  `unifiedTransactionService.allTransactions`, a **stored** merge whose only
  writer was `mergeTransactions()`, called solely from
  `WalletManager.performRefresh()`. No observer bridged the two.

  Consequences before the fix:
  - the **auto path never merged at all**, so after an automatic schedule the
    movement half of the signal stayed stale indefinitely. Combined with F3
    (`pendingRoundInputVtxos()` empty before issuance) the whole union was
    empty in the scheduled-but-not-issued window — Guard C inert in exactly
    the window it exists for, and the next hourly check free to
    double-schedule;
  - the **manual path** only updated on sheet dismissal via
    `onRefreshComplete` → `manager.refresh()`, which is symptom 2 as
    originally reported.

  Fix: `refreshAfterVTXOChange()` now calls
  `unifiedTransactionService?.mergeTransactions()` after the Ark refetch.
  Local merge, no extra FFI. This was a pre-existing staleness bug affecting
  all six callers (round progression ×2, exit live-activity, notification
  handler), not just refresh — but Guard C's primary signal depended on it.
- Verify our movement parsing keeps a scheduled-but-not-issued refresh
  movement as `.refresh`/`.pending` with `inputVtxoIds` populated
  (`TransactionService+Parsing.swift` transfer-operation path).
  Partially retired by static review (2026-09-21): identity is safe — the
  app keys transactions as `movement_<id>` (synthetic, stable across the
  pending→confirmed lifecycle, `TransactionService+Parsing.swift:217`), not
  by round txid, and `inputVtxoIds` flows movement → `TransactionData` →
  `PersistentTransaction` → `TransactionModel` intact. Two remaining checks:
  - **status-string mapping** — `MovementData.swift:13` commented the states
    as `"Pending"/"Finished"/"Failed"/"Cancelled"` while bark's wire strings
    are `pending/successful/failed/canceled`
    (`Exit_Refresh_Coordination.md` §2 fact 5). *Retired statically
    2026-09-21:* `mapMovementStatus` lowercases, handles `pending`, and
    defaults unknowns to `.pending`; comment corrected.
  - **category mapping** — still open, and the higher-risk half.
    `MovementCategory` returns `.refresh` only for
    `subsystemName == "bark.round"` **and** `subsystemKind == "refresh"`,
    `.unknown` otherwise (`MovementCategory.swift:208-219`). Every consumer —
    `hasActiveRefresh`, `vtxoIdsBeingRefreshed()`, Guard C — keys on
    `.refresh`. If a delegated refresh movement carries a different
    subsystem/kind at scheduling time, the whole signal is silently and
    permanently empty, and that alone would explain symptom 2. Resolve on
    device, not by source reading (§6).

**Verification gate:** schedule a refresh from the modal on the signet
wallet and log `transactions()`, `getVtxosToRefresh()` immediately after.
If the pending movement is there and correctly parsed, F1 holds through our
FFI and the rest of the plan proceeds unchanged.

### Phase 2 — Canonical signal + Guard C (exclusion at every scheduling site)

- `WalletManager.vtxoIdsBeingRefreshed() -> Set<String>` per §3.
- Adopt `pendingRoundInputVtxos()` in `BarkWalletProtocol` +
  `BarkWalletFFI+VTXO.swift` (thin mirror, no app policy) + `MockBarkWallet`
  stub; update `Bark_Bindings_Unadopted_API.md`.
- Exclusion, mirroring Guard B's shape **and its fail-open rationale** (on
  lookup error proceed unfiltered — a duplicate schedule is benign next to a
  missed near-expiry renewal):
  - `VTXORefreshService.checkAndRefreshVTXOs()` — alongside `exitingVtxoIds()`;
  - `VTXORefreshService.refreshManually()`;
  - `BalanceRefreshStatusViewModel.loadData()` — exclusion becomes
    **unconditional**. (Correction 2026-09-21: the `if hasActiveRefresh` gate
    this replaces was *redundant*, not the blind spot — the view-local helper
    already returned an empty set when no refresh was pending, and
    `hasVtxosToRefresh` ANDs `!hasActiveRefresh` regardless. What the change
    actually buys is the round-input half of the signal. Symptom 2 is
    Phase 1's refetch, or the unverified category mapping.)
- Consolidate the manual path: `RefreshModalView` routed through the
  service / `refreshVTXOsManually()` so selection + exclusions live in one
  place. (`VTXOListView`'s debug force-refresh deliberately stays direct —
  see scope decision in the status notes.)
- Put the manual path behind the same `isChecking` gate as the auto check —
  today `refreshManually` can interleave with an in-flight
  `checkAndRefreshVTXOs` (both suspend at awaits), and each would read a
  pre-exclusion snapshot of the other's work.

### Phase 3 — Balance card state machine

- "Refreshing" (blue) whenever `vtxoIdsBeingRefreshed()` is non-empty —
  covering the whole scheduled→issued→confirmed window, daemon included.
  (Built movement-only instead — see §3.1.)
- "Refresh now" (orange) only when refreshable VTXOs exist that are *not*
  in the being-refreshed set.
- Pending-round state isn't push-observable: the view model fetches it in
  `loadData()`; existing triggers (`transactionVersion`, `reloadTrigger`,
  30s timer) suffice once Phase 1's refetch fix lands.

### Phase 4 — Piggyback fixes in `VTXORefreshService`

- Bump `lastRefreshTime` / `autoRefreshCount` only when
  `refreshVtxosDelegated` returned a round state (today no-op runs count as
  refreshes).
- Move `requestAuthorization` out of the per-cycle notification scheduling
  path (check settings; request once) — a denied prompt is currently
  re-attempted every cycle.

### Phase 5 — Upstream + docs

- `Bark_Bindings_Feedback.md`: (a) `refresh_vtxos_delegated` /
  `get_vtxos_to_refresh` should exclude inputs with live delegated requests
  (or document the replace semantics); (b) `try_cancel` erroring on
  `NonInteractivePending` leaves no cancel path for delegated refreshes;
  (c) note the re-delegation machinery upstream as a concrete reason for the
  next bindings bump.
- Apply the §8 corrections to `Exit_Refresh_Coordination.md`.
- `Open_Follow_Ups.md` entry for anything deferred.

## 5. Tests

Extract the auto-refresh eligibility filter (vtxos × exiting ids ×
being-refreshed ids × fee window × signet lifespan cap) into a pure function
and unit-test it — today the logic is embedded in the service and untested.
Test the union logic of `vtxoIdsBeingRefreshed` with fixture transactions.

Done 2026-09-21: `RefreshExclusion` covers the **exclusion** half (exiting ×
being-refreshed × valve), 9 tests. Still untested, deliberately deferred:

- the **fee window × signet lifespan cap** half — `findVTXOsForAutoRefresh`
  remains embedded in `VTXORefreshService`. Not touched by this work, so no
  new risk, but the extraction the section asked for is only half done.
- the **union logic** of `vtxoIdsBeingRefreshed()` — it reads
  `WalletManager.transactions` and the FFI, so testing it needs a seam that
  doesn't exist yet. Its two halves are individually simple; the untested
  part is the plumbing, which the §6 gate exercises instead.

## 6. On-device verification (definition of done)

Run on the iPhone against the signet wallet. No log reading required — every
check below is visible in the UI.

### Precondition (get this wrong and the run proves nothing)

The balance card must be showing the orange **"Refresh now"** with a non-zero
amount. That means `getVtxosToRefresh()` is actually returning something. If
it shows a countdown ("Refresh in …") there is nothing to schedule and every
step below passes trivially.

Signet VTXOs expire in ~1 day, so either use one that has aged into the
window or fund a fresh one and come back near its expiry.

### Step 1 — Parsing gate. Do this first.

The only check not visible as behaviour, and the one failure mode the 273
green unit tests cannot see.

Tap "Refresh now", then open the new pending refresh row in Activity →
technical details (`TransactionTechnicalDetailsView` already shows all three
fields):

| Field | Must read |
|-------|-----------|
| Category | `refresh` |
| Subsystem name | `bark.round` |
| Subsystem kind | `refresh` |

`MovementCategory` returns `.refresh` **only** for
`subsystemName == "bark.round"` *and* `subsystemKind == "refresh"`;
anything else maps to `.unknown`. Since `hasActiveRefresh`,
`vtxoIdsBeingRefreshed()` and Guard C all key on `.refresh`, a mismatch
means **the whole signal is permanently empty and Guard C is inert** while
every unit test still passes. If this fails, stop — the fix is in
`MovementCategory`'s mapping, not in anything this doc built.

### Step 2 — The card flips (read-your-own-writes)

From the same tap: the modal shows **"Refresh started"** (not "Already
refreshing"), and the balance card goes orange → blue **"Refreshing"**
promptly — while the sheet is still up or immediately on dismiss, not
minutes later and not only after a pull-to-refresh.

Late or missing flip means the post-write refetch isn't reaching the readers
(§3.2).

### Step 3 — No duplicate schedule (Guard C)

While that refresh is still pending, force another check: **kill the app and
cold-relaunch it.**

Background → foreground does *not* work — the immediate check runs from
`performInitialization()` on launch only (see §1 cadence). There is no
foreground trigger and no debug button.

Pass: Activity gains **no** second pending refresh row, and the card stays
on "Refreshing".

### Step 4 — Raced tap (optional)

Cold-launch and tap "Refresh now" inside the launch check's network window
(a few seconds) → modal reads **"Already refreshing"**. Confirms the
`ManualRefreshOutcome` plumbing. Fiddly to time by hand; treat as a bonus
rather than a gate.

### Not covered here

The `unusable_inputs` → `.alreadyIssuedByServer` path needs the server to
reject an already-issued participation, which can't be provoked reliably from
the app. Left to field observation.

## 7. Constraint for Background Execution Phase 2

`BackgroundTaskCoordinator` documents "delegated refresh kickoff" as intended
`cash.arke.refresh` short-pass scope, but `VTXORefreshService` is effectively
foreground-only: it starts once per launch and then relies on a main-run-loop
`Timer` that doesn't fire while suspended (§1 cadence). A background pass
that calls `refreshVtxosDelegated` directly would get **neither** Guard C nor
the `isChecking` gate, adding a sixth writer that races the launch/hourly
check — and background is where a stale `transactions` read is most likely,
since no view is driving `loadData()`.

When Phase 2 lands (`Background_Execution` plan), route it through
`VTXORefreshService.refreshManually()` rather than the wallet API, and make
sure `refreshAfterVTXOChange()` has run before the exclusion is computed.
`refreshManually()` doesn't require `isRunning`, so it is safe to call while
the service is stopped.

*2026-12-12:* since bark 0.9.1 schedules every refresh itself at the end of
`sync` (`Features/Refresh_Pass_Retirement.md`), a background pass needs no
refresh writer of its own; the constraint above still holds for anything
that would call `refreshVtxosDelegated` directly.

## 8. Corrections owed to Exit_Refresh_Coordination.md

1. **`cancelPendingRound` is not a remedy for pending delegated rounds**
   (F8) — the open force-move pre-flight item prescribes cancel-and-proceed;
   for delegated refreshes that path errors. Redesign: wait/warn instead.
2. **Daemon behavior** (F6): interactive first-attempt joins, not
   `maybe_schedule_maintenance_refresh_delegated` (facts table entry 1 is
   right, entry 6's delegated-scheduling attribution to the daemon is not,
   at our release).
3. **No re-delegation at bark-0.7.1** (F9): stale pending states from
   replaced duplicates don't self-heal — strengthens the amplifier analysis
   of the 2026-07-11 incident.

## 9. `unusable_inputs` is not "already issued" — classifier + back-off (2026-10-11)

**Status: PLAN written 2026-10-11, built the same session; Train 1 Tier 0
divergence cluster, defects 1 and 3.** Adversarial pass and device check
recorded in `Open_Follow_Ups.md`.

### What was wrong

The 2026-09-21 fix above mapped every `unusable_inputs` rejection to
"already issued into a round" (`isAlreadyIssuedRejection`). The 2026-10-09
mainnet field log (Tier 0 "Wallet state diverged from the server") shows the
label firing with 0 pending rounds and 0 pending round inputs read one
second earlier: the wallet's three VTXOs had been spent into a round the
wallet never heard about, and the app retried them on every launch,
foreground return, hourly tick and tap, each attempt adding one Failed
refresh movement. (The log's "orphaned local row" per attempt was an
artefact: the notification path ran the orphan check against a one-element
list — fixed 2026-10-12, no orphan rows existed.)

### Claims this plan rests on

| # | Claim | Label | Where |
|---|-------|-------|-------|
| C1 | At `server-0.7.1` the delegated-refresh handler tags `unusable_inputs` whenever `check_spendable(chain_tip)` fails for any input; that check rejects **exited**, **non-spendable state** (spent, including spent into an issued round) and **banned** VTXOs. It does not check expiry. The text is identical for every cause. | verified (read) | `server/src/round/mod.rs:1962-1972`, `server/src/database/model.rs:179-242` |
| C2 | The `UnusableInputs` `Display` prints `unusable inputs: [txid:vout,…]`, and the gRPC status message is the `{:#}` chain, so the offending ids are inside the message text as well as in the `identifiers` metadata. | verified (read) | `server/src/error.rs:103-114`, `server/src/rpcserver/mod.rs:87-103` |
| C3 | The bindings expose `Bark.Error` as a single `.Inner(message:)` whose `errorDescription` is `String(reflecting:)`; no typed variant, no metadata. | verified (read at `v0.25.0+bark-0.7.1`) | `Bark.swift:7675-7691` |
| C4 | The message the app receives contains the inner chain, not just the outer context — the classifier matched "unusable inputs" in the field. Whether the ids survive into it follows from C2 + this. | derived (field log + C2); confirm with the FFI log line this change adds | field log 2026-10-09 line 301 vs 309 |
| C5 | Guard C removes known in-flight ids before the call, so a true "already issued" rejection can only come from the race where the server issued the round between our read and the call. **Corrected in review:** false for expired VTXOs, which the valve submits anyway — hence the before/after rule in design item 2. | derived, corrected | §3, `RefreshExclusion.swift:60-63` |
| C6 | Both app paths already refetch (`refreshAfterVTXOChange`) before classifying, so a post-error `vtxoIdsBeingRefreshed()` read sees the issued round's locked inputs (F3). | verified (read) | `VTXORefreshService.swift:306,537`; F3 |

### Design

1. **Rename, same match.** `isUnusableInputsRejection` says only what the
   server said: one or more inputs are unusable. The reason is classified
   app-side.
2. **Classify after the refetch** (`RefreshRejection.classify`): requested
   ids that are in `vtxoIdsBeingRefreshed()` *after* the refetch but were
   **not** in it before the call → in flight, record nothing (Guard C drops
   those ids on the next check and the rest retry naturally). Ids that
   were already in the set before the call do not count — Guard C's valve
   submits expired VTXOs despite a Pending entry, and a rejection then
   means the entry is stale (F9), not that a refresh runs; counting it
   would restart the per-launch loop (adversarial pass finding F1,
   2026-10-11). Otherwise → rejected. If the server message names ids (C2),
   back off exactly those (`precise`); if none parse, back off the whole
   batch (`fromBatch`).
3. **Back-off** (`RefreshRejectionBackoff`): per-id entries with a 24 h
   TTL, persisted device-locally in `UserDefaults`
   (`com.arke.refresh.rejectedInputs`), pruned on every auto check to the
   current spendable set. Both service paths skip backed-off ids. A
   `fromBatch` entry is ignored for a VTXO inside the Guard C expiry valve
   (0 < blocks-to-expiry ≤ 144): the server may have named a sibling, and
   a near-expiry renewal must not wait a day on a guess. A `precise` entry
   has no valve — the server named this id. The TTL exists so a wrong
   verdict (e.g. `pendingRoundInputVtxos()` threw and the fail-open empty
   set hid a genuine in-flight round whose round later failed) costs one
   Failed row per day, not a stuck VTXO.
4. **Manual path** returns `.rejectedByServer` both on a fresh rejection
   and when every candidate is already backed off; the modal shows an
   honest failure ("Can't refresh from this device", recovery-phrase hint,
   contact support first, no retry for 24 h) instead of "Already
   refreshing". It never claims funds are lost — the app cannot tell a
   sweep from a divergence.
5. **Logging**: one warning per rejected attempt with the server message
   (public), one info per skipped batch; the FFI line prints
   `localizedDescription` (public) instead of `Error Domain=Bark.Error Code=0`.
6. **Wipe**: the key is cleared in `clearUserDefaults()` and listed in
   `SharedStateWipeCoverage` as `.deviceLocal`.
7. Not in scope, filed: the balance card still says "Refresh now" for
   backed-off VTXOs (cluster defect 2 consumes
   `VTXORefreshService.recentlyRejectedVtxoIds`); orphan-row pruning
   (defect 4 — closed 2026-10-12 as a log artefact, nothing to prune); the
   162 sibling FFI log lines (Tier 4 typed errors).

### Sweep of sibling sites

| Site | Status |
|---|---|
| `VTXORefreshService.checkAndRefreshVTXOs` (launch, hourly, foreground, debug trigger) | covered |
| `VTXORefreshService.refreshManually` (balance card modal) | covered |
| `VTXOListView` ×2, `VTXODeveloperActionsView`, `DataView_iOS.maintenanceDelegated()` | exempt — debug power tools, outside Guard C by design (§3.2); they remain the manual escape hatch inside the 24 h |
| `BalanceRefreshStatusViewModel.loadData` (card list + CTA) | covered after review (finding F2: a partial batch would have reported success) — excludes `recentlyRejectedVtxoIds`; the card's own honest state is still defect 2 |
| `BarkWalletFFI+VTXO.swift` other `\(error)` log lines (and ~150 in sibling FFI files) | exempt — Tier 4 typed-errors item |

## 10. The balance card's own state for refused VTXOs (2026-10-11)

**Status: PLAN written 2026-10-11, built the same session; Train 1 Tier 0
divergence cluster, defect 2.** Adversarial pass recorded in
`Open_Follow_Ups.md`.

### What was wrong

After §9 the card excluded backed-off VTXOs from its candidates and drew no
CTA for them, but it had nothing to say instead. A refused VTXO is still in
`activeVTXOs`, its ppm-free height is in the past, so `statusMessage` fell
through to the empty string and the compact card read **"No refresh
needed"** under a balance the user cannot spend. The only honest copy was
the modal's `.refused` screen, reachable only on the one tap per day that
hit the server.

### Claims this plan rests on

| # | Claim | Label | Where |
|---|-------|-------|-------|
| D1 | bark refuses to build a refresh whose input total is under `VTXO_DUST` (= `P2TR_DUST` = 330 sats) **before** `join_delegated_round`, so no Pending movement is written; the fee-adjusted output must also clear dust. | verified (read at `bark-0.7.1`) | `bark/src/lib.rs` `inner_build_refresh_participation` (`ensure!(total_amount >= VTXO_DUST …)`, `validate_and_subtract_fee_min_dust`); `lib/src/vtxo/mod.rs:106-108`; `bitcoin-ext/src/lib.rs:34-37` |
| D2 | The server independently rejects any round output under `P2TR_DUST` ("vtxo amount must be at least …"). | verified (read at `server-0.7.1`) | `server/src/round/mod.rs:204-205` |
| D3 | The app's existing 330 floor is applied on the auto path only (`checkAndRefreshVTXOs`); `refreshManually` has no floor and would hand a sub-dust set to bark, which fails with the D1 error text as "Refresh Failed". | verified (read) | `VTXORefreshService.swift:354`, `:579-662` |
| D4 | `RefreshRejectionBackoff.activeIds(now:)` ignores the near-expiry valve, `filter`/`shouldSkip` honour it: the card's exclusion set was a superset of what the service skips (a `fromBatch` entry inside the 144-block valve). | verified (read) | `RefreshRejection.swift:142-166` |
| D5 | Both service paths call `refreshAfterVTXOChange()` (which bumps `transactionVersion`, the card's reload signal) **before** `handleUnusableInputs` records the rejection, so the card reloads once too early and still shows "Refresh now" until the next unrelated reload. | verified (read) | `VTXORefreshService.swift:377-396`, `:634-647`; `WalletManager+Refresh.swift:99-121` |
| D6 | Only the compact card is live on iOS; the full `BalanceRefreshStatusContainer` is commented out there and used by the parked desktop view. The compact row is tap-anywhere into the modal with no state gating. | verified (read) | `BalanceView_iOS.swift:56-62`, `:132-140`; `BalanceRefreshStatusCompact.swift:48-55`; `ArkeDesktop/Views/Balance/BalanceView.swift:89` |
| D7 | bark 0.7.1's `Balance` has no needs-refresh bucket, so refused VTXOs count as spendable in the headline number. | carried from Open_Follow_Ups (read there, not re-verified here) | Tier 0 divergence entry |
| D8 | (found while building) The view model dropped every id in `vtxoIdsBeingRefreshed()` unconditionally, while the service's `RefreshExclusion.filter` lets near-expiry and expired VTXOs through its valve. A VTXO with a stale Pending entry past expiry — the §9 F1 scenario — was a candidate for the service but absent from the card: not listed, not held back, so the card read "No refresh needed". | verified (read) | old `BalanceRefreshStatusViewModel.swift:127-131` vs `RefreshExclusion.swift` |

### Design

1. **One decision, pure and tested.** `BalanceRefreshCardState.resolve(…)`
   (Shared, `nonisolated`) turns the view model's inputs into one of
   `refreshing` / `refreshNow` / `refused` / `tooSmall` / `countdown` /
   `idle`. Precedence: refreshing first; then a submittable set at or above
   the floor (`refreshNow`); then held-back VTXOs with nothing submittable
   (`refused`); then a submittable set under the floor (`tooSmall`); then
   the countdown; then idle. Only `refreshNow` shows a CTA. The held-back
   amount travels alongside whatever state wins, so the full card can show
   a "Held back" row in the mixed case; the compact card shows the primary
   state only.
2. **Card and service agree (D4, D8).** `RefreshRejectionBackoff` gains an
   id-based `shouldSkip`; the `Vtxo` overload delegates to it. The service
   exposes `heldBackVtxoIds(among:currentBlockHeight:)` (height-aware)
   instead of `recentlyRejectedVtxoIds`, and the view model uses it.
   Likewise `RefreshExclusion.isExcluded(id:expiryHeight:…)` is the
   id-based form of `filter`, and the view model applies it in place of its
   own unconditional in-flight exclusion, so Guard B, Guard C with its
   valve, and the back-off run in the same order on both sides. The
   `BalanceRefreshTag` pill (same view model, `hasVtxosToRefresh`) now hides
   in the refused and too-small states, since both mean a tap could not
   schedule anything.
3. **Floor in one place (D1–D3).** `RefreshExclusion.minimumRefreshAmountSats
   = 330`, documented as bark's `VTXO_DUST`; the auto path reads it, the
   manual path checks it after the back-off filter and returns a new
   `ManualRefreshOutcome.belowMinimum(totalSats:)`, which the modal shows
   as a no-change screen naming the amount and the floor (the Tier 3 "warn
   when total under 330" copy). The modal form disables Start when the
   candidate total is under the floor. The floor is on the input total, as
   today; bark additionally requires total − fee ≥ dust, which the app does
   not pre-check (a fee-adjusted miss still fails cleanly before any write,
   per D1).
4. **Reload after the verdict (D5).** `WalletManager.refreshStatusVersion`
   is bumped by the service after a verdict is recorded or pruned; both
   containers reload on it, alongside `transactionVersion`.
5. **Copy.** Card status "Can't refresh from this device" (same string as
   the modal). Full card adds one explanatory line and a "Held back" amount
   row; it never says expired or lost. The ArkéUI package copies the Shared
   value verbatim with `bundle: .module`. Compact card: status text plus a
   labelled "Held back" + amount pair on the right, the same shape as its
   "Next round" pair, so the number cannot be read as a fee or a balance
   (Christoph, 2026-10-11; the status text may wrap, the pair keeps its
   width). Colour scheme: the countdown grey with a warning icon, not red;
   the whole component — both containers and the `BalanceRefreshTag` pill,
   including the pre-existing "Refresh now" state — now uses the palette
   `Arke.orange` instead of the system orange (Christoph, 2026-10-11).
6. **Tap on the refused row (D6)** opens the modal as before; the modal
   itself starts on its `.refused` screen when its own load finds no
   candidates but held-back VTXOs, so no new plumbing through the
   containers. Below the floor it stays on the form with Start disabled and
   the too-small note.
7. **Out of scope.** The headline balance is untouched (D7; DECIDED
   2026-10-11, row only). The X-Ray "Refresh all" is a developer force
   path. Desktop gets the data change for free, no desktop build.

### Sweep of sibling sites

| Site | Status |
|---|---|
| `BalanceRefreshStatusContainer` (desktop, iOS commented out) | covered — same view model, new state rendering in ArkéUI |
| `BalanceRefreshStatusContainerCompact` + `BalanceRefreshStatusCompact` (iOS, live) | covered |
| `RefreshModalView` / `RefreshModalFormView` | covered — refused start state, too-small note, `belowMinimum` outcome |
| `VTXORefreshService.checkAndRefreshVTXOs` 330 literal | covered — reads the shared constant |
| `VTXORefreshService.refreshManually` | covered — floor added, version bump after verdict |
| `VTXOListView` ×2, `VTXODeveloperActionsView`, `DataView_iOS.maintenanceDelegated()` | exempt — debug power tools (§9 sweep) |
| `WalletManager.recentlyRejectedVtxoIds` | replaced by the height-aware accessor; no other callers |

### Review (adversarial pass, 2026-10-11)

Two CONFIRMED findings, both fixed in-session, both class 2:

1. **A sub-floor sibling masked the refusal.** `resolve` returned
   `.tooSmall` whenever any candidate existed under the floor, before
   considering `.refused`. bark lists dust VTXOs alongside must-refresh
   ones (`ShouldRefreshIfMustRefresh`, `bark/src/lib.rs:2314-2322`; dust is
   a should-refresh reason, `vtxo/selection/mod.rs:474-477`), so the refused
   wallet commonly carries a 200-sat sibling, and the row would have read
   "Too small to refresh" over 19,995 refused sats. Now `.refused` wins
   whenever nothing can be scheduled and anything is held back; test
   `dustSiblingDoesNotMaskRefused`.
2. **Modal and card could contradict each other.** The modal's auto-switch
   to its refused screen ignored `hasActiveRefresh`; after refreshing the
   submittable part of a mixed set, a tap on the "Refreshing" row opened
   "Can't refresh … won't retry for 24 hours". The modal now switches only
   when the shared resolver says `.refused`.

PLAUSIBLE, handled: the three `330` literals in the debug views
(`VTXOListView_iOS`, `DataView_iOS`, desktop `VTXODetailView`) now read the
shared constant; the valve-blind `activeIds(now:)` was dead and is removed
with its two test expectations.

PLAUSIBLE, accepted with reasons: (a) a verdict's **passive TTL expiry** is
not signalled — the card re-evaluates on every reload and the hourly /
foreground check prunes expired entries and bumps the version, and the
prune sits after the "missing arkInfo / height" early return, so a card
that is stale in that window says "Can't refresh" while a tap would work;
the tap opens the modal, whose own load re-evaluates live, so it
self-heals on the only path that matters. (b) **Mixed case on the compact
card**: `.refreshNow` wins and the held-back amount is passed but not
rendered on the one-line row (the full card shows a "Held back" row). The
refusal becomes visible once the submittable part completes. DECIDED
2026-10-11 (Christoph): leave it to the full card; no second line on the
compact row.

Not verified by the pass or here: device rendering of the refused row and
the modal `.task` timing; whether the mainnet wallet's `getVtxosToRefresh`
returns a dust sibling; the full mobile suite (run after this review);
desktop build (parked).
