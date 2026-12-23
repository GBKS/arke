# Bark & Bark FFI Bindings — Integration Feedback from Arké

**Audience:** Second team (bark + bark-ffi-bindings)
**From:** Arké — iOS/macOS wallet built on the Swift bindings
**Versions reviewed:** bark 0.11.3 bindings (bark v0.3.0), with migration history back to bindings 0.6.3, notes through bindings 0.16, and source verification against bark `master` (`73e8fcfa3`) for §1.7
**Date:** July 2026 (updated 2026-08-10 with §1.7, §1.8)

Arké exercises nearly the entire binding surface: arkoor sends, boarding,
offboarding, unilateral exits (including fee-blocked recovery UX), BOLT11/
BOLT12/LNURL, movements, rounds, the notification stream, and the daemon.
This document collects everything we've had to work around, ordered by the
cost it imposes on us. Each item includes where the workaround lives in our
codebase, so claims are verifiable.

Short version: **the biggest wins are all the same fix — let typed data
cross the FFI instead of strings.** Where you've done this (`FeeEstimate`,
`LightningSendStatus`, `Movement`), integration is easy. Where strings leak
through (exit states, errors, VTXO states), we've built fragile parsers that
break silently on every release.

---

## Priority 1 — costs us correctness

### 1.1 Exit state crosses the FFI as Rust `Debug` strings

`ExitTransactionStatus.state` and `.history` are `format!("{:?}", …)` output:

```
"Processing(ExitProcessingState { tip_height: 301492, transactions: [ExitTx { txid: …, status: AwaitingInputConfirmation { txids: {…} } }] })"
```

We need the data inside — tip heights, claimable heights, txids, CPFP child
txids and origins, block refs — to drive the exit progress UI, fee
attribution, and transaction linking. So we maintain a **~540-line parser**
(`Shared/Data/ExitStatus/ExitStatusParser.swift`) that reverse-engineers Rust
struct Debug syntax with regexes and brace counting, plus a test suite
(`Tests/Shared/ExitStatusParserTests.swift`) that exists mainly to detect
when your Debug format changes.

It does change. In 0.11, `BroadcastWithCpfp` was renamed to
`AwaitingConfirmation` and `AwaitingCpfpBroadcast` was added. No compile
error, no runtime error — exits just silently stopped parsing until we
diffed the strings by hand. This is the unilateral exit path, i.e. exactly
the code that must work when the user is already in a bad situation.

**Ask:** expose the exit state machine as UniFFI enums/records. Sketch:

```
[Enum]
interface ExitState {
    Start(u32 tip_height);
    Processing(u32 tip_height, sequence<ExitTx> transactions);
    AwaitingDelta(u32 tip_height, BlockRef confirmed_block, u32 claimable_height);
    Claimable(u32 tip_height, BlockRef claimable_since, BlockRef? last_scanned);
    ClaimInProgress(u32 tip_height, BlockRef claimable_since, string claim_txid);
    Claimed(u32 tip_height, string txid, BlockRef block);
    VtxoAlreadySpent(u32 tip_height);
};
```

Same for `ExitTx.status` (incl. CPFP child txid and `TxOrigin`
Wallet/Mempool/Block — we need the origin to distinguish user-funded CPFP
children from third-party anchor spends for fee attribution). If typed enums
are too much churn, versioned JSON with a published schema would still be a
huge improvement over `Debug` output.

`ExitProgressStatus.state` (also a bare `String`) should get the same
treatment.

### 1.2 The error type collapsed to a single string case

Bindings 0.10 had `BarkError` with 14 typed cases. 0.11 has:

```swift
public enum Error { case Inner(message: String) }
```

We now make **product decisions by substring-matching undocumented Display
strings**:

| String we match | What it drives | Where |
|---|---|---|
| `"Insufficient Confirmed Funds"` | Entire "exit blocked, add onchain funds" feature | `Shared/Data/ExitStatus/ExitBlockedInfo.swift` |
| `"Claim Fee Exceeds Output"` | "Waiting for lower fees" exit state | same |
| `"connect"` / `"server"` | Connection-failure classification | `BarkWalletFFI+Balance.swift` |
| `"DataAlreadyExists"` | Open-vs-create disambiguation | `BarkWalletFFI+WalletLifecycle.swift` |
| `"bad-txns-inputs-missingorspent"` | Exit failure diagnostics | `BarkWalletFFI+Exit.swift` |

Any rewording upstream silently breaks user-facing behavior, and we have no
way to know the full set of messages we should handle.

**Ask:** restore typed error cases (or at minimum stable machine-readable
error codes) with structured payloads; keep the prose for humans. Two
adjacent bugs:

- The bare name `Error` shadows `Swift.Error` in every `import Bark` file,
  forcing `Swift.Error` / `Bark.Error` qualification project-wide. Please
  rename (`BarkError` was fine).
- `errorDescription` is `String(reflecting: self)`, so
  `.localizedDescription` yields `Bark.Error.Inner(message: "…")` instead of
  the message. Clients must pattern-match just to get clean text.

### 1.3 Fund-moving operations return no correlation handle

`sendArkoorPayment` returns `Void` as of 0.11 (previously at least a round
id). No send/pay/board call tells us which `Movement` it created.

Consequence: to attach the user's own note/contact/tags to the payment they
just sent, we built a heuristic matching subsystem
(`Shared/Models/PendingPaymentMetadata.swift`,
`TransactionService+PendingMetadata.swift`, plus its own test suite): match
by payment hash when Lightning, else by destination address + amount + time
window, with mark-as-matched bookkeeping to avoid double-application. That is
a lot of machinery — with inherent misattribution risk for repeated
same-amount payments — to answer *"which transaction did I just create?"*

**Ask:** return the created movement id from every operation that produces a
movement, and/or accept a client-supplied idempotency/metadata key.
`Movement.metadataJson` already exists — a client-writable field there
(`wallet.setMovementMetadata(id, json)` or a parameter on send) would delete
this entire subsystem.

**Addendum 2026-09-26 (0.25) — `drainExits` has the same shape of gap.**
0.25 documents that well-formed but unclaimable ids are *skipped*, yet
`ExitClaimTransaction` is still just `{ psbtBase64, feeSats }`. We link the
claim tx to the VTXOs we *asked* for (`recordClaim`), so an id that raced to
unclaimable between `listClaimableExits()` and `drainExits()` gets a claim
link to a tx it isn't in. **Ask:** add `vtxoIds: [String]` (the ids actually
in the PSBT) or `skippedVtxoIds` to `ExitClaimTransaction`. Parsing the PSBT
inputs client-side would work but duplicates what bark just computed.

---

### 1.4 Cancelled exit movements are re-finished on every sync

Found in the field (2026-07-19), verified against tag `bark-0.3.0`. When an
exit self-cancels (`VtxoAlreadySpent`, e.g. a refresh spent the VTXO first),
the movement's `completed_at` keeps creeping forward forever:

