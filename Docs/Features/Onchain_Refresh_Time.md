# Onchain Refresh Time

**Status:** Part 1 (the Activity spinner ends with the Ark data) DECIDED
2026-12-22, built, phone check passed the same day. Part 2 (one onchain sync
per refresh) DECIDED and built 2026-12-22, phone check passed (§4): this is the design pass that `Initialization/Launch_Performance.md` §1 asked for.

## 1. Where the time goes

A full refresh syncs the onchain wallet in Step 2c, then again in Step 3
through `OnchainHistorySyncer.syncUntilStable`. The launch log of 2026-12-22
(`Docs/debug_logs.txt`, signet, 10 movements):

| Step | Seconds |
|---|---|
| 1 handshake | 1.7 |
| 2a Ark sync, 2b publish | 1.4 |
| 2c onchain sync | 6.7 |
| 3, with "stabilized after 2 sync round(s)" | 19.0 |
| 3.1 and 4 | 0.2 |

| # | Claim | Label | Evidence |
|---|---|---|---|
| C1 | A pull runs at least two onchain syncs | verified | `performRefreshSteps` Step 2c, then `getOnchainTransactions()` |
| C2 | The first pass after a launch runs at least three if the wallet has onchain history | verified | `knownOnchainTxids` is in memory and starts empty, so round 1 never matches; the log shows 2 rounds |
| C3 | One sync asks esplora about every revealed address, then recent txids, then unspent outputs, 4 requests at a time | verified | `bark-0.9.3`, `bark/src/onchain/bdk.rs` `sync`, `PARALLEL_REQS`; phases read in `bdk_esplora` 0.22.3 |
| C4 | bark's Ark sync never syncs the onchain wallet, and takes its lock only to record the funding transaction of a new board | verified | `bark-0.9.3`, `Wallet::sync`; `record_funding_tx` in `actions/board.rs`, `board_legacy.rs`. First written as "never takes the lock", which the review disproved |
| C5 | bark's daemon syncs the same onchain wallet on its own interval, behind the same lock | verified (the effect on the 19 s is not measured) | `run_sync_processes` in `bark/src/daemon/mod.rs`; may explain part of the 19 s |
| C6 | Within 30 s of the last fetch, `OnchainTransactionService.refreshTransactions()` returns its cache and fetches in a task nobody awaits; no merge follows, so a new onchain row stays off Activity until a later merge | verified | `cacheManager` timeout, `refreshInBackground` |
| C7 | The onchain sync does not decide which receive address is shown | verified | `markAddressAsUsed` has one caller, the Ark movement upsert (`TransactionService+AddressLinking`) |

## 2. Part 1: the Activity spinner ends with the Ark data

- `refreshHasPublishedArkData` is set after Step 2b if the handshake
  succeeded and the Ark sync finished in time, and cleared when the pass ends.
- `refreshOrReopen(returnsOnArkData: true)` returns at that point. The pass
  runs on, and the balance card keeps its wave to the end (DECIDED
  2026-10-14, unchanged).
- A pull while the pass is still on its onchain steps would only join it, so
  it makes its own handshake, Ark sync and publish
  (`syncArkBesideOnchainSteps`). A failed handshake shows "disconnected", and
  the running pass does not overwrite that (`dialFailureBesidePass`).
- The reopen after a launch without internet ends the pull the same way.

| Caller of `refreshOrReopen` | Status |
|---|---|
| `TransactionList_iOS`, `ActivityView_iOS` pulls | changed |
| `BalanceView_iOS` pull | exempt: shows the onchain balance, waits as before |
| Connection sheet "Try again" | exempt: the ruling was about the pull |
| `reconnectIfNeeded` | exempt: no one is watching a spinner |
| direct `refresh()` calls (exit, pending rounds, wallet view, refresh sheet, mailbox push) | exempt: not the Activity pull |

Accepted: a new onchain transaction can appear seconds after the spinner has
stopped. Within 30 s of the last fetch it can stay away longer (C6); that
defect is older than this change and Part 2 item 3 removes it.

Not solved: Step 2b reads the Ark balance through bark, which asks Esplora for
the chain tip. With a silent Esplora the pull still waits (already open in
`Offline_Experience.md` §2.3).

Verification: see the build record in §4.

## 3. Part 2: one onchain sync per refresh (DECIDED 2026-12-22)

```
Step 2a/2b  unchanged
Step 2c     load addresses, then the history loop (the only onchain sync)
Step 3      balances, Ark movements, onchain history (local read plus block
            times), block height, fee rate
```

1. **`syncOnchain()` runs the history loop, and reading the history no longer
   syncs.** First built as one call in Step 2c; the review showed that the
   balance then also waited for one block-time request per block.
2. **Load addresses before the loop.** A fresh import has nothing to scan
   until an address is revealed (contract rule 7). C7 is why nothing else
   depends on the old order.
3. **Remove the 30 s cache in `OnchainTransactionService`.** With the bare sync
   gone, C6 would let a second pull within 30 s finish without any awaited
   onchain sync. The full refresh is the service's only caller (swept
   2026-12-22) and passes never overlap, so there is also no older fetch to
   join. The plan first said "bypass"; nothing else used it.
4. **Seed `knownOnchainTxids` from bark's database** (`transactions()`, a
   local read) before the first sync of a session. If the set is the same
   after the sync, that sync applied no new transaction and so revealed no
   new address: the loop's existing stop rule. An interrupted discovery
   still finishes, because the next sync covers every address revealed so
   far (derived).
