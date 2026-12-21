# Bark Bindings — Unadopted API

Record of capability that exists in the bark FFI bindings but is not yet
adopted by the app, with the feature implications of each item. Serves as
roadmap inspiration: when looking for the next feature, check here first —
some features are one protocol method away.

**Baseline:** bark-ffi-bindings **v0.30.1** (bark **v0.9.3**), tag
`v0.30.1+bark-0.9.3` (tag object `fa74cf6`, commit `00c5aa7`), pinned as
an exact revision in the project from the 2026-12-18 bump
(`Migrations/Bark-0.30.0-to-0.30.1/`). `bark-ffi` lives in the bark
repository (`ffi/`), pinned by bark tag commit `cc63468`; uniffi 0.31.2
unchanged. v0.30.1 changed nothing in the generated Swift: bark 0.9.3 is
a hotpatch for the standalone `bark`/`barkd` binaries' rustls provider
panic, which the XCFramework never had. The v0.30.0 bump (2026-12-17)
turned two return types into typed enums, added three `Config` fields and
six `ArkInfo` fields and one optional `BoardFundingInfo` field, see "New
in v0.30.0". The v0.29.0 bump
(2026-12-11) removed one `Config` field and added one, removed two
`WalletProtocol` methods and added two, and added one `OnchainBalance`
field. The v0.28.0 bump
(2026-11-20) rebuilt the binary with one required `Config` field and a
re-shaped `BoardFundingInfo`; the v0.27.0 bump (2026-11-18) was additive. The v0.26.0 comparison against
`Shared/Data/BarkWalletProtocol.swift` and actual `BarkWalletFFI` usage
(2026-10-25) remains the basis for everything below it; v0.26.1
(2026-10-27) had changed nothing in the generated Swift.

**Maintenance:** on every bindings bump, diff the new `WalletProtocol` in the
package checkout against the previous version (the DerivedData checkout at
`SourcePackages/checkouts/bark-ffi-bindings` has the full git history — diff
the release commits) and add new methods here. When an item is adopted, move
it to the Adopted-since list at the bottom with the date. Sibling doc:
`Bark_Bindings_Feedback.md` (things bark should change; this doc is things
*we* haven't used yet).

---

## New in v0.30.0 (bark v0.9.2)

Theme: typed results and the server's limits. Diffed between the two
tags' generated `Bark.swift` on 2026-12-17
(`Migrations/Bark-0.29.0-to-0.30.0/`). Adopted in the same bump, type
level only: `maintenanceRefresh() -> MaintenanceRefresh?` on the protocol
(no policy caller), the three `Config` schedule knobs passed as `nil`
(DECIDED 2026-12-17). Everything else below is unadopted.

### `Config.vtxoRefreshScheduleMargin` / `vtxoRefreshParticipationDelta` / `vtxoRefreshScheduleGrace`

The planner knobs the 0.29 entry listed as not exposed. `nil` = 72 / 144 /
24 blocks on mainnet, 12 / 6 / 12 elsewhere. The app passes `nil`; the
0.29 migration verified the planner against those defaults. Feature
implication: none wanted; a non-default would re-open the step 2
premises (`Features/Refresh_Pass_Retirement.md`).

### `ArkInfo.maxRoundAmountSats` / `maxRoundParticipationInputs` / `maxOffboardInputs` / `mailboxPubkey` / `tosLink`

The server's limits (zero on the round amount means the operation is
disabled) and its terms link. Not mapped onto `ArkInfoModel`.
`maxBoardAmountSats` left this list on 2026-12-21: mapped as
`ArkInfoModel.maxBoardAmount`, read by `BoardAmountLimits` for the boarding
form and shown in X-Ray. Tier 4 note that `tosLink` is the server's terms,
not Arké's. The round caps would
only matter for X-Ray or a multi-input round request the app does not
build.

### `RoundStatus` from `refreshVtxos(vtxoIds:)`

`confirmed(fundingTxid)`, `unconfirmed(fundingTxid)`, `pending`,
`failed(error)`, `canceled`, instead of a debug string; a failed or
canceled round throws. The app has no live caller of `refreshVtxos`
(only commented-out code in `BarkWalletFFI+VTXO`). Feature implication:
an X-Ray "refresh now, interactively" action could report the round's
end state. Not adopted.

### `BoardFundingInfo.session: BoardCosignSession?`