- `ExitState::progress` runs the "VTXO spent from under us" pre-check before
  matching on the current state (`bark/src/exit/progress/states.rs`, the
  guard at the top of `impl ExitStateProgress for ExitState`). The guard
  fires when `!self.warrants_exited_vtxo()` and the VTXO is `Spent` — and
  `VtxoAlreadySpent::warrants_exited_vtxo()` is `false`, so an exit already
  in the terminal `VtxoAlreadySpent` state re-enters the guard on **every**
  progress/sync call and returns a **fresh** `VtxoAlreadySpent` carrying the
  current tip height.
- `Exit::sync` decides `state_changed` by full state inequality
  (`exit.state() != &pre_state`), so a tip-height change alone counts as a
  state change.
- `reconcile_vtxo_and_movement` then calls
  `finish_movement(movement_id, Canceled)` again, and `finish_movement`
  unconditionally sets `completed_at = now()` and dispatches
  `movementUpdated`.

Consequence: any client sorting history by completion date shows cancelled
exits pinned to the top after every sync in which the chain tip advanced,
plus `movementUpdated` notification spam for long-dead movements. We now
freeze dates client-side for already-cancelled movements
(`Shared/Services/TransactionService/TransactionService+Upsert.swift`), so
our history stays correct only as long as that workaround holds.

**Ask:** any one of these stops the churn — match `VtxoAlreadySpent` before
the spent-guard (it's terminal), compare state *kinds* rather than full state
values for `state_changed`, or make `finish_movement` idempotent for
already-finished movements.

### 1.5 Claimed exits are purged from `getExitVtxos()` with no history API

Found in the field (2026-07-30). Once an exit completes, it disappears from
`getExitVtxos()`. Per-id `getExitStatus(vtxoId:)` appears to keep answering
with full history afterwards (we retrieved complete `Claimed` histories for
purged exits — though our own snapshot fallback makes it hard to attribute
with certainty), so the loss is **enumeration**: nothing lists completed
exits, and a client that didn't remember the vtxoIds itself can never ask.
(Cancelled `VtxoAlreadySpent` exits, by contrast, linger in the list — see
1.4.) The purge is quick enough that a client polling on any reasonable
interval can miss the `ClaimInProgress`/`Claimed` states entirely.

That cost us correctness: our transaction linking extracted the claim txid
from exit statuses, so when both exits of a batch claim were purged before
our next status poll, the claim transaction was never associated with its
exits and surfaced in the user's history as an unexplained onchain receive.
It also costs users auditability — a unilateral exit is precisely the event
a user may need to inspect after the fact (which txids, what fees, what
timeline), and after completion nothing in the API can answer that.

We now work around it by capturing everything at drain time — linking the
claim tx to its movements the moment `drainExits` returns, and snapshotting
each exit's final status into our own persistence before bark forgets it
(`Shared/Data/WalletManager/WalletManager+Exits.swift`,
`Shared/Services/TransactionService/TransactionLinkingService.swift`).

**Ask:** keep completed exits enumerable — either retain them in
`getExitVtxos()` with their terminal state (mirroring cancelled ones) or
add an explicit exit-history listing. Also confirm/document that
`getExitStatus(vtxoId:)` is guaranteed to answer for completed exits and
when exactly the list purge happens, so clients know the capture window.

### 1.6 A delegated round that fails client validation is a permanent poison pill

Found in the field (2026-08-05), on signet, across the bindings 0.14.0 →
0.15.0 / bark 0.5.0 → 0.6.0 emergency upgrade. A delegated refresh round
(funding txid
`ed11b285912907259547789326ce4b2857ae1ce66782df75571e9ddad9965892`,
7 input VTXOs) was submitted before we rebuilt onto 0.6.0. The replacement
VTXO the server returned fails client-side validation, on every sync,
forever:

```
error progressing delegated round: new VTXOs received from server don't match
our participation: new VTXO 1cc30c9c82a3dab7ffeb7ec231addb472593d28c71d310428b1a845393f6f23d:0
failed validation: error verifying one of the genesis transitions
(idx=0/2 type=cosigned): invalid signature
```

The round straddled the 0.5 → 0.6 boundary (participation signed by the old
client and/or against an upgraded server), which we suspect is the origin of
the cosign signature disagreement — but we can't tell from the client side,
and upgrading to 0.6.0 does not repair it: the stored participation in
`db.sqlite` is re-validated and re-rejected on every sync.

Three compounding problems:

- **The funds are deadlocked.** The server considers the 7 input VTXOs spent
  by this round — a fresh refresh attempt is rejected with
  `unusable inputs: […]: bad user input: input vtxo(s) unusable` — while the
  client refuses the replacement. The inputs have since crossed their refresh
  threshold (`is expired, must be refreshed`), so ~30,000 sats are now
  unrefreshable on one side and unacceptable on the other.
- **There is no escape hatch.** Nothing in the FFI can abandon, discard, or
  re-fetch a pending round. The poisoned state lives in the wallet DB
  permanently; the only client-side remedy we can see is deleting the datadir.
- **Retry churn.** `progressPendingRounds` and `sync` retry the round on
  every cycle and fail identically; the associated movement sits in `pending`
  forever, and the wallet does redundant validation work on every sync.

**Ask:** three things, any of which helps:

1. Treat repeated deterministic validation failure as terminal — surface the
   round (and its movement) as *failed* with the validation error attached,
   instead of retrying silently forever.
2. An explicit recovery API: abandon/discard a pending round, or re-request
   the round result from the server so a fixed client can re-validate fresh
   data rather than stored participation.
3. If this is a known 0.5 → 0.6 cross-version artifact, document the recovery
   path for rounds created across the boundary — including how/when the
   server releases the inputs of a round whose result the client never
   accepted.

### 1.7 Seed-recovery scan: silently disabled by init-then-open, unobservable failure, no re-scan

Found in the field (2026-08-10) during a seed-only import on signet; all four
points verified against bark source at `master` (`73e8fcfa3`). The scan itself
(`recover_from_mailbox`) is exactly what seed-only recovery needs — but four
compounding issues around *when it runs and how it fails* meant our imports
never benefited from it:

1. **Splitting init from open permanently disables recovery.** The scan is
   gated on the local `created_now` flag, set only when `Wallet::open` itself
   finds no properties row and calls `Wallet::create`
   (`bark/src/lib.rs:1104-1117`, `1169-1189`). Any client that calls the FFI's
   free function `initWallet()` before `Wallet.open` — the shape the 0.11
   create/open restructure pushed us into, and which we shipped for months —
   writes the properties row first, so the open never scans and
   `recoveryReport()` is deterministically nil. No error, no log hinting at
   the cause. We've now collapsed to a single
   `Wallet.open(createIfNotExists: true, createWithoutServer: true)`
   (`Shared/Data/BarkWalletFFI/BarkWalletFFI+WalletCreation.swift`), but
   nothing documents the footgun. **Ask:** run the scan whenever recovery has
   never completed (persist a "recovery done" flag instead of gating on the
   in-call `created_now`), or deprecate `initWallet` from the FFI, or at
   minimum document loudly that it disables the scan.

2. **A failed scan is indistinguishable from a skipped one.** Only the `Ok`
   arm delivers a report (`lib.rs:1175-1185`); an up-front infra failure —
   the scan's very first call is `require_server()`
   (`bark/src/recovery.rs:236`) — is error-logged and swallowed, and `open`
   succeeds. From the client, `recoveryReport() == nil` conflates "scan
   skipped," "scan errored," and (pre-0.16 bindings) "no callback wired." A
   server hiccup during open therefore makes recoverable funds silently
   invisible. **Ask:** surface the outcome explicitly — e.g.
   `RecoveryStatus { notRun | failed(reason) | completed(report) }`.

3. **The open-time server connect is cold and non-retried.** `open` builds a
   fresh `OnceCell` and dials a brand-new TLS/gRPC channel with no reuse of
   the create-time connection that succeeded moments earlier and no
   backoff/retry (`lib.rs:1151`, `1244-1258`). We hit exactly this transient
   in the field: create connected fine, open's probe failed (the wrapper's
   `[OPEN] Server connection FAILED` log), and the daemon's self-healing
   channel reconnected seconds later. In a single-open flow that one
   transient dial aborts the scan (via point 2). **Ask:** a bounded retry on
   the open-time connect, or reuse of the create-time connection.