5. **The balance is read after the loop.** That replaces the extra re-read
   that guards against the mid-discovery overcount (2026-08-13). A walk that
   fails halfway or hits five rounds still leaves one, as before. Otherwise no read in
   the pass itself runs beside the loop any more. A notification or a late Ark
   sync can still read between rounds, as today; Step 3 corrects it.

Expected: a pull goes from two syncs of ours to one, a launch from three to
one. A fresh import still loops until stable. The time saved on a launch may be
less than two thirds, because the daemon's own sync shares the lock (C5):
measure before promising a number.

To check while building: a failed sync must still leave the last known list
and balance on screen; contract rules 7 and 7c describe the old order and
need new text (rule 7 also says the sync marks
addresses used, which C7 contradicts); the composed `sync()` and its callers stay as they are.

Verification: scoped suites, a test for the seeded first round and one for
the cache bypass, adversarial pass (money display, startup order), full
suite, then a phone (§4). An import runs bark's full scan first, so it normally
needs one round; the multi-round walk matters only when that scan failed, and
only unit tests cover it.

Not in this plan: the cost of a single sync (C3) is bark's. Worth asking
Second for more parallel requests, or fewer checks of old used addresses.
Skipping the sync when no new block arrived is rejected: it would hide
unconfirmed deposits.

## 4. Build record

**Part 1, 2026-12-22.** `fault-class-reviewer` pass on the uncommitted diff.
Fixed: a pull beside the onchain steps made no handshake and could end as if
fresh on a dead connection (F2); the reopen path kept the long spinner (F3); it
could get the 10-minute limit during a first import (F5); an Ark sync cut off by
its limit counted as published (F6); a test that could not fail (F8); C4 and the
"local reads" comment (D1, F1). Accepted: a publish beside the pass can clear an
onchain balance error it has just recorded, until the next refresh (F7). The
fixes had no second reviewer.

Executed: `ServerWaitTests` with two new tests, then the full mobile suite after
the fixes, 987 tests passed.
Phone check passed 2026-12-22 (Christoph): a pull, a second pull right after
it, a pull with the network cut during the wave, and a pull after a launch
without internet. Reported by hand, no log or timing captured.

**Part 2, 2026-12-22.** `fault-class-reviewer` pass on the uncommitted diff and
on `e9154c0`. Fixed: the balance waited for the block times (F1); in `e9154c0`,
a dial beside the pass that gave up late could write "disconnected" over a newer
handshake, or land after the reconnect watcher had already looked (F2); the new
test missed a second bare sync (F3); the reopen path ignored a failed handshake
(F6); a pass went on reading after its wallet was closed in Step 2c (F7).

Re-check of the fixes: after a failed sync the history was still read, which
would have saved degraded confirmation data over good rows (N1) and waited for
every block time (N2); now it is skipped, as before the change. Overlapping
dials are counted (N3). These last fixes had no further review.

Executed: the full mobile suite (992 tests). Signet wallet simulator (iPhone
17e, Debug, unattached, 10 onchain transactions), three launches before the last
fixes: one sync round each, 2.07 s; the onchain balance was read right after it;
the history followed 2.4 s later, most likely the block times. Handshake to "wallet
ready" took 9.5 to 13.5 s. A launch before that got no answer to its first
handshake within 10 s and showed disconnected; cause not looked into.

Phone check passed 2026-12-22 (Christoph, signet, 52 onchain transactions).
From the export: the pass ran one sync round at launch (11.8 s) and one on the
pull (5.6 s). On the pull the Ark data was in 3.2 s after the first log line,
the whole pass took 9.6 s. By hand, no log: confirmations unchanged after a pull
without network; Savings balance and history right after an import.

The same export shows a second onchain sync beside the launch pass (14.4 s,
from a caller of the composed `sync()`; `BalanceView_iOS` `.task` is the likely
one, not proven). It held the wallet lock, so the pass's onchain balance came
5.4 s after its own sync had ended. Filed in the backlog, PROPOSED.

Next lever, filed in the backlog (Tier 4 Startup): block times are kept in memory only, so every launch
fetches them again, one request per block.

## 5. Opening Balance (DECIDED and built 2026-12-23)

`BalanceView_iOS` ran the composed `sync()` each time it opened and published
nothing from it. It now calls `refreshUnlessLoading()`: nothing while the wallet
is loading, otherwise a normal refresh, which updates both cards. This replaces
the 2026-10-14 ruling for this one caller; `ReceiveViewModel`,
`ExitStatusDetailView_iOS` and the desktop views keep `sync()`.

Executed: a test for both cases, the full mobile suite (995 tests). No
adversarial pass (view-level change). Phone export 2026-12-23: Balance was open
during the launch's Step 2c and started no second refresh. Inconclusive for the
sync count, because the export was made about 5 s into the onchain sync. Second
export the same day, passed: Balance open from before the refresh to its end,
one `refresh()`, one "stabilized after 1 sync round(s)", and the onchain balance
2 ms after the sync.

That launch sync took 12.0 s; the two pulls on 2026-12-22 took 5.4 and 5.6 s
with the same wallet. A likely reason is bark's own sync at the wallet open,
which holds the same lock (C5). Not measured: the export has no line for it.