The server's board cosign session (`ephemeralServerPubkey`,
`serverPubNonce`) the funding script commits to. Fixes `boardPsbt`
refusing a PSBT for an address from `boardFundingAddress` in 0.9.1. New
contract: call `boardPsbt` soon after the address, broadcast the funding
transaction only after it returns, one cosign per session, a changed
funding transaction needs a new address. Same payjoin-receive implication
as before; not adopted.

### Not exposed by the FFI, exists in bark 0.9.2

- HTLCs between two users: `Wallet::create_htlc`, `claim_htlc`,
  `htlc_preimage`, the `bark.htlc` movement subsystem (`send` / `receive`,
  pending until settled). `MovementCategory` maps the subsystem to
  `.unknown`. No feature target.
- `FlushReport` (ask 28) and a dust floor in the planner (ask 27): still
  not delivered.
- `metadata.destination_vtxos` on arkoor sends: unchanged from 0.9.1.

## New in v0.29.0 (bark v0.9.1)

Theme: bark schedules its own refreshes; the daemon reconnects. Diffed
between the two tags' generated `Bark.swift` on 2026-12-11
(`Migrations/Bark-0.28.0-to-0.29.0/`). Adopted in the same bump:
`Config.autoRefreshStrategy` (set to `.delegated`, DECIDED 2026-12-11),
`reconnectServer()` (replaces the removed `refreshServer()`),
`wakeDaemon()` (foreground return). Removed upstream: `maintenanceDelegated()`
(the strategy decides), `Config.serverAccessToken` (the server stopped
enforcing tokens).

### `AutoRefreshStrategy.disabled`

The third strategy: nothing refreshes early, the scheduled delegated
refresh runs at its height. Feature implication: none for Arké; the app
runs `.delegated`. Not adopted.

### `maintenanceRefresh()` under `.delegated`

Still `String?` at 0.29, the round state id of the submitted delegated
refresh instead of a round status. Feature implication: a debug action
that could show which round state a maintenance pass created. On the
protocol since before; no caller on the policy path. **Typed since
v0.30.0** (`MaintenanceRefresh?`, see above).

### Not exposed by the FFI, exists in bark 0.9.1

- ~~The three schedule knobs `vtxo_refresh_schedule_margin` (72 / 12),
  `vtxo_refresh_participation_delta` (144 / 6) and
  `vtxo_refresh_schedule_grace` (24 / 12), mainnet / other; defaults apply.~~
  Exposed in v0.30.0 (see above).
- `FlushReport` (`stale`, `unrefreshable`, `rounds_disabled`, `excluded`,
  `failed`) and `RefreshManager::reports`: feedback ask 28.
- ~~`ArkInfo.max_round_participation_inputs`, `max_round_amount`,
  `max_board_amount`: the planner caps come from these; the Swift
  `ArkInfo` is unchanged.~~ Exposed in v0.30.0 (see above).