4. **A missed scan can strand funds, and there is no re-scan API.**
   `recover_from_mailbox` is `pub(crate)` with exactly one caller
   (`recovery.rs:537`); `sync()`'s catch-up (`catchup_recovery_vtxos`,
   `lib.rs:2215-2244`) is **upload-only** over locally-known rows — it
   discovers nothing — and `recoverVtxos(ids)` needs explicit ids the client
   doesn't have when the report is nil. So VTXOs that exist only in the
   recovery mailbox (round-received, regular-mailbox deliveries already
   consumed on another device, `failed`, or `foreign`/beyond `STOP_GAP = 50`)
   are unreachable until a *creating* open — i.e. until the client wipes the
   datadir. In our field import the 3 VTXOs came back only because they
   happened to be still-undelivered arkoors in the *regular* mailbox. Our
   workaround: when the creating open yields a nil report, we stop the
   daemon, wipe the seconds-old database, and redo the creating open (bounded
   retries) — client-side surgery that a public API should replace. **Ask:**
   expose a re-runnable `wallet.recoverFromMailbox()` (or run it from
   `maintenance()` when recovery never completed).

### 1.8 Field question: repaired wallet's VTXOs re-delivered with long-expired heights

Follow-up on the wallet your team recently repaired for us (we believe the
one from 1.6). A fresh seed-only import on 2026-08-10 recovered its 3 VTXOs
via the regular mailbox:

| VTXO | Amount | Expiry height | Blocks past expiry at import (tip 317051) |
|---|---|---|---|
| `3fd23d08…93d9:0` | 100 sats | 316301 | 750 |
| `434a217c…cbc6:0` | 9,900 sats | 316337 | 714 |
| `4cd0752f…27e4:0` | 10,000 sats | 316425 | 626 |

Refresh is rejected by the server — correctly, we assume —
with `unusable inputs: […]: bad user input: input vtxo(s) unusable`. Three
questions:

1. Is **unilateral exit still viable** for VTXOs this far past expiry, or has
   the server already swept the round outputs? (Our stuck-wallet report's
   finding that the exit-package txs never appeared on the network may make
   this moot — happy to test whatever you recommend.)
2. When re-delivering repaired VTXOs, should they have been **re-issued
   fresh** rather than re-sent with their original, long-dead expiry heights?
3. What should a client do with an expired VTXO that bark still reports as
   `state=Spendable` and counts in the spendable balance? Users currently see
   funds they may not be able to move; an explicit expired state (or
   documented client-side rule) would let us render this honestly.

**Field note 2026-11-13 (bark 0.8.0 / bindings v0.26.x), same question from
the other direction.** A mainnet wallet was restored from a three-day-old
database backup and then caught up through the mailbox. Among the 45
messages were 17 arkoor dust VTXOs (1–3 sats each, 45 sats in total) whose
expiry height 975594 was already 65 blocks behind the tip; bark logged
"keeping it, it needs a refresh" for each and now counts the 45 sats under
"needs refresh", so our refresh reminder shows for dust that may be
unrefreshable. Is a refresh accepted this shortly after expiry, or are these
already swept? Either answer would let us stop nudging the user; an
explicit expired state would let bark say so itself.

### 1.9 Recovery mailbox reports expiry-swept VTXOs as bare `Spent` — users can't be told where funds went

Field case (2026-08-13, signet, `ark.signet.2nd.dev`): a seed-only import at
15:04 recovered VTXO `8958f837…afad:0` (10,000 sats, expiry height 317579,
tip 317524 — ~55 blocks to expiry). The wallet was deleted minutes later, so
no device held the keys until a second seed-only import at 21:09. By then the
expiry had passed and the recovery scan reported the same VTXO as
`not spendable (Spent), skipping`. No signer existed during the window, so
the only party that could have made it unspendable is the server's expiry
sweep.

From the client, every `Spent` looks identical: spent by the user in a round,
sent out as an arkoor, or swept by the server at expiry. On a fresh import
(no local history) that means the 10,000 sats simply vanish — the balance is
lower than the user remembers, with no movement, no state, nothing we can
render. We cannot even distinguish "you spent this from another device" from
"you missed the expiry deadline," which are opposite messages trust-wise.

**Ask:** include a reason alongside the spent status in recovery-mailbox
entries — e.g. `spentInRound(txid) / spentArkoor / sweptAtExpiry(height)` —
or expose it on VTXO state generally. With a `sweptAtExpiry` signal we could
write an explicit "expired" entry into wallet history instead of silently
showing less money. Complements §1.8's question 3 (rendering not-yet-swept
expired VTXOs honestly).

### 1.10 Received payments are dated by the receiver's sync, though the server knows when they arrived

Filed 2026-10-19 from a field observation: a phone that was closed for a
day shows yesterday's incoming payments dated today, because the activity
row takes the movement's `completed_at ?? created_at`, and both are stamped
with the receiving wallet's clock when it processes the mailbox message
(`MovementManager::new_movement` / `finish_movement`, `movement/manager.rs`
at 0.7.1). For anything the wallet did itself that is the right time; for
anything it *received* it is the time the user next opened the app.

The real arrival time is already on the wire. Every `MailboxMessage`
carries a `checkpoint` (`mailbox_server.proto`), and the server builds it
from its clock at deposit time: `next_checkpoint()` in
`V21__blinded_mailbox.sql` packs milliseconds since epoch into the upper
44 bits and a same-millisecond counter into the lower 20. The client reads
that value for every message and keeps only the highest one as its read
cursor (`store_mailbox_checkpoint(u64)`); the per-message time is dropped
before the movement is written. Nothing in the FFI exposes it either, so
there is no app-side fix.

