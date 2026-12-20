# Transaction Upsert Duplicates

**Status:** DONE 2026-12-20 (both items; see §2). Found by the 2026-10-12
adversarial pass on the orphan-log fix; the sibling "Tag and contact lookups
answer by txid, not by row" (PLAUSIBLE, code-review 2026-10-21) kept its own
short entry in the backlog and keyed off cause (b) below.

Moved verbatim from `Open_Follow_Ups.md` on 2026-11-10 (backlog hygiene pass, relocation only; the open entry is now a stub pointing here).

## 1. The upsert deletes mirrored rows

- [x] **The transaction upsert deletes duplicate `PersistentTransaction`
  rows itself** (`TransactionService+Upsert.swift`,
  `buildExistingTransactionDictionary`: `modelContext.delete` + save on a
  repeated txid, on both the full-list and the notification path). The row
  is CloudKit-mirrored and cascades to tag and contact assignments, so the
  dedupe silently drops one side's assignments; contract rule 23 reserves
  mirrored-row deletion for `WalletDataCleanupService`. Where duplicates
  come from: (a) `processSingleMovement` is not routed through
  `taskManager`, so a notification upsert can insert `movement_N` inside one
  of the full-list upsert's suspension points and the full pass, working from
  its pre-suspension snapshot, inserts `movement_N` again (PLAUSIBLE, not
  reproduced; the 2026-10-09 log shows "0 new" on every full pass); (b) two
  devices each creating the same movement row and CloudKit merging both.
  Fix shape: merge assignments onto the survivor before deleting, or route
  the notification path through the same task key and keep the first row.
  Found by the 2026-10-12 adversarial pass on the orphan-log fix; test that
  would settle (a): interleave a single-movement upsert inside a full-list
  upsert at its first `await`.

## 2. Fix (2026-12-20)

- Cause (a): `TransactionService.processSingleMovement` and
  `performRefreshTransactions` both run the upsert under
  `taskManager.executeFresh(key: TransactionService.upsertTaskKey)`, which
  drains the in-flight upsert before running its own, so a notification
  movement can no longer be inserted inside a full pass's suspension
  points. The keys "transactions" and "movement-upsert" are independent;
  the adversarial pass walked the upsert's reachable set for re-entry
  (none) and confirmed FIFO chaining.
- Cause (b): `buildExistingTransactionDictionary` sorts by `date`, keeps the
  earliest row and calls `TransactionService.mergeDuplicate(_:into:)` before
  deleting the other: tag and contact assignments the survivor lacks are
  re-pointed (a nil tag or contact relation, possible mid-import, moves
  too), notes fill an empty survivor. Still a mirrored-row delete inside
  the upsert (rule 23 sweep entry, Tier 4); only the primary runs the
  upsert (`getMovements` needs the handle, the listener starts in
  `initializePrimaryMode`), so no two devices fold the same pair.
- Sibling: `liveTagAssignments` / `liveContactAssignments` fetch on
  `transaction?.persistentModelID` instead of `txid`.
- Tests: `TransactionDuplicateRowTests` (row-keyed accessors; fold keeps
  both sides' assignments, a shared tag once, the notes, and leaves no
  assignment pointing at the deleted row). The interleave test the entry
  asked for is not written: the serialization is by construction and the
  direct `upsertTransactionsFromServerData` entry point bypasses the key.
- Not verified: a real CloudKit merge producing the pair, the fold during
  an in-progress import, the `persistentModelID` predicate against the
  on-disk store (in-memory only).