- `metadata.destination_vtxos` on arkoor send movements (#2907): the ids a
  send creates for the receiver, which would let a sender name the
  payment to a receiver-side service. Not in `Movement`.
- `Wallet::run_refresh_manager` / `flush_refresh_schedule` /
  `shutdown_refresh_manager`: the daemon drives these; a host without the
  daemon would need them.

## New in v0.28.0 (bark v0.9.0)

Theme: recovery that resumes, boards with a chosen expiry. Diffed between
the two tags' generated `Bark.swift` on 2026-11-20
(`Migrations/Bark-0.27.0-to-0.28.0/`). Adopted in the same bump:
`Config.boardLifetime` (set to `UInt16.max`, DECIDED 2026-11-20),
`RecoveryStatus.inProgress`, `RecoveryReport.notFound` / `.abandoned`.

### `pendingRecovery() -> RecoveryReport?`

The live report of a recovery from seed still in progress, or nil once it
is done or if none ran. Its `failed` ids are the ones still locked and
retried by every sync. Feature implication: the import screen (or a
Settings row) could show "n VTXOs still being recovered" instead of a
balance that grows silently over the next syncs; the Tier 4 follow-up for
the lost `foreign` retry pass would poll this for nil. Not adopted.

### `syncPendingRecovery()`

Drives the in-progress recovery on demand until it is done or parks again;
`sync` already does this. Feature implication: a "Retry recovery now"
action. Not adopted.

### `boardAmount(… expiryHeight:)` / `boardAll(… expiryHeight:)` / `boardFundingAddress(expiryHeight:)`

Per-board expiry height, defaulting to `Config.boardLifetime` from the tip
and capped at the server's VTXO lifetime; too-short or too-long expiries
are refused up front. Feature implication: a short-lived board for funds
meant to move on within days. The app passes nothing (defaults apply).

### `boardPsbt(psbtBase64:funding: BoardFundingInfo)` / `legacyBoardFundingAddress(keypairIndex:expiryHeight:)`

External funding now round-trips an opaque `BoardFundingInfo` (`address`,
`expiryHeight`, `userPubkey`) instead of a keypair index; the legacy
builder rebuilds one for addresses handed out before the bump. Same
payjoin-receive implication as the 0.23 entry below. Not adopted.

### `ArkInfo.maxRoundParticipationOutputs`

Server cap on outputs per round participation (inputs are capped at 1000
server-side, a refresh takes the 1000 soonest-expiring). Not mapped onto
`ArkInfoModel`; relevant only if the app ever builds a multi-output round
request.

### `CpfpParams` RBF fields (`replacedFeeSats`, `replacedFeeRateSatPerVb`, `incrementalRelayFeeSatPerVb`, `parentInMempool`)

Only for a `CustomOnchainWalletCallbacks` implementation; the app uses
bark's built-in BDK wallet. Recorded so a future custom-wallet attempt
knows the RBF contract.

## New in v0.27.0 (bark v0.8.1)

Theme: exits that can be prepared ahead of time. Diffed between the two
tags' generated `Bark.swift` on 2026-11-17 (`Migrations/Bark-0.26.1-to-0.27.0/`).

### `presignEmergencyExit(vtxoIds:feeRateSatPerVb:) -> PresignedExits`

Signs, without broadcasting or reserving funds, a CPFP child for every exit
transaction that still needs broadcasting, for as long as confirmed onchain
funds last. Returns a wave-by-wave broadcast plan (`PresignedWave`,
`PresignedExitPackage`, `PresignedExitChild`, `PresignedExitStatus`
fully/partially/unsigned, `ExitFeeInfo`, `ExitTransactionInfo`); exits
already in the mempool are listed in the first wave. Self-contained, so it
can be executed later from cold storage or by a third party. Feature
implication: an exportable "emergency exit kit" alongside the backup, and
a pre-flight for `Exit_Cost_Estimate.md`. Not adopted.

### `remainingExitTransactions(vtxoIds:) -> RemainingExitTransactions`

Read-only list of every exit transaction of the given VTXOs not yet
confirmed onchain: per VTXO the txids in broadcast order, plus each
transaction once with parents before children. Nothing signed, onchain
wallet untouched. Feature implication: the exit progress views could show
"n of m transactions still to confirm" without our own snapshot
(`PersistentExitCache`). Not adopted.

### `bolt11Invoice(… expirySecs:)` / `bolt11InvoiceForAddress(… expirySecs:)`

Optional invoice expiry, capped at the server's `invoice_expiry`; the
default is unchanged. `BarkWalletFFI.getLightningInvoice` passes nothing.
Feature implication: shorter-lived invoices for the receive sheet, if ever
wanted.

## New in v0.26.0 (bark v0.8.0)

Theme: "tell the client what happened" — movement ids from sends, which
ids a claim contains, a terminal exit state with a cause, a balance split
that stops counting expired VTXOs as spendable, and one parser plus one
sender for every payment string. Full diff, repo impact and the two-track
plan in `Migrations/Bark-0.25.0-to-0.26.0/`. Adopted at the bump (Track A,
2026-10-25): the `Balance` fields (data only), the `OffboardResult` /
`sendArkoorPayment` return values (logged only), `vtxoSwept` (folded into
cancelled), `OnchainWallet.initialScan` after import, the logger's
`redactMessages:` flag. Everything below is **unadopted**; the backlog
entry each serves is named.

### `ExitClaimTransaction.vtxoIds` / `skippedVtxoIds` — which ids the claim PSBT contains

Our own ask 19. `ExitClaimSequence.run` still links the *requested* ids
(`recordClaim`). Backlog: Tier 4 "0.26 Track B — claim link".

### Movement ids: `sendArkoorPayment -> UInt32`, `OffboardResult.movementId`, `LightningSend.movementId`

Our own ask 3. Today the app matches a sent payment to its movement by
destination, amount and time (`PendingPaymentMetadata`). Backlog: Tier 4
"0.26 Track B — movement ids".

### `pay*(… retryForSecs: UInt64?)` and `sendPayment(… retryForSecs:)`

`nil` leaves the retry window to the server, `0` is a single attempt,
anything else is capped at the server maximum. The class defaults to `nil`,
so the protocol does not mirror it yet. Backlog: Tier 4 "0.26 Track B —
protocol mirroring".

### `parsePaymentRequest(payment:) -> PaymentRequest`, `sendPayment(method:…) -> PaymentResult`, `estimatePaymentFee(method:amountSats:)`

One parser for BIP 321, `lightning:` URIs, BOLT11/12, Lightning addresses,
LNURL, Ark and bitcoin addresses, hex scripts; per-option `errors` and
`requiresAmount`; checking an Ark address needs a server connection. Could
replace `AddressValidator.parsePaymentRequest` and the send flow's
branching. Backlog: Tier 4 "0.26 Track B — proposals".

### `balanceSummary() -> BalanceSummary`

`spendableSats`, `needsRefreshSats`, `pendingSats`, `totalSats` — the four
numbers the app now computes itself in `ArkBalanceResponse`. Adopting it
would delete the two parallel total computations. Same backlog entry.

### `bip321Uri(options:) -> Bip321Uri`

One receive QR combining Ark address, BOLT11 invoice and onchain address.
Same backlog entry.

### `debugInfo() -> DebugInfo`

Network, mailbox id, VTXO xpub — what Second asks for in a support thread
(the mailbox id is already in X-Ray). Same backlog entry.

### `listLiveExits` / `listFinishedExits` / `listAllExits(includeHistory:includeTransactions:)`

Our own ask 12. Finished exits are enumerable; `getExitVtxos()` stays live
only across launches (it drops finished exits at load, not mid-session).
`PersistentExitCache` becomes a display cache once the completed-exits
section reads `listFinishedExits`. Backlog: Tier 4 "0.26 Track B —
protocol mirroring".

### `walletExists(datadir:)`, `readDatadirInfo(datadir:)` (global)

Our own ask 6. Read-only, no side effects; `walletExists` **throws** on an
unreadable database so a corrupt wallet is never mistaken for an absent
one — the error path needs a design before it replaces the file probes
(Launch_Sequence_Contract rule 3). Same backlog entry.

### `decodeBolt11Invoice(invoice:) -> Bolt11InvoiceDetails` (global)

Decode only; no network or expiry check. Invoice preview before paying.
Backlog: "0.26 Track B — proposals".

### `ExitTransactionStatus.transactions: [ExitTransactionPackage]`

Exit tx and its CPFP child with origin and fee rate, when
`includeTransactions` is set. The app reads `transactionCount` and the
`.processing` payload; the cache reconstructs statuses with `[]`. No
backlog entry; revisit with the exit detail view.

### `clearLogger()` (global)

Turns bark logging off; `setLogger` now replaces instead of throwing. Not
needed: the app attaches once per process.

### Deliberately not used: `estimateEmergencyExitFee … feeMargin:` default, `fundable`

`feeMargin: nil` means bark's 1.2; `fundable` is deprecated upstream and
must not be read. The Tier 1 Exits entry owns the adoption.

## New in v0.25.0 (bark v0.7.1)

Theme: "stop guessing" — three signatures changed, nothing was added. Full
diff and repo impact in `Migrations/Bark-0.24.0-to-0.25.0/`. All three
changes were adopted at the bump (see Adopted-since); **nothing from this
release is unadopted.** For the record, the one knob we deliberately don't
use:

### `drainExits(… drainAll: true …)` — sweep every claimable exit

The app always passes an explicit id list with `drainAll: false`
(`ExitClaimSequence`, pinned by `ExitClaimSequenceTests`). A sweep would let
bark choose the set, and `ExitClaimTransaction` still doesn't report which
ids ended up in the PSBT, so we'd lose the claim-tx ↔ VTXO link that
`recordClaim` persists. Not a feature target; recorded so nobody "adopts"
it as a simplification.

## New in v0.24.0 (bark v0.7.1)

Theme: the VTXO key gap limit became configurable (hardcoded 50 →
`Config.vtxoKeyGapLimit`, default 250). Full diff and repo impact in
`Migrations/Bark-0.23.0-to-0.24.0/`. Adopted immediately: the
`recoverVtxos(vtxoIds:gapLimit:)` override (widened `foreign`-ids retry in
the import recovery path, 2026-09-17 — see Adopted-since). Unadopted:

### `importVtxos(encodedVtxos:args:) -> [String]` — batch VTXO import

Imports several VTXOs under a single key scan and a single write (not just a
loop over `importVtxo`). Returns the ids now held — stored by this call or
already present — so a failed batch is retryable. One failure discards the
whole batch unless `args.allowPartial`. No adoption target exists:
`WalletManager.importVtxo` currently has zero callers. Adopt when a
multi-VTXO import feature appears (e.g. mailbox batch receive); the
kept-ids return plus `allowPartial: true` is the natural retry contract.

### `ImportVtxoArgs` knobs on `importVtxo` (all fields defaulted)

`gapLimit: UInt32?` (per-call override of the configured scan limit),
`skipStatusCheck: Bool` (skip the per-VTXO server state check — faster but
can leave spent VTXOs marked spendable), `allowPartial: Bool` (batch-only,
see above). The app's `importVtxo` wrapper passes none of these; mirror them
onto `BarkWalletProtocol` when the first real caller needs a non-default.

### `defaultVtxoKeyGapLimit() -> UInt32` / `maxVtxoKeyGapLimit() -> UInt32`

Free functions returning the default (250) and the cap (100_000; higher
values are rejected at wallet open/create — "an unbounded limit is unbounded
work"). `maxVtxoKeyGapLimit()` is adopted by the widened foreign retry;
`defaultVtxoKeyGapLimit()` remains unused — natural validation bound if a
user-configurable gap limit ever ships in settings.

---

## New in v0.23.0 (bark v0.7.0)

Catch-up entry (this doc was not updated at the 0.23 bump on 2026-09-08).
Additive lifecycle/recovery/exit-fee surface; full diff in
`Migrations/Bark-0.19.0-to-0.23.0/01-api-changes.md`. Adopted at the bump:
`stopDaemonWait()` (all shutdown paths). Still unadopted — tracked as
checklist items under "Bark 0.23 Migration" in `Open_Follow_Ups.md`:

- **`OnchainWallet.initialScan(birthdayHeight:)`** — recovers pre-existing
  onchain history on seed import; `sync()` alone never finds it.
- ~~**`estimateEmergencyExitFee(...)`**~~ — ADOPTED 2026-11-23 as the
  replacement for the app's own `ExitView_iOS.calculateExitCost`
  (`Features/Exit_Cost_Estimate.md`). The 0.7.1 description here ("slow,
  syncs first", `fundable` from a simulated CPFP walk) was wrong by 0.8.0:
  the estimator never syncs, and `fundable` is deprecated and not read.
- ~~**`recoveryStatus()`**~~ — ADOPTED 2026-11-20 with the v0.28.0 bump:
  `openImportedWallet` switches on it (`.inProgress` kept, `.failed`
  wiped and retried).
- **`RoundState.state: RoundFlowKind` / `scheduledHeight`** — richer round
  progress than the `ongoing` bool the app reads today.
- **Externally funded board** (`boardFundingAddress` / `boardPsbt`) and
  **`OnchainWallet.evictTx(txid:)`** — no current feature target.

---

## 0. New in v0.19.0

No API surface change — the generated `Bark.swift` diff is doc-comment-only.
The documented drop behavior of `Wallet` changed: dropping the object now
shuts down the whole daemon (v0.18.0 only cancelled the mailbox processor
task). Nothing to adopt; lifetime audit on 2026-08-23 confirmed every drop
site already calls `stopDaemon()` (via `shutdownWallet()`) first, and
`BarkWalletFFI.importWallet` gained the same shutdown-before-replace guard
as `createWallet` to keep it that way.

---

## 1. New in v0.18.0

The v0.17.0 → v0.18.0 bump was purely additive: three new wallet methods and
their supporting types. Nothing was removed or changed.

### 1.1 `cancelExit(vtxoId:) -> ExitCancelResult` — cancel a unilateral exit

Cancels a not-yet-broadcast exit. Idempotent (`canceled == true` even if it
was already cancelled). On `canceled == false`, `reason: ExitCancelFailure`
is one of `.notExiting`, `.tooLate(state: ExitStateKind)` (past the abortable
window), `.alreadyBroadcast(txid:)`. Genuine faults (db, chain source) still
throw. Ships with the new `ExitStateKind` enum — a payload-free discriminator
(`start … claimed, vtxoAlreadySpent, canceled`) that mirrors our
`ParsedExitState` case list exactly (minus our `unparsed` fallback).

This is the API our `ParsedExitState.canceled` doc comment was waiting for.
Feature implications:

- **Escape hatch for fee-blocked exits** (the `Exit_Blocked_State.md`
  feature): blocked exits are currently surfaced with no way out. A "Cancel
  exit" action is the natural remedy; `.tooLate` / `.alreadyBroadcast` map
  cleanly to "can't cancel anymore" messaging.
- **Live Activity gap**: the `ExitState` enum in
  `ExitProgressActivityAttributes.swift` has no `canceled` /
  `vtxoAlreadySpent` cases. An in-app cancel must end the activity or show a
  terminal state, or it displays a stale in-flight exit.
- **§1.4 date-bump exposure**: upstream bark still re-finishes cancelled-exit
  movements on every sync (`Bark_Bindings_Feedback.md` §1.4). Before shipping
  a cancel button, verify the `TransactionUpsertDateFreeze` workaround covers
  explicit `canceled`, not just `vtxoAlreadySpent`.
- **`PersistentExitCache`**: bark purges claimed exits from `getExitVtxos()`;
  check whether cancelled exits are purged too, and snapshot at cancel time
  if so.
- **Stuck-wallet probe**: on the stuck signet wallet (exit txs bark claims
  broadcast but that don't exist on the network), `cancelExit` would likely
  answer `.alreadyBroadcast(txid:)` from bark's belief — useful evidence for
  the upstream report.

### 1.2 `lockVtxos(vtxoIds:holder:)` / `unlockVtxos(vtxoIds:expectedHolder:)`

Manual VTXO locking (the `VtxoLockHolder` type existed since v0.17; only the
methods are new). No current call site, deliberately deferred — every
protocol method costs a mock stub.

Future use worth remembering: §1.4 documents exits self-cancelling as
`vtxoAlreadySpent` because a background refresh spent the VTXO first. Locking
VTXOs the moment the user enters an exit (or send) selection flow, unlocking
on completion/abandon, is exactly the mechanism to prevent that race.

### 1.3 `startExitForVtxosIncludingNonStandard(vtxoIds:)`

Same shape as `startExitForVtxos`, but includes VTXOs the standard path
skips. No doc comment ships in any generated binding, so the precise meaning
of "non-standard" is unstated; presumably VTXO policies/types the normal exit
path filters out. The app has no non-standard-VTXO concept anywhere. Adopt
only when a concrete need appears — e.g. a stuck wallet whose VTXOs the
standard exit path refuses.

---

## 2. Pre-existing, never adopted

Methods present in the bindings before v0.18.0 that neither
`BarkWalletProtocol` exposes nor `BarkWalletFFI` uses internally.

### Visibility of in-flight operations

- **`pendingBoards() -> [PendingBoard]`** / **`pendingBoardVtxos() -> [Vtxo]`**
  — boards in flight. Today a board is invisible between initiation and
  confirmation; Activity/Data views could show it as a pending row.
- **`pendingLightningSends() -> [LightningSend]`** /
  **`pendingLightningSendVtxos() -> [Vtxo]`** — in-flight lightning sends.
  We only surface the failure end (`stuckFailedLightningSends`); the happy
  path in progress is invisible.
- ~~**`pendingRoundInputVtxos() -> [Vtxo]`**~~ — adopted 2026-09-21, see §4.
  Remaining idea from this entry: explaining "missing" balance in the UI
  while a round is in progress (balance dips are currently unexplained).

### History & contacts

- **`historyByPaymentMethod(paymentMethodType:paymentMethodValue:) ->
  [Movement]`** — movement history filtered by payment method. Natural fit
  for the Contacts feature: a contact detail view could show the payment
  history with that lightning address / ark address without us filtering
  client-side.

### Receive flows

- **`bolt11InvoiceForAddress(amountSats:claimDestination:description:token:)`**
  — a BOLT11 invoice whose claim goes to a *different* ark address. Enables
  receive-on-behalf flows: generate an invoice that pays directly into
  another wallet/device (multi-device setups, send-a-request-to-be-paid for
  a contact).

### Offboarding

- **`offboardAll(bitcoinAddress:) -> OffboardResult`** +
  **`estimateOffboardAllFee(address:)`** — empty the entire offchain balance
  to an onchain address in one call. Natural fit for a "cash out" feature and
  for the wallet-deletion flow (the VTXO-expiry follow-ups in
  `Open_Follow_Ups.md` want a deletion warning about forfeitable offchain
  balance; "offboard everything first" is the actionable remedy).

### Maintenance & scheduling

- ~~**`refreshVtxosScheduled(vtxoIds:scheduledHeight:) -> RoundState?`**~~ —
  adopted 2026-11-29 (`Features/Scheduled_Refresh.md`); see Adopted-since.

### Onchain wallet (`OnchainWalletProtocol`, not `WalletProtocol`)

- **`OnchainWallet.feeRates() -> FeeRates`** — bark's cached fee-rate
  estimates (sat/kwu; divide by 250 for sat/vB), read from the same Esplora
  `/fee-estimates` endpoint at the same 1 / 3 / 6-block targets as
  `FeeRateService` (`bark/src/chain.rs:36-38` at `bark-0.7.1`). Could make
  bark the single rate source so the exit preview and bark's own broadcast
  rate come from one cache. Deliberately **not** adopted 2026-10-19: the
  mainnet ceiling and the non-mainnet cap live in `FeeRateService` and were
  the Tier 0 fix of that week; the bark cache exists only after the wallet
  opens, while the service serves the send flow before that; `isLive` /
  `lastUpdated` semantics would change. Revisit if `FeeRateService` is next
  touched for another reason. Not a backlog item.
- Reminder that the rest of this protocol is still thin: `send`, `sync`,
  `balance`, `utxos`, `transactions`, `tipHeight`, `newAddress`, `evictTx`,
  `initialScan`. No prepare / estimate / drain-preview call exists at
  v0.25.0, so the BDK shadow estimator (`BDKFeeEstimator.swift`) stays until
  feedback §2.5b lands.

### Validation & utilities

- ~~**`validateArkoorAddress(address:) -> Bool`**~~ — ADOPTED 2026-11-04 as
  `BarkWalletProtocol.validateArkoorAddress`, behind
  `WalletManager.canPayArkAddress` in the destination ranker
  (`Features/Foreign_Server_Ark_Address.md`). Note the bark-ffi wrapper
  returns `false` for every failure including "no server connection".
- **`signExitClaimInputs(psbtBase64:)`** — sign a custom exit-claim PSBT.
  `drainExits` covers the whole claim path today; only needed if we ever
  build custom claim transactions (e.g. batching with other outputs).
- **`fingerprint() -> String`** — wallet fingerprint; cheap addition to
  Settings/debug info for support and multi-device disambiguation.
- **`peekAddress(index:)`** — inspect a derivation index without revealing
  it. Relevant to the claimed-exit-funds-invisible-after-import follow-up
  (burned derivation indexes): a diagnostic could peek indexes past the gap
  limit without advancing state.

---

## 3. Used internally, but not on `BarkWalletProtocol`

These are adopted (called by `BarkWalletFFI`) but invisible to the protocol,
so they can't be mocked or exercised by protocol-level tests. Listed so
nobody re-discovers them as "missing":

| Binding method | Where used |
| --- | --- |
| `maintenance()` | `BarkWalletFFI+WalletCreation.swift` (last-resort diagnostic) |
| `recoverVtxos(vtxoIds:gapLimit:)` / `recoveryReport()` | `BarkWalletFFI+WalletCreation.swift` (import recovery scan; widened `foreign` retry since v0.24) |
| `maxVtxoKeyGapLimit()` | `BarkWalletFFI+WalletCreation.swift` (widened retry's gap limit) |
| ~~`refreshVtxos(vtxoIds:)`~~ | corrected 2026-12-17: only inside commented-out blocks in `BarkWalletFFI+VTXO.swift`; no live caller (the app refreshes through the delegated and scheduled calls) |
| `offboardVtxos(vtxoIds:bitcoinAddress:)` | `BarkWalletFFI+Exit.swift` |
| `tryClaimAllLightningReceives(wait:)` | `BarkWalletFFI+Lightning.swift` |
| `properties()` | `BarkWalletFFI+WalletCreation.swift` |
| `newAddressWithIndex()` | `BarkWalletFFI+Balance.swift` |
| `estimateSendOnchainFee(address:amountSats:)` | `BarkWalletFFI+Fees.swift` |

If a feature needs to drive one of these through `WalletManager` or tests,
promote it onto the protocol first (per the convention: the protocol mirrors
the FFI, policy lives in `WalletManager`).

---

## 4. Adopted since this record started

(Move items here with the date when they land on the protocol / in a feature.)

- **`recoverVtxos` `gapLimit:` override + `maxVtxoKeyGapLimit()`** —
  2026-09-17, same day as the v0.24 bump: the import recovery path now
  retries `foreign`-bucketed ids with the widest accepted gap limit
  (`ImportRecoveryLogic.retryPasses`, pinned by `ImportRecoveryLogicTests`).
  Internal to `BarkWalletFFI`, not on the protocol.
- **`pendingRoundInputVtxos()`** — 2026-09-21, on the protocol
  (`BarkWalletFFI+Rounds.swift`). Belt-and-braces half of the
  "being refreshed" signal in `WalletManager.vtxoIdsBeingRefreshed()`
  (Guard C, `Refresh_Deduplication.md`); note it is **empty** for delegated
  refreshes until the server issues the round — the pending refresh
  movement covers that window.
- **`mailboxAuthorization(expirySecs:)`** — 2026-09-26, same day as the
  v0.25 bump, on the protocol. Our own ask: the lifetime is now
  `RelayRegistrationService.mailboxAuthorizationExpirySecs` (30 days),
  renewed at mid-life; registration state is persisted across launches
  (`PersistedRegistration`, pinned by `RelayRegistrationRenewalTests` /
  `RelayRegistrationPersistenceTests`).
- **`drainExits(vtxoIds:drainAll:…)`** — 2026-09-26, on the protocol and
  `ExitClaimWallet`; always `drainAll: false` (see v0.25 section above).
- **`LightningReceive.amountSats: UInt64?`** — 2026-09-26; no UI surface
  today (debug reads only), fixtures updated.
- **`Balance.needsRefreshSats` / `claimableLightningReceiveSats` /
  `pendingArkoorSendSats` / `pendingOffboardSats`** — 2026-10-25, v0.26
  bump: mapped into `ArkBalanceResponse` and `ArkBalanceModel`; the Ark
  total is bark's `Balance::total` and the balance card's Pending figure is
  `heldSat` (pending + needs-refresh). Pinned by `ArkBalanceTotalsTests`.
- **`OnchainWallet.initialScan(birthdayHeight:)`** — 2026-10-25, v0.26 bump,
  internal to `BarkWalletFFI.importWallet` on both import branches (seed
  only and backup file); non-fatal, logged. The launch-time iCloud restore
  path does not run it yet (Tier 1 Data safety).
- **`barkAttachOSLogger(… redactMessages: false)`** — 2026-10-25: keeps
  bark's lines in clear in device exports; the v0.26 default is `.private`.
- **`ExitState.vtxoSwept`** — 2026-10-25, folded into `.vtxoAlreadySpent`
  (lossy); own domain case is Track B.
- **Movement ids from `sendArkoorPayment` / `OffboardResult`** —
  2026-10-25, logged only; linking is Track B.
- **`estimateEmergencyExitFee(vtxoIds:feeRateSatPerVb:destination:feeMargin:)`**
  — 2026-11-23, on the protocol, called by `WalletManager.estimateExitCost`
  for the forced-move cost card (`Features/Exit_Cost_Estimate.md`).
  `destination` and `feeMargin` stay nil (dummy P2TR claim output, bark's
  1.2 margin); `fundable` is deprecated and never read; the app compares
  `exitBroadcastFeeSats` against the confirmed onchain balance. Fee-rate
  rule shared with `progressExits` / `drainExits`
  (`ExitProgressionLogic.exitFeeRateOverride`). Pinned by
  `ExitCostEstimateTests`.
- **`Config.autoRefreshStrategy = .delegated`**, **`reconnectServer()`**,
  **`wakeDaemon()`** — 2026-12-11, v0.29.0 bump. The strategy makes bark's
  `maintenance` and the daemon submit delegated next-round refreshes for
  the due set instead of joining rounds interactively (DECIDED 2026-12-11).
  `reconnectServer` replaces the removed `refreshServer` behind the
  unchanged `WalletManager.refreshServer()` (launch Step 1, backup-import
  server check). `wakeDaemon` runs on the scene's background → active
  transition through `WalletManager.wakeDaemonAfterForeground`
  (`Migrations/Bark-0.28.0-to-0.29.0/`).
- **`refreshVtxosScheduled(vtxoIds:scheduledHeight:)`** — 2026-11-29, on
  the protocol, called by `VTXORefreshService` to schedule each unscheduled
  spendable VTXO at the latest safe height — bark's must-refresh threshold, or the first block where its refresh fee is zero if that is later (bark's
  due set still goes through `refreshVtxosDelegated`). Height rule in
  `RefreshSchedule`, pinned by `RefreshScheduleTests`; `RoundState.state` /
  `scheduledHeight` drive the card's scheduled state
  (`Features/Scheduled_Refresh.md`). **Unused since 2026-12-12:** bark
  0.9.1's planner schedules every VTXO itself, so the app's height rule and
  its calls were retired (`Features/Refresh_Pass_Retirement.md`); the
  method stays on the protocol as an FFI mirror. The card still reads
  `RoundState`.