**Ask:** stamp mailbox-delivered movements — arkoor receives, incoming
Lightning payments, round completions — with the message's checkpoint time,
either as the movement's `created_at` or as a new `received_at` field on
`Movement`. On adoption we use it as the row date for received rows and keep
`completed_at` for everything the wallet initiated. Cheap on both sides: the
number is already parsed, and `checkpoint >> 20` is the timestamp.

---

## Priority 2 — costs us reliability and battery

### 2.1 Event coverage is thin, so we poll for everything else

The notification stream emits three events: `movementCreated`,
`movementUpdated`, `channelLagging`. Everything else is polled. Our current
standing inventory on iOS, split by what each timer is actually for —
*observing* state changes (a missing event) vs. *driving* work the daemon
doesn't do (a missing daemon capability):

| Poller | Interval | Observes (no event for…) | Drives (daemon doesn't…) |
|---|---|---|---|
| `LightningClaimService` | 30 s | a receive becoming claimable | claim the receive |
| `RoundProgressionService` | 60 s | round progress / completion | — (safety net behind movement events) |
| `ExitProgressionService` | 5 min | exit state transitions | claim (`drainExits`); progress with an explicit fee rate off-mainnet |
| `VTXORefreshService` | 60 min | approaching refresh/expiry heights | refresh when the fee schedule makes it free |
| `pollLightningPaymentStatus` (ad hoc) | 1 s × 60 | send settlement after `.inProgress` | — |
| `waitForServerConnection` (ad hoc) | 1 s, 20 s timeout | connection state changes | — |

**Relationship to the daemon.** We run `runDaemon` whenever the wallet is
open, and it's good (see "What's working well"). But its documented contract
is one line — it "performs periodic syncs, exit progression and other
background work" — and everything else we know about it, we learned by
observing behavior: it usually performs the final AwaitingDelta → Claimable
exit transition but never claims (so Claimable exits sit forever unless the
client drains them — the reason `ExitProgressionService` exists), and its
internal fee estimation is unusable on fee-spammed signet, so we drive
progression ourselves with an explicit rate there. The net effect is that
the daemon syncs and progresses state internally, and our pollers then make
FFI round-trips just to find out what it did — four permanent timers plus
two ad-hoc loops on a phone, paying for the work twice.

**Ask, in two parts:**

1. **Events** for exit state transitions, round phase changes, lightning
   receive claimable, lightning send settled/failed, connection state, and
   new chain tip. That deletes the entire "observes" column; the "drives"
   work then runs on-event instead of on-timer.
2. **A documented daemon contract** — exactly which operations the daemon
   performs, on what cadence, and which it never will. Ideally plus opt-in
   daemon auto-claim for exits (with fee-policy control); combined with
   exit events that would delete `ExitProgressionService` outright.

**Stream ergonomics:** the pull model
(`nextNotification()` / `cancelNextNotificationWait()`) forces every client
to hand-roll the listen loop, reconnect-with-backoff, and error counting
(`Shared/Services/WalletNotificationService.swift`). Because the stream has
no documented liveness guarantees, we also run a health-check timer whose
only job is to detect a silently dead stream. Documented semantics (does it
ever end? can it stall?) — or a callback-interface alternative — would help.

### 2.2 No deterministic wallet close

Cleanup happens on Rust `Drop`. Our shutdown
(`BarkWalletFFI+WalletLifecycle.swift`, `shutdownWallet()`) sleeps 500 ms
**three separate times** hoping SQLite handles and the datadir lock are
released before we back up or delete files. That's a race, not a protocol.

**Ask:** an explicit `wallet.close()` that flushes and returns only when the
datadir lock is released. (Related: docs say the daemon "is stopped
automatically when the wallet is dropped" — but Swift clients have no
deterministic drop, so `stopDaemon()` + `close()` is the path that matters.)

### 2.3 No "does a wallet exist here?" API

We probe filenames (`db.sqlite`, `bark.sqlite`, …) to decide whether to show
onboarding. The 0.11 rename of `bark.sqlite` → `db.sqlite` broke that
detection and nearly caused a restore-over-fresh-wallet data loss
(`Shared/Services/WalletBackupService.swift` still carries the migration
shim).

**Ask:** `walletExists(datadir)` or `datadirInfo(datadir)` returning
presence, schema version, and network. And please treat database filename
changes as documented breaking changes.

### 2.4 Connection state is not queryable or observable

`arkInfo()` returning `nil` is the only "am I connected?" signal, and it
conflates "not connected" with other failures. After `Wallet.open` we poll
it in a loop to know when the wallet is usable.

**Ask:** a `connectionStatus()` query plus a status-change event.

### 2.5 `OnchainWallet` exposes no transaction history — MOSTLY RESOLVED

**Resolved by `OnchainWallet.transactions()`** (with `tipHeight()` and
`utxos()`) — thank you, this is exactly what we asked for, and we verified
it side-by-side against our shadow BDK wallet on a real signet wallet:
identical txids, net amounts, fees, and confirmation heights. The `isCpfp`
flag is a genuinely useful bonus. We have migrated our history pipeline to
it (2026-08-13).

**Remaining ask:** `WalletTransaction.confirmation` (`BlockRef`) carries
height + hash but **no block time**. Transaction dates in any wallet UI come
from the block time, so every client has to fetch block headers from Esplora
themselves — data bark's BDK wallet already has. Please add a timestamp to
`BlockRef` (or a `blockTime` field on `WalletTransaction`).

### 2.5b `OnchainWallet` has no fee estimation / drain preview

The one remaining reason our shadow BDK wallet still exists: previewing the
fee for a direct onchain send, and computing max-sendable (drain). The
`Wallet.estimateSendOnchainFee` estimate covers the ark offboard, not the
onchain wallet's own `send()`, and `prepareTx`/`prepareDrainTx` exist only
on `CustomOnchainWalletCallbacks` (the interface foreign wallets implement),
not on `OnchainWalletProtocol`.

Estimating with a parallel wallet is inherently fragile: its coin selection
isn't guaranteed to match what your wallet picks when `send()` actually
runs — "send max" especially rides on that.

**Ask:** `OnchainWallet.estimateSend(address, amountSats, feeRateSatPerVb)`
returning the fee, plus a drain variant returning `(sendAmount, fee)` —
i.e. `prepareTx`/`prepareDrainTx` promoted onto `OnchainWalletProtocol`
without broadcasting would do. This unblocks deleting our second BDK stack
entirely.

### 2.6 `forceRescan` was removed with no replacement

0.11 dropped `forceRescan` from creation, and `WalletOpenArgs` has no rescan
flag. If onchain state is ever wrong there is now no recovery API short of
deleting the datadir.

**Concrete case (network-verified 2026-08-13):** a seed-imported wallet
whose pre-import exit claim paid an onchain address ~10+ indices past the
used-address band. The revealed-index state is gone after seed import, the
revealed-SPK sync never reaches that far, and there is no API to force a
wider scan — the claim output (8,839 sats, confirmed) is simply invisible
to `balance()` and `transactions()`. A rescan API with a configurable stop
gap (or a generous post-recovery full scan) would recover this; related:
`OnchainWallet.address()` always reveals a fresh index, so repeated calls
(e.g. retried claim flows) widen the gap — a `peekAddress()`/next-unused
variant would help clients avoid burning indices.

---

### 2.7 Delegated refresh: no dedupe, no cancel path, no self-heal for replaced participations

Verified against bark source at the `bark-0.7.1` tag (2026-09-21 — the
release our bindings 0.24 wrap):

- `get_vtxos_to_refresh` / `spendable_vtxos` don't exclude inputs that
  already have a live delegated participation — delegated inputs stay
  spendable until the server issues them into a round (`bark/src/lib.rs`
  selection; test coverage in `round.rs`). Every scheduler (our auto
  service, our UI, the daemon, a second device) therefore re-selects and
  re-submits the same inputs.
- On a duplicate registration the server silently deletes the older pending
  participation (`round/mod.rs` ~275-288). At 0.7.1 the older local round
  state has no re-delegation machinery (added later upstream), so it just
  lingers until sync reconciliation — pending movement and all.
- `cancel_pending_round`'s `try_cancel()` errors for `NonInteractivePending`,
  so a delegated participation can't be cancelled client-side either — this
  also weakens the abandon path asked for in §1.6.

We've built client-side exclusion (`Refresh_Deduplication.md`, Guard C in
`RefreshExclusion`), but it can't cover a second device racing the same
inputs.

**Ask:** (a) delegated selection excludes inputs with a live participation —
or document server-side replacement as the intended contract; (b) allow
cancelling a `NonInteractivePending` participation; (c) ship/backport the
re-delegation self-heal so a replaced participation doesn't strand local
pending state.

### 2.8 The first sync after a seed recovery re-walks and re-validates the whole mailbox, twice

Observed 2026-10-25 on a mainnet wallet re-imported on bark 0.8.0
(bindings v0.26.0): recovery itself was fast and complete — the xpub
lookup returned 631 VTXOs, 77 recovered as spendable, 666 stored as spent,
0 failed. The first regular sync afterwards then spent many minutes
replaying roughly 740 historical mailbox messages, and the export showed
each message processed twice plus 229 "Error storing mailbox checkpoint:
Checkpoint not advanced - another thread may have a higher value". Three
causes, all read in the `bark-0.8.0` source:

1. **Chain validation runs before the already-known check.** In
   `bark/src/mailbox.rs` an arkoor package's VTXOs go through
   `validate_vtxo` (an esplora fetch of the anchor tx), the receive policy
   and the ownership check before the deduplication step logs "Ignoring
   already-known VTXO". After a recovery every historical VTXO is already
   known, so every one costs a network round trip for nothing.
2. **Recovery stores no mailbox checkpoint** (`bark/src/recovery.rs`: "The
   paging cursor is never persisted … the wallet syncs from its own stored
   checkpoint afterwards"), so the regular sync starts from zero and
   replays the full history that recovery just read.
3. **Concurrent mailbox syncs each process every message.** The daemon's
   sync and an explicit `Wallet::sync` both stream from the stored
   checkpoint; the per-message processing lock serializes them but does
   not deduplicate, so each message is handled twice and the loser of each
   checkpoint store logs the error above. (Our side adds the second walker
   by calling `sync()` while the daemon already runs one; we are fixing
   that.)

   Seen again 2026-11-13 without any recovery involved: after a restore from
   a database backup the first sync had 45 mailbox messages to catch up on
   and logged 45 "Checkpoint not advanced" errors, one per message, each
   message processed twice ("Ignoring already-known VTXO" on the second
   pass). The error fires on every ordinary catch-up with two walkers, not
   only after recovery, which is why (c) matters on its own.

**Ask:** (a) check `get_wallet_vtxo` before validating a received arkoor
VTXO; (b) let recovery skip, on the first regular sync, the arkoor
messages whose VTXOs it already stored — rather than persisting the
checkpoint, since round and Lightning messages may still need replaying;
(c) make `sync_mailbox` single-flight, so a second caller waits for the
running pass instead of starting its own.

### 2.9 `LightningSendStatus.unknown` drops the payment hash bark-ffi already has

Read 2026-11-18 at bark-ffi `ca8f174` (bindings v0.27.0) and
`bark-0.8.1`. Every `pay_lightning_*` in `src/core/wallet.rs` ends with
`lightning_send_status(resolved_invoice)`, which reads
`Wallet::lightning_send_state(invoice.payment_hash())` after the drive and
maps it to the FFI enum. `Paid` and `InProgress` carry the hash (directly
or in `LightningSend`); `Unknown` is a bare case. `lightning_send_state`
reads the paid record before the checkpoint, and a settlement writes the
paid record first and removes the checkpoint last, so a read that lands
between bark's two lookups returns `Unknown` once for a paid send. An
app paying with `wait: false` reads the state again to tell that apart
from a refunded failure, which also reads `Unknown`. For a BOLT11 invoice
the app parses its own hash; for a Lightning address, LNURL or BOLT12
offer the hash exists only inside bark-ffi, so a bare `Unknown` from
those three calls cannot be read again and has to be shown as
"outcome unknown".

**Ask:** carry the payment hash on `LightningSendStatus::Unknown`
(`unknown(paymentHash:)`), or return the resolved invoice alongside the
status from the address, LNURL and offer pay calls.

### 2.10 A stuck Lightning send's HTLCs can only leave through bark, and the app cannot reach that path

Read 2026-12-09 at `bark-0.9.0` and bindings v0.28.0 (DerivedData
checkout). An in-flight Lightning send holds its HTLC output VTXOs as
`VtxoState::Locked { holder: Action }`. When the payment fails and the
server will not revoke, the send parks in `Progress::RevocationStuck`;
`Wallet::allow_lightning_send_to_exit(hash)` opts it into exiting those
HTLCs once they near expiry. The bindings expose neither that call nor the
lock holder (`Vtxo` state is a bare `locked`), so the app cannot tell a
VTXO held by a Lightning send from one held by a round, an offboard, a
board or a seed recovery. The app's forced move therefore excludes every
locked VTXO; a user whose server is gone keeps HTLC funds stuck until
bark's own drive happens to run with the flag set, which nothing can set.

**Ask:** expose `allowLightningSendToExit(paymentHash:)`, and carry the
lock holder on `Vtxo` (`locked(holder:)` with the action kind and, for a
Lightning send, its payment hash).

### 2.11 The refresh planner has no dust floor, so sub-330-sat coins fail every flush

Read 2026-12-11 at `bark-0.9.1` (`bark/src/refresh/planner.rs`,
`bark/src/refresh/mod.rs`). The new scheduled-refresh planner clusters
every spendable VTXO by expiry and submits one participation per cluster
on every `sync`. It applies the server's input and amount caps
(`fill_within_caps`) but nothing enforces the 330-sat minimum a refresh
participation's inputs must sum to. A cluster of unexpired small coins
(a wallet fed 1 to 3 sat payouts hourly, see ask 25) is submitted on its
own, fails at the participation build with "vtxo amount must be at least
0.00000330 BTC", and "a refused or failed participation waits for the
next flush": the same failure and warning on every sync, for every such
cluster, until the coins expire and become riders. Expired coins are
handled well: `place_riders` puts must-refresh VTXOs into the soonest
scheduled participation with room, whatever its expiry spread.

**Ask:** give the planner a floor: a cluster under the dust minimum joins
the soonest scheduled participation that keeps it under the caps (the
rider rule, applied before expiry), or is held back without a submission
when no participation can take it. That makes the app-side fold-in in
`RefreshSchedule.plan` (ask 25) unnecessary.

Related, seen on the signet simulator on 2026-12-11 with bindings
v0.29.0: an input the server rejects as unusable (`excluded` in
`flush_refresh_schedule_with`) is excluded for that flush only, so a
long-expired coin the server has swept is resubmitted and rejected on
every `sync` ("Server rejected 1 unusable input(s) of a scheduled
refresh … scheduling the rest", twice within 200 ms at wallet open). The
app holds such ids back for 24 h (`RefreshRejectionBackoff`); the planner
could remember a rejection for a while, or for as long as the tip has not
moved.

### 2.12 The flush report does not cross the FFI

Read 2026-12-11 at `bark-0.9.1`. `flush_refresh_schedule_with` builds a
`FlushReport` with the classes an app must act on: `stale` ("past their
height and the grace period without the server running them; exit their
VTXOs"), `unrefreshable` ("worth more than the server lets one refresh
hold; exit them"), `rounds_disabled`, `excluded` (inputs the server called
unusable), and `failed`. `RefreshManager::reports` publishes it to a
`watch` channel. bark-ffi exposes none of it; the Swift surface sees
`sync()` return and nothing else. An app can only grep its own log for the
warnings, and the two "exit these" classes are exactly the ones a wallet
UI has to surface, because the remedy is a user action.

**Ask:** expose the last `FlushReport` (or at least `stale` and
`unrefreshable` as VTXO id lists) on the FFI wallet, or emit a
notification on the existing stream when either set becomes non-empty.

### 2.13 The open-time connection check reports a failure on practically every open

Read 2026-12-12 at bark `712053a` (the rev bindings v0.29.0 pin).
`ffi/src/core/wallet.rs` `open` starts the daemon when asked to, then
calls `Wallet::ark_info()` and logs `[OPEN] Server connection FAILED -
Lightning and Ark operations will not work!` when it returns `None`. But
`ark_info()` only reads the lazy connection cell (`bark/src/lib.rs`,
`ark_info` as opposed to `require_ark_info`), and nothing has dialled
yet: the daemon's connection-check process starts asynchronously one line
earlier. The warning fired on a simulator and on a phone with a live
network, both on 2026-12-11/12, and in both cases the next call connected
fine. Any app that greps its log for this line, or any user reading a
debug export, is told the server is unreachable when it is not.

**Ask:** either call `require_ark_info()` for the probe (one real dial,
with the key check) or drop the line and leave connectivity to the
daemon's own check process, which already logs its result.

### 2.14 The BDK database is created world-readable, then warned about on its first open

Read 2026-12-19 at bark-0.9.3. `SqliteClient::open`
(`bark/src/persist/sqlite/mod.rs`) calls `fs_perms::warn_if_loose(&path,
0o600)` and its comment says new wallets are hardened at creation. On an
iPhone the first open after a wallet import logged
`bark_common::fs_perms: …/bark-data-ffi/bdk/db.sqlite is accessible by
other users (mode 644); run chmod 600 …` at warn level, so the onchain
database under `bdk/` is created with the process umask and checked
before anything hardens it. Arké tightens every file in the data
directory after each successful open, which is why later opens are
quiet, but the first open of every new wallet produces one more
error-level line in a user's debug export, and the advice to run `chmod`
means nothing on a phone.

**Ask:** create the BDK database with `create_new_owner_only` (or
`harden` it right after creation) the way the wallet database is, so
`warn_if_loose` has nothing to say on a fresh wallet.

### 2.15 No connect or TLS timeout on the Ark server connection

*Added 2026-12-22 at `bark-0.9.3` / bindings v0.30.1. Found in review and
reproduced against the released binary with a local proxy; no field report.*

`create_endpoint` (`server-rpc/src/client.rs`) sets neither tonic's
`connect_timeout` nor a TLS handshake timeout. The keepalive and the 10-minute
request timeout only start once the connection is up, so a server or
middlebox that accepts TCP and never completes TLS is waited on without end:

- `reconnect_server()` had not returned after 105 s.
- `sync()` with no connection yet had not returned after 100 s: `require_server`
  dials lazily, and every caller waits on the same dial.
- `stop_daemon_wait()` had not returned after 21 s while the daemon's own dial
  hung. `wake_daemon()` followed by `stop_daemon_wait()` returned in 2 s,
  because the restart aborts the old daemon. That works only without a pause
  between the two: with 200 ms, 5 of 8 stops hung again on the new daemon's own
  dial, which ignores the stop signal (`run_startup_tasks`).
- After a `stop_daemon_wait()` the caller gave up on, `wake_daemon()` no longer
  helps: the stop has taken the handle, so the old daemon cannot be aborted.

A caller cannot get out over the FFI: `run_async` spawns a detached task and
the generated Swift ignores cancellation. The abandoned call also keeps the
wallet alive, so the datadir stays locked and a reopen fails with "another
process is already using datadir" (see §2.2).

**Ask:** (a) a connect timeout and a TLS handshake timeout on the endpoint;
(b) `stop_daemon_wait()` aborts a connection attempt in progress, or takes a
time limit as `wake_daemon` does internally.

## Priority 3 — ergonomics and polish

**Server info**

- `ArkInfo.tos_link` is in the protocol (`bark_server.proto`, "Link to the
  server's terms of service, if any") and Second's mainnet server sets it
  to `https://second.tech/terms`, but the FFI `ArkInfo` struct omits the
  field (verified against bindings v0.26.1, 2026-10-29). With custom Ark
  servers in the app we have to hard-code the link for the preset and show
  "Terms of use are set by the server operator" for everything else.
  Please expose it so the server picker can link each operator's terms.

**Lightning**

- `LightningSend` has no `paymentHash` field. After
  `.inProgress(send:)` we parse the payment hash **out of the BOLT11 string
  ourselves** (`LightningInvoiceParser.extractPaymentHash`) to poll
  settlement — and for BOLT12 there is no invoice to parse. Please add the
  hash to `LightningSend`.
- `LightningSendStatus` has no `failed` case (`unknown` / `inProgress` /
  `paid`). Failure is only discoverable via `stuckFailedLightningSends()` or
  timing out a poll loop. A `failed(reason)` case would let us show honest
  status.
- `LightningReceive` encodes status as two booleans (`hasHtlcVtxos`,
  `preimageRevealed`) that every client must recombine into
  waiting/claimable/claimed. An explicit status enum would prevent divergent
  interpretations.
- `wait: true` variants have no timeout/cancellation parameter, which makes
  them risky to call from mobile lifecycles; we mostly use `wait: false` +
  our own polling as a result.

**Rounds**

- `RoundState` is `{ id: UInt32, ongoing: Bool }`. When a round stalls we
  can tell the user nothing — our debug helper literally prints a list of
  guesses (`Shared/Helpers/RoundStateDebugger.swift`). Phase, attempt count,
  and next-attempt time would make round UX possible.

**History**

- Neither `history()` nor `OnchainWallet.transactions()` paginates — every
  call serializes the wallet's full history across the FFI
  (`historyByPaymentMethod` filters, but doesn't paginate), and
  `WalletTransaction.txHex` makes the latter carry a full raw tx per entry.
  Fine at today's sizes; a cursor/since variant (`history(afterId:)`,
  `transactions(sinceHeight:)`) would keep long-lived wallets from paying
  O(all-time) per sync. Low priority.

**Types**

- `Vtxo.state` and `Vtxo.kind` are bare strings (`"locked"`, `"pubkey"`, …)
  with no documented value set — enums, please. (Recent additions
  `exitDepth` / `exitTxWeightWu` are great, and are typed — thank you.)
- `Movement.status`, `subsystemName`, `subsystemKind`: same.
- `Movement.createdAt/updatedAt/completedAt` are strings; timestamps or at
  least a documented format would remove parsing guesswork.
- `getExitStatus(includeTransactions: true)` returns only a
  `transactionCount` — the transactions themselves aren't accessible.

**Behavior**

- Without an explicitly configured fallback fee rate, bark seeds its fee
  cache at 1 sat/vB and fee estimation **errors whenever Esplora is
  unreachable**. We hardcode a 10 sat/vB fallback
  (`BarkWalletFFI.defaultFallbackFeeRateSatPerVb`) to survive offline
  moments. A sane built-in fallback (or documented offline behavior) would
  be safer for clients that don't discover this the hard way.

---

## Roadmap question — seed-only recovery and the 0.13 additions

Added 2026-08-04, after adopting bindings 0.13.0.

0.13 added `Wallet.vtxoEncoded(vtxoId:)` and relaxed `importVtxo` to accept
the hex it produces — the same hex bark-rest's `GET /vtxos/{id}/encoded`
serves. To us this reads as the two ends of the seed-only recovery pipe we
discussed with you in April 2026: the server-side recovery mailbox already
stores round/board VTXO IDs, arkoor-received VTXOs already auto-recover via
the main mailbox, and full VTXO data can now round-trip by ID without
transcoding.

What we still can't assemble client-side is the middle step: nothing in the
FFI reads the recovery mailbox (only `mailboxIdentifier()` /
`mailboxAuthorization()` are exposed), so a restored-from-seed wallet has no
way to learn its round/board VTXO IDs. (`vtxoEncoded` itself is local-db-
backed, so on a fresh wallet it can't be the retrieval half — we read it as
the export/donor half, e.g. a healthy linked device serving a recovering
one.)

**Question:** is the recovery-mailbox reader planned to surface via FFI
(e.g. `recoveryVtxoIds()`), or will `sync()` eventually process the recovery
mailbox automatically the way it does the main mailbox? The answer decides
whether we build a recovery step into our wallet-import flow or nothing at
all — and until we know, we're deliberately **not** building client-side
VTXO backup to avoid duplicating it.

Two adjacent things worth documenting either way:

- Import validation semantics: does `importVtxo` verify the genesis chain
  against the on-chain anchor, and is importing an already-spent VTXO safe
  (i.e. guaranteed to reconcile as spent on next sync rather than surface as
  claimable)?
- Recovery-mailbox retention: how long do IDs stay retrievable (until VTXO
  expiry?), given the purge behavior we've seen elsewhere (see 1.5).

**Update 2026-08-10:** bark 0.16 largely answered this — the seed-recovery
mailbox scan now runs at the creating open, with `recoveryReport()` /
`recoverVtxos()` exposed via FFI and per-VTXO registration catch-up in
`sync()`. We've built our import flow on it. The gaps we then hit in the
field (scan silently disabled by init-then-open, unobservable failure, no
re-scan API) are now §1.7.

---

## Release process

0.10 → 0.11 landed the create/open restructure, `Config.network` removal,
the error-type collapse, `sendArkoorPayment`'s return-type change, the DB
filename rename, *and* the exit-state renames in one release — with no
upstream migration guide. We wrote our own binding-diff documents to migrate
(`Docs/Migrations/…`), and had to do the same for 0.6.3 → 0.7.0.
A short upstream CHANGELOG with breaking changes flagged, per release, would
meaningfully cut integration cost for every binding consumer.

---

## What's working well

Credit where due — these made integration genuinely pleasant, and are the
pattern we're asking you to extend everywhere:

- **`FeeEstimate`** (gross/fee/net/vtxosSpent) — exactly the right shape.
- **`LightningSendStatus`** replacing bare strings in 0.7.0 — the error
  collapse in 0.11 went the opposite direction; 0.7.0 was the right one.
- **`Movement`** carrying `paymentHash` / `lightningInvoice` /
  `lightningOffer` since 0.10.
- **`runDaemon` / `stopDaemon`** — good fit for mobile foreground/background.
- **`barkAttachOSLogger`** — bark's Rust logs landing in the unified log
  under `tech.second.bark` has been invaluable for field debugging.
- **Doc comments** on newer fields (`exitDepth`, `exitTxWeightWu`,
  `LightningSend.hasFailedRevocation`) are exactly the right level of detail.
- **`mailboxAuthorization(expirySecs:)` (0.25)** — our ask, shipped: the
  fixed 24h lifetime left most of our relay registrations expired between
  iOS background grants; a caller-chosen lifetime (we use 30 days) fixes it
  at the root. Likewise `LightningReceive.amountSats` going optional instead
  of reporting `0` for amountless invoices, and `drainExits` refusing to
  sweep on an empty id list — all three are "stop making the client guess"
  changes, exactly the direction §1.1/§1.2 ask for.

## Summary of asks

| # | Ask | Deletes on our side |
|---|---|---|
| 1 | Typed exit states (and `ExitTx` statuses) | 540-line Debug-string parser + its test suite |
| 2 | Typed errors / stable error codes; rename `Error` | All substring-based error classification |
| 3 | ~~Movement id (or metadata key) returned from sends~~ ✅ shipped in bark 0.8.0 / bindings v0.26.0 (`sendArkoorPayment -> UInt32`, `OffboardResult.movementId`, `LightningSend.movementId`); adoption is our Track B | Heuristic payment-matching subsystem |
| 4 | Events: exit/round/lightning/connection/tip | 4 standing timers + 2 ad-hoc poll loops |
| 5 | `wallet.close()` with deterministic resource release | Three 500 ms shutdown sleeps (a race) |
| 6 | ~~`walletExists()` / datadir info~~ ✅ shipped in v0.26.0 (`walletExists(datadir:)`, `readDatadirInfo(datadir:)`, read-only, throws on a corrupt db); adoption is our Track B | Filename probing (data-loss near-miss in 0.11) |
| 7 | ~~`OnchainWallet.listTransactions()`~~ ✅ shipped as `transactions()` (0.6.1) — remaining: block time on `BlockRef` | History side of the parallel BDK wallet (migrated 2026-08-13) |
| 7b | `OnchainWallet` estimate/drain preview (§2.5b) | The rest of the parallel BDK wallet (fee estimation) |
| 7c | Onchain rescan API with configurable stop gap; next-unused `address()` variant (§2.6) | Invisible-funds hole after seed import (verified: 8,839 sats) |
| 8 | `paymentHash` on `LightningSend` ✅ shipped in v0.26.0; `failed` status case still open | Client-side BOLT11 parsing; poll-timeout guessing |
| 9 | Richer `RoundState`; enum `Vtxo`/`Movement` fields | Guesswork UI and undocumented string matching |
| 10 | Upstream migration notes per release | Hand-written binding-diff docs |
| 11 | ~~Stop re-finishing cancelled exit movements (`completed_at` churn)~~ ✅ shipped in bark 0.8.0 (#2610); workaround removal pending a build-26 export | Date-freeze workaround in transaction upsert |
| 12 | ~~Keep completed exits queryable (or an exit-history API)~~ ✅ shipped in v0.26.0 (`listFinishedExits` / `listAllExits`; `getExitVtxos` documented live-only, finished exits dropped at load); adoption is our Track B | Drain-time status snapshots + claim-tx capture window |
| 13 | Recovery-mailbox reader via FFI (or auto-processing in `sync()`) | Any need for client-side VTXO backup |
| 14 | Terminal failure + abandon API for rounds that fail validation | Nothing yet — the affected funds are simply stuck |
| 15 | Recovery scan: run whenever never-completed, explicit outcome, retried connect, public re-scan | Wipe-and-reopen retry loop in wallet import |
| 16 | Expired-VTXO semantics: exit viability, re-issue policy, explicit state | Users seeing "spendable" balance they can't move |
| 17 | Spent-reason on recovery/VTXO state (`sweptAtExpiry` etc., §1.9) — partly: v0.26.0 adds `ExitState.vtxoSwept(spentInputs:)` and `ExitError::VtxoSwept` for exits; the recovery-mailbox spent reason is still open | Silent, inexplicable balance shrinkage after seed import |
| 18 | Delegated refresh: selection excludes live participations; cancel for `NonInteractivePending`; re-delegation self-heal (§2.7) — (a) partly and (c) shipped in bark 0.9.1 (#2885: the planner leaves out only the inputs of *frozen* participations, within 12 blocks of their height or already next-round, and pulls the rest of the must and should set into any next-round refresh; it re-plans a lost input on the next flush); (b) still open, `try_cancel` bails for `NonInteractivePending` at `bark-0.9.1` | Guard C exclusion + near-expiry safety valve in `RefreshExclusion` |
| 19 | ~~`ExitClaimTransaction.vtxoIds` / `skippedVtxoIds` — which ids the claim PSBT actually contains (§1.3 addendum)~~ ✅ shipped in v0.26.0, one release after the ask; adoption is our Track B | Claim links recorded for VTXOs bark skipped |
| 20 | Mailbox checkpoint time on received movements (`received_at`, §1.10) | Activity rows dated by when the phone synced, not when the payment arrived |
| 21 | Check already-known before validating a received arkoor VTXO (§2.8) | Minutes of per-message chain fetches on the first sync after recovery |
| 22 | First sync after recovery skips the arkoor messages recovery already stored (§2.8) | The full-history replay after every seed import |
| 23 | Single-flight `sync_mailbox` (§2.8) | Doubled mailbox work and the "Checkpoint not advanced" error storm |
| 24 | Payment hash on `LightningSendStatus.unknown` for address, LNURL and offer sends (§2.9) | A "could not confirm this payment" message for a payment that settled during bark-ffi's own state read |
| 25 | Dust consolidation (added 2026-11-30): when the must-refresh set is under `VTXO_DUST`, pad it with another spendable VTXO instead of failing every round ("vtxo amount must be at least 0.00000330 BTC"); and a scheduled-refresh helper that picks the latest safe height and folds sub-dust coins in. A wallet fed 1–3 sat VTXOs hourly (Bitaxe via Arkpool) accumulates ~720 unspendable inputs a month otherwise. Half shipped in bark 0.9.1 (#2885): the latest-safe-height helper exists (the planner in `bark/src/refresh/`) and expired dust rides along as must-refresh riders; unexpired dust still fails every flush, see ask 27. | `RefreshSchedule.plan` in the app: dust rides along with a real VTXO's scheduled refresh; expired dust pulls the smallest real VTXO into the next round (`Features/Scheduled_Refresh.md` §3.11) |
| 26 | `allowLightningSendToExit(paymentHash:)` and the lock holder on `Vtxo` (§2.10, added 2026-12-09) | Locked VTXOs excluded from the forced move with no way to say what holds them or to exit a stuck Lightning send's HTLCs |
| 27 | A dust floor in the scheduled-refresh planner (§2.11, added 2026-12-11 at `bark-0.9.1`): sub-330-sat clusters ride along or are held back instead of failing every flush | The app-side dust fold-in in `RefreshSchedule.plan` (ask 25's second half) |
| 28 | The `FlushReport` across the FFI, at least `stale` and `unrefreshable` (§2.12, added 2026-12-11) | Nothing yet: the two "exit these VTXOs" classes are invisible to the app |
| 29 | A real open-time probe or no `[OPEN] Server connection FAILED` line (§2.13, added 2026-12-12): `ark_info()` reads a cold lazy cell, so the warning fires on nearly every open | The app's launch Step 1 `reconnectServer` right after open; the line is ignored |
| 30 | Connect and TLS handshake timeouts on the Ark server connection; `stop_daemon_wait()` that does not wait out a hanging dial (§2.15, added 2026-12-22) | The wait limits in `WalletManager+ServerWait`; any workaround for the shutdown hang |
