# Documentation Inventory & Modernization Plan

**Last Updated:** September 27, 2026
**Total Documentation Files:** 228 (105 living, 123 archived)
**Purpose:** Comprehensive inventory of all documentation to guide modernization efforts

---

## Executive Summary

### Overview Statistics

| Category | Count | % of Total |
|----------|-------|------------|
| Root-level files | 19 | 10% |
| Archive (historical) | 71 | 38% |
| Send feature | 12 | 6% |
| Initialization docs | 7 | 4% |
| Migrations (Bark FFI) | 10 | 5% |
| Address history | 4 | 2% |
| Other subdirectories | 49 | 26% |
| **TOTAL** | **185** | **100%** |

### Documentation Health

- **Total Lines:** ~56,811 lines across all files
- **Average File Size:** ~304 lines
- **Largest File:** LIVE_ACTIVITY_EXIT_PROGRESSION_PLAN.md (2,160 lines)
- **Most Recent Updates:** Startup_Wallet_Detection_Plan.md (Jul 7), RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md (Jul 6), Previewable_Models_Extraction_Plan.md (Jul 1)
- **Trend since last inventory (May 7):** +30 files. Growth is almost entirely large root-level plan documents. The root directory is getting worse, not better (46 → 53 files), even though several subdirectories were successfully consolidated.

### What Changed Since the May 7 Inventory

**Consolidations completed:**
- `Payment destination selection/` reduced 4 → 2 files; the new `Payment_Destination_Selector.md` (2026-06-25) consolidates IMPLEMENTATION_SUMMARY, QUICK_REFERENCE, and the flow diagram.
- `Send/` reduced 23 → 18 files (SENDVIEW_INTEGRATION_SUMMARY, SENDVIEW_ARCHITECTURE, SENDVIEW_QUICK_REFERENCE, SENDVIEW_TEST_SCENARIOS, SENDVIEW_FLOW_DIAGRAMS removed).

**New content:**
- `Migrations/` directory (10 files) — structured per-version Bark FFI migration docs. This is a good pattern; future migrations should follow it.
- ~16 new root-level docs, mostly implementation plans (device migration, live activity, LNURL-pay, read-only mode, wallet backup, VTXO refresh, relay auth refresh, previewable models) plus analyses (Lightning fee estimation, linked devices/VTXO sync).
- `Features/Send_Metadata.md` (1,088 lines) + phase 0 completion doc.
- `Initialization/Startup_Wallet_Detection_Plan.md` — active hardening work (Phases 1–4 done as of Jul 7).

**Moved:** `Movement_Onchain_Linking.md` now sits at root instead of `Movements/`.

---

## Critical Issues Identified

### 1. Root-Level Plan Document Sprawl (HIGH PRIORITY)

The dominant new problem. Implementation plans get created at root, the work ships, and the plan stays at root with a stale "Planning" status. Current root-level plans and their real status:

| File | Doc Says | Actual Status |
|------|----------|---------------|
| ~~`READ_ONLY_MODE_IMPLEMENTATION_PLAN.md`~~ | — | ✅ Archived 2026-07-09, distilled into `Features/Read_Only_Mode.md` |
| ~~`MANUAL_PRIMARY_DEVICE_ASSIGNMENT.md`~~ | — | ✅ Archived 2026-07-09, covered by `Features/Read_Only_Mode.md` |
| ~~`LNURL_PAY_IMPLEMENTATION_PLAN.md`~~ | — | ✅ Archived 2026-07-09, distilled into `Features/LNURL_Pay.md` |
| `LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS.md` | ✅ Complete | Done — valuable architecture content, keep but consider Architecture/ |
| `DEVICE_MIGRATION_IMPLEMENTATION_PLAN_REVISED.md` | Planning | Supersedes non-revised version |
| ~~`DEVICE_MIGRATION_IMPLEMENTATION_PLAN.md`~~ | — | ✅ Archived 2026-07-08 (superseded by REVISED) |
| ~~`LIVE_ACTIVITY_EXIT_PROGRESSION_PLAN.md`~~ | — | ✅ Archived 2026-07-09 (shipped 2026-05-12) |
| ~~`VTXO_REFRESH_LOGIC_PLAN.md`~~ | — | ✅ Archived 2026-07-09 (shipped 2026-04-24) |
| ~~`WALLET_BACKUP_PLAN.md`~~ | — | ✅ Archived 2026-07-09 (shipped 2026-05-07) |
| `RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md` | Plan | Active (Jul 6) — keep at root for now |
| `Previewable_Models_Extraction_Plan.md` | Active | Paused mid-refactor (Phase 3b next) — keep |
| ~~`PASSKEY_INTEGRATION_PLAN.md`~~ | — | ✅ Archived 2026-07-09, not pursued (decision: no benefit) |
| ~~`PASSKEY_INTEGRATION_PLAN_REVIEW.md`~~ | — | ✅ Archived 2026-07-09 with the plan |

### 2. Device Registry Documentation Redundancy — ✅ RESOLVED 2026-07-08

Was seven root-level files for one completed feature. Archived the 3 phase summaries, the intermediate `DEVICE_REGISTRY_COMPLETE.md` snapshot, and the race-condition fix (Step 4). Remaining at root: `Device_Registry_Reference.md` (renamed from DEVICE_REGISTRY_QUICK_REFERENCE 2026-07-08) and `DEVICE_REGISTRY_ALL_PHASES_COMPLETE.md`.

### 3. Non-Documentation Files at Root — ✅ MOSTLY RESOLVED 2026-07-08

- ~~`Exit_Transaction_Status_History.md` and `Exit_Transaction_Status_State.md`~~ — moved to `Data samples/` (Step 1).
- ~~`PASSKEY_INTEGRATION_PLAN_REVIEW.md` is a pasted conversation transcript~~ — ✅ archived with the passkey plan (Step 15, 2026-07-09).

### 4. Long-Standing Misplaced/Historical Files — ✅ ARCHIVAL HALF RESOLVED 2026-07-08

The archival items (Steps 5–10) are done:
- ~~`FFI initial integration/` (6 files)~~ → Archive/Implementations/
- ~~`Contacts/` migration docs (5)~~ → Archive/Implementations/Contacts/
- ~~`Initialization/` fix/tracing docs (9)~~ → Archive/Fixes/
- ~~`Movements/` + `Address history/` phase docs (8 + 1 fix)~~ → Archive/Implementations/ + Fixes/
- ~~`Send/` bug-fix docs (4)~~ → Archive/Fixes/

Still pending (reorganization, Steps 16–23):
- BIP39 docs (3), `ACCESSIBILITY.md`, `SCRATCH_CARD_IMPLEMENTATION.md`, `INTRO_VIDEO_PLAYER_GUIDE.md`, `SIGNET_FAUCET_IMPLEMENTATION.md` → Features/
- `BarkTypes.md` → API/; `CloudKitSyncImplementation.md` → CloudKit/

### 5. Unclear Which Doc Is Current

- ~~**Movements:** `movements.md` (root, bark movement system reference) vs `Movements/` directory vs `Movement_Onchain_Linking.md` (root). Three homes for one topic.~~ ✅ Consolidated into `Movements/` 2026-07-09 (Step 21).
- ~~**CPFP:** `cpfp_package_relay_solution.md` + `bark_issue_cpfp_package_relay.md` (root) vs `BDK/CPFP-Implementation-Plan.md`.~~ ✅ Resolved 2026-07-09 (Step 22): both root docs archived to `Archive/Fixes/`; the BDK plan's status corrected to Superseded — the whole custom CPFP path is dead code since the switch to Bark's built-in onchain wallet.
- ~~**Tags:** `tags-view-architecture.md` (root, Dec 2025) vs `Features/Tag_System.md`.~~ ✅ Resolved 2026-07-09 (Step 23): `Features/Tag_System.md` rewritten against the code as the single tag reference (it had drifted badly — claimed soft delete, 8 default tags, CloudKit sync as "future"); the view-architecture doc's lasting content merged in, original archived to `Archive/Implementations/`.
- ~~**Bark 0.10→0.11.3 migration:** README said "📝 Planning" though the migration shipped.~~ ✅ Status corrected 2026-07-08.

---

## Small-Steps Refinement Backlog

Each step is intentionally small (one commit, 15–30 min). Work top to bottom; update this doc's Update History as steps complete.

> **Note on moving files (updated 2026-09-27):** Docs now live at the repo root (`Docs/`), outside every Xcode synchronized folder, so they belong to no target and are never copied into a bundle. Moving, renaming and deleting docs needs no Xcode membership pass and no `project.pbxproj` change. The old "keep basenames unique across `Docs/`" rule (the ArkeDesktop resource copy flattened paths and collided on duplicate names) is retired — it only applied while Docs sat under `Shared/`. Docs are not shown in the Xcode navigator; browse them on disk.
>
> **Note on renaming (added 2026-07-08):** When a step moves a *living* doc (reorganization Steps 16–23, or converting a completed plan to a feature doc), rename it to `Title_Case_With_Underscores.md` in the same `git mv` — e.g. `SIGNET_FAUCET_IMPLEMENTATION.md` → `Features/Signet_Faucet.md` — and fix inbound links in the same pass. Files headed to `Archive/` keep their original names (not worth the churn). Use `git mv` for case-only renames; plain `mv` misbehaves on the case-insensitive filesystem.

### Quick wins (mechanical, no judgment needed)

- [x] **Step 1:** ✅ 2026-07-08 — Moved `Exit_Transaction_Status_History.md` + `Exit_Transaction_Status_State.md` to `Data samples/`; updated the reference in `Movement_Onchain_Linking.md`.
- [x] **Step 2:** ✅ 2026-07-08 — Archived `DEVICE_MIGRATION_IMPLEMENTATION_PLAN.md` with a superseded-by note pointing to `_REVISED`.
- [x] **Step 3:** ✅ 2026-07-08 — Updated `Migrations/Bark-0.10.0-to-0.11.3/README.md` status to Completed (verified via 04-completion-report.md: build green, runtime smoke tests pending).
- [x] **Step 4:** ✅ 2026-07-08 — Archived DEVICE_REGISTRY_PHASE1/2/3_SUMMARY, DEVICE_REGISTRY_COMPLETE (intermediate snapshot), and DEVICE_REGISTRATION_RACE_CONDITION_FIX. Kept `Device_Registry_Reference.md` (renamed 2026-07-08) + `DEVICE_REGISTRY_ALL_PHASES_COMPLETE.md` at root. Fixed references in Initialization/ and Security device separation/ docs; updated Archive/readme.md index.
- [x] **Step 5:** ✅ 2026-07-08 — Moved `FFI initial integration/` (6 files) to `Archive/Implementations/FFI initial integration/`; directory removed.

### Archival passes (one directory per step)

> Steps 5–10 were executed together on 2026-07-08, after first restructuring `Archive/` into `Migrations/`, `Implementations/`, and `Fixes/` category folders (commit "Restructure Docs/Archive…"). Multi-file batches kept topic subfolders under `Implementations/`, which also resolved the `PHASE_3_COMPLETE.md` name collision between Movements and Address history.

- [x] **Step 6:** ✅ 2026-07-08 — Archived `Movements/PHASE_1..4_COMPLETE.md` (4 files) to `Archive/Implementations/Movements/`. Kept MOVEMENT_SYSTEM_COMPLETE, TRANSFER_TYPE_IMPLEMENTATION, FEE_DISPLAY_FIX; updated phase-doc references in MOVEMENT_SYSTEM_COMPLETE.
- [x] **Step 7:** ✅ 2026-07-08 — Archived `Address history/` PHASE_3_* (4 files) to `Archive/Implementations/Address history/` and FIX_REDECLARATION_ERRORS to `Archive/Fixes/`. Kept plan, guide, status, quick reference; updated references in ADDRESS_IMPLEMENTATION_STATUS.
- [x] **Step 8:** ✅ 2026-07-08 — Archived the 9 completed fix/tracing docs to `Archive/Fixes/`. Kept INITIALIZATION_FLOWS, REVIEW, STARTUP_WALLET_DETECTION_PLAN (active), WALLET_CREATION_ISSUES(_OVERVIEW). **ISSUE_1/ISSUE_2 kept in place** — both say "root cause identified, ready for implementation" (Dec 2024); whether their fixes shipped needs code verification before archiving (folded into Step 25's review).
- [x] **Step 9:** ✅ 2026-07-08 — Archived all 5 `Contacts/` migration docs to `Archive/Implementations/Contacts/`; directory removed (will be recreated by Step 20's living docs).
- [x] **Step 10:** ✅ 2026-07-08 — Archived the 4 `Send/` bug-fix docs to `Archive/Fixes/`; updated the reference in CLIPBOARD_BANNER_ENHANCEMENT.

### Completed-plan cleanup (verify status, then archive or convert)

- [x] **Step 11:** ✅ 2026-07-09 — Archived `READ_ONLY_MODE_IMPLEMENTATION_PLAN.md` to `Archive/Implementations/`; distilled current behavior into new `Features/Read_Only_Mode.md` (also covers Step 12's role switching). Fixed 4 inbound references in 3 docs.
- [x] **Step 12:** ✅ 2026-07-09 — Archived `MANUAL_PRIMARY_DEVICE_ASSIGNMENT.md` to `Archive/Implementations/` (no inbound links); its demote/promote flows are covered by `Features/Read_Only_Mode.md` § Switching the Primary Device.
- [x] **Step 13:** ✅ 2026-07-09 — Verified LNURL-pay shipped (2026-05-30; LNURLResolver, `.lnurl` in ArkéUI AddressFormat, payment execution, tests all present). Archived the plan to `Archive/Implementations/`; distilled current behavior into `Features/LNURL_Pay.md` — notably, since Bark 0.11 the LNURL flow runs natively via `payLnurl`, superseding the plan's app-side invoice handling. Updated 2 references in the Bark 0.11.3 migration docs.
- [x] **Step 14:** ✅ 2026-07-09 — All three verified shipped and archived to `Archive/Implementations/` with archive notes: Live Activity (2026-05-12; all planned files exist in Shared + ArkeWidgets, plan's checklist was just never ticked), VTXO refresh logic (2026-04-24; `BalanceRefreshStatusViewModel` implements the ppm-free-window design as written), wallet backup (2026-05-07; `WalletBackupService` — note the DB is `bark.sqlite`, not the plan's `db.sqlite`). Fixed 1 inbound reference in DEVICE_MIGRATION_IMPLEMENTATION_PLAN_REVISED.
- [x] **Step 15:** ✅ 2026-07-09 — Archived `PASSKEY_INTEGRATION_PLAN.md` + `_REVIEW.md` to `Archive/Implementations/` with "not pursued" notes. Decision (Christoph): passkey integration doesn't bring enough benefit; no revival planned. Updated the 1 inbound reference (LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS related-docs list).

### Reorganization (move to proper homes)

- [x] **Step 16:** ✅ 2026-07-09 — Consolidated the 3 BIP39 docs into new `Features/BIP39.md` (git mv of INTEGRATION_GUIDE preserves history; QUICK_REFERENCE was a subset, TROUBLESHOOTING's lasting content folded in). Rewritten against the code: the old guides documented a `Mnemonic`/`Entropy` API the anquii/BIP39 library doesn't have, and claimed 24-word phrases while the app generates 12-word (128-bit). Deleted originals per policy (content merged). No inbound links existed.
- [x] **Step 17:** ✅ 2026-07-09 — Moved `BarkTypes.md` → `API/Bark_Types.md` (fixed 3 inbound references in the 2 BDK docs) and `daemon-functionality.md` → `API/Bark_Daemon.md` (no inbound links; chose API/ since it describes the Bark library's daemon, not app architecture; added a proper title heading).
- [x] **Step 18:** ✅ 2026-07-09 — Moved `CloudKitSyncImplementation.md` → `Architecture/CloudKit_Realtime_Sync.md` (doc covers the real-time NotificationCenter sync pattern); fixed the 1 inbound reference in LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS.
- [x] **Step 19:** ✅ 2026-07-09 — Moved to `Features/` with convention renames: `Accessibility.md`, `Intro_Video_Player.md`, `Scratch_Card.md`, `Signet_Faucet.md`. No inbound links existed.
- [x] **Step 20:** ✅ 2026-07-09 — Recreated `Contacts/` with `Default_Contact.md` + `Contact_Address_Deletion.md` (renamed from DEFAULT_CONTACT_IMPLEMENTATION / CONTACT_ADDRESS_DELETION_LOGIC); moved `WALLET_FIRST_INITIALIZATION.md` → `Initialization/Wallet_First_Initialization.md` (updated its mention in STARTUP_WALLET_DETECTION_PLAN, whose "this folder" note is now accurate).
- [x] **Step 21:** ✅ 2026-07-09 — Consolidated movements docs into `Movements/`: `movements.md` → `Movements/Bark_Movements.md` (convention rename; also avoids a resource-copy basename clash with `Data samples/Movements.md`), `Movement_Onchain_Linking.md` moved as-is. Cross-linked the Movements/ docs; updated 3 mentions in MOVEMENT_SYSTEM_COMPLETE and the `Data samples/` path in Movement_Onchain_Linking.
- [x] **Step 22:** ✅ 2026-07-09 — Verified the CPFP situation in code: the custom path (`BDKCpfpHelper`/`BDKOnchainWallet`) was implemented but abandoned — since the Bark 0.11 bindings update the app uses Bark's built-in BDK onchain wallet, which handles CPFP package broadcast internally; the custom files are now dead code. Archived both root docs to `Archive/Fixes/` with notes; corrected `BDK/CPFP-Implementation-Plan.md` status to Superseded. No inbound links existed.
- [x] **Step 23:** ✅ 2026-07-09 — Resolved the tags doc split: rewrote `Features/Tag_System.md` against the code (permanent delete not soft delete, 9 default tags incl. Balance system tag, CloudKit sync implemented, TagModel in ArkéUI, `PersistentTransaction`, fee-aware statistics, no TagService environment injection) and merged in the view-layer architecture from `tags-view-architecture.md`, which was archived to `Archive/Implementations/` with a note. No inbound links existed.

### Content consolidation (larger, do last)

- [x] **Step 24:** ✅ 2026-07-09 — Merged the 3 Send/ architecture docs into `Send/SendView_Architecture.md` (git mv of SENDVIEW_OVERVIEW preserves history; the two REFACTORING docs deleted, content merged). Rewritten against the code: SendViewModel is now 11 files in `Shared/Views/Send/SendViewModel/`, flow views live in `Flows/`, `AmountInputSection` moved to ArkéUI, iOS clipboard check is now explicit-paste (not on-appear), and SendView_iOS gained QR camera scanning. Fixed 1 inbound link in PAYMENT_DESTINATION_SELECTOR + 1 mention in SENDVIEW_MIGRATION_CHECKLIST.
- [x] **Step 25:** ✅ 2026-09-27 (partial) — archived `BEFORE_AFTER_COMPARISON` (AddressValidator refactor, shipped), `NETWORK_MISMATCH_UX_CHANGES` (describes the removed `ClipboardAddressBanner`), `FIX_DATABASE_ERROR_AFTER_DELETION` and `Fee-Calculation-Analysis` (both resolved). Kept for the rename pass (Step 27): `DataVersionObservation` (→ Architecture/, pattern still live in 13 files), `process-state-service-implementation` (→ Architecture/, `ProcessStateService` exists; drop the gone `OngoingUnilateralExit`), `BitcoinFormatter-Locale-Guide` (→ Localization/), `APNS_MAILBOX_SPEC` → became `API/Relay_Registration_API.md` the same day.
- [x] **Step 26:** ✅ 2026-09-27 — `README.md` rewritten against the living tree (start-here section, Bark section, Migrations/, all Features, Localization, Archive pointer, naming policy).

### 2026-09-27 archive pass (Steps 25–26 + verify-then-archive backlog)

All 47 candidates below were checked against the code first (identifiers grepped; fixes confirmed present; superseding living doc named) — 24 markdown links were repointed automatically, plain-text mentions by hand. Living 152 → 105, Archive 71 → 123.

- **Root → `Archive/Implementations/`:** RELAY_AUTH_BACKGROUND_REFRESH_PLAN (shipped; Phase 1 of `Features/Background_Execution.md`), LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS, DEVICE_REGISTRY_ALL_PHASES_COMPLETE, DEVICE_MIGRATION_IMPLEMENTATION_PLAN_REVISED (superseded by `Architecture/Multi_Device_Design.md`; `emergencyTakeoverAsPrimary`/`MigrationType` gone), PAYMENT_DESTINATION_SELECTOR_README (superseded by the 2026-06-25 rewrite), NETWORK_MISMATCH_UX_CHANGES, BEFORE_AFTER_COMPARISON. **→ `Archive/Fixes/`:** Fee-Calculation-Analysis, FIX_DATABASE_ERROR_AFTER_DELETION.
- **`Initialization/`:** the four Dec 2024 wallet-creation issue docs → `Archive/Fixes/Wallet creation/` (Issue 1 fix present: `registerDeviceIfNeeded` in both MainViews; Issue 2's code path rewritten — `getCurrentReceiveAddress` returns a persisted address first). INITIALIZATION_FLOWS (its linking flow was removed June 2026) + REVIEW → `Archive/Implementations/Initialization/`. Folder is now `Launch_Sequence_Contract`, `Wallet_First_Initialization`, `STARTUP_WALLET_DETECTION_PLAN` (active, accurate; rename pending).
- **`Movements/`:** MOVEMENT_SYSTEM_COMPLETE + TRANSFER_TYPE_IMPLEMENTATION → `Archive/Implementations/Movements/`; FEE_DISPLAY_FIX → `Fixes/` (`onchainFeeSat` in 23 files). Folder is now the two references.
- **`Security device separation/` (6) → `Archive/Implementations/`** as a folder. The SecurityService/registration split still holds in code, but the "device-scoped keychain" premise does not (seed is a synchronizable iCloud Keychain item); `Multi_Device_Design.md` is the living model. Optional: merge a short responsibility-split section into it.
- **`Send/` (11) → `Archive/Implementations/SendView/`.** `ClipboardAddressBanner` is gone, `PaymentRequestInfoBanner` is defined but unused (dead code candidate), the send views have no `#Preview`s, the ViewModel is 11 files. `SendView_Architecture.md` is the single reference.
- **`BDK/` (6) → `Archive/Implementations/BDK/`**, folder removed. Nothing described still exists except `OnchainTransactionService`, whose doc covers the superseded BDK-backed version; see `Features/BDK_Transaction_Reader_Removal.md`.
- **`CloudKit/`:** QuickStart, SetupChecklist, SyncGuidelines → `Archive/Implementations/CloudKit/` (alpha-era setup; the guidelines contradict the shipped design). `CloudKit_Realtime_Sync.md` stays (current).
- **`Localization/`:** the two March 2026 migration summaries → `Archive/Migrations/Localization/`.
- **`Address history/`:** GUIDE, QUICK_REFERENCE, STATUS → `Archive/Implementations/Address history/`. ADDRESS_HISTORY_PLAN stays — it is the only design description of a live subsystem (`PersistentAddress`, `AddressGenerationStrategy`, `AddressHistoryView`); rewrite plan → reference as `Features/Address_History.md` in Step 27.
- **`Features/`:** theme-system-implementation (colour-palette plan; what shipped is `AppTheme.swift`'s 4 image themes — no living theme doc exists, consider writing `Features/Theme_System.md`), send-metadata-enhancement_phase_0_complete → `Archive/Implementations/`.
- **`Payment destination selection/`:** BUG_FIXES_SUMMARY → `Fixes/`.

**Held items — resolved 2026-09-27 (Christoph approved the recommendations):** `SWIFT_AUTH_WAKE_SPEC.md` merged into `Features/Background_Execution.md` ("Auth wake push" section) and archived; `LIGHTNING_FEE_ESTIMATION_ISSUES.md` archived to `Fixes/` after carrying its one open item into `Open_Follow_Ups.md` → Payments / Send; `QUICK_PAYMENT_SOURCE_GUIDE.md` merged into `Send/SendView_Architecture.md` (Send Modes) and archived to `SendView/`; `APNS_MAILBOX_SPEC.md` reframed as a reference → `API/Relay_Registration_API.md` (adds the 2026-09 contract additions: `trigger`, `authorization_expires_at`, expired-token 400). New: `Features/Theme_System.md` written against `AppTheme.swift` (the archived colour-first plan was never built). Dead code removed alongside: `Shared/Views/Send/PaymentRequestInfoBanner.swift`.

- [x] **Step 27 — rename pass: ✅ 2026-09-27.** All 27 living off-convention files renamed with `git mv` to `Title_Case_With_Underscores` (no Xcode pass needed — Docs is outside every target). Moves with the renames: `ADDRESS_HISTORY_PLAN` → `Features/Address_History.md` (rewritten plan → reference), `send-metadata-enhancement` → `Features/Send_Metadata.md` (rewritten plan → reference), `process-state-service-implementation` → `Architecture/Process_State_Service.md` (refreshed; dead `OngoingUnilateralExit` removed), `DataVersionObservation` → `Architecture/Data_Version_Observation.md`, `BitcoinFormatter-Locale-Guide` → `Localization/Bitcoin_Formatter_Locale_Guide.md`, `PAYMENT_DESTINATION_SELECTOR` → `Send/Payment_Destination_Selector.md`, `CloudKit_Realtime_Sync` → `Architecture/` (the `CloudKit/`, `Address history/`, `Payment destination selection/` folders are gone). The four `intro.md` folder indexes became `README.md` and were rewritten to list every doc in their folder. Links and path mentions rewritten by a rename-aware script (link + `dir/old.md` + bare-basename forms); the two Swift comments naming the startup plan updated. Living docs now: 0 off-convention outside the declared exceptions.

**Projected impact:** Root 53 → ~12 files; total active (non-Archive) docs ~166 → ~110.

---

## Directory-by-Directory Inventory

### Root Level (19 files) ⚠️ CLEANUP IN PROGRESS

**Status: IMPROVING** — peaked at 53 in early July, down to 19 after Steps 1–4, 11–15, and 16–23. See backlog above; only these should remain long-term:

#### Keep at Root
- ✅ `README.md` — Main documentation index
- ✅ `Documentation_Inventory.md` — This file (renamed from DOCUMENTATION_INVENTORY 2026-07-08)

#### Active Plans (keep at root while work is in flight)
- ✅ `Previewable_Models_Extraction_Plan.md` (541 lines, Jul 1) — refactor paused at Phase 3b
- ✅ `RELAY_AUTH_BACKGROUND_REFRESH_PLAN.md` (134 lines, Jul 6) — relay auth refresh while backgrounded
- ⚠️ `DEVICE_MIGRATION_IMPLEMENTATION_PLAN_REVISED.md` (1,601 lines) — planning, not yet implemented

#### Everything Else
All other root files have a disposition in the Small-Steps Refinement Backlog above (archive, move to a subdirectory, or verify-then-archive). Full categorized listing:

**Completed work, archive candidates:** FIX_DATABASE_ERROR_AFTER_DELETION, BEFORE_AFTER_COMPARISON, NETWORK_MISMATCH_UX_CHANGES. *(Device registry/migration docs archived 2026-07-08 — Steps 2 & 4; read-only mode + manual primary assignment archived 2026-07-09 — Steps 11 & 12; LNURL-pay plan archived 2026-07-09 — Step 13; passkey plan + review archived unimplemented 2026-07-09 — Step 15.)*

**Verify status first:** APNS_MAILBOX_SPEC, Fee-Calculation-Analysis, process-state-service-implementation, DataVersionObservation *(Live Activity, VTXO refresh, and wallet backup plans verified shipped and archived 2026-07-09 — Step 14.)*

**Move to subdirectories:** BitcoinFormatter-Locale-Guide (→ Archive/ with the other formatter docs). *(tags-view-architecture merged into Features/tag-system and archived — Step 23, 2026-07-09.)* *(bark_issue_cpfp_package_relay + cpfp_package_relay_solution archived to Archive/Fixes/ — Step 22, 2026-07-09.)* *(movements + Movement_Onchain_Linking → Movements/ — Step 21, 2026-07-09; BIP39 ×3 consolidated → Features/BIP39.md — Step 16; BarkTypes + daemon-functionality → API/ — Step 17; CloudKitSyncImplementation → Architecture/CloudKit_Realtime_Sync.md — Step 18; ACCESSIBILITY, INTRO_VIDEO_PLAYER_GUIDE, SCRATCH_CARD_IMPLEMENTATION, SIGNET_FAUCET_IMPLEMENTATION → Features/ — Step 19; DEFAULT_CONTACT_IMPLEMENTATION + CONTACT_ADDRESS_DELETION_LOGIC → Contacts/, WALLET_FIRST_INITIALIZATION → Initialization/ — Step 20; all 2026-07-09.)*

**Reference docs, keep (find proper home):** Device_Registry_Reference, LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS (→ Architecture/?), LIGHTNING_FEE_ESTIMATION_ISSUES (current known-issues list, Jun 23), PAYMENT_DESTINATION_SELECTOR_README + QUICK_PAYMENT_SOURCE_GUIDE (→ merge with Payment destination selection/)

---

### Migrations/ (10 files) ✅ NEW — GOOD PATTERN

**Status: CURRENT** — structured per-version Bark FFI migration documentation. This is the model for future migration docs.

- `Bark-0.6.3-to-0.7.0/` (5 files) — ✅ Completed migration: README, api-changes, migration-plan, impact-analysis, completion-report
- `Bark-0.10.0-to-0.11.3/` (5 files) — ✅ Completed (README status corrected 2026-07-08): README, api-changes, migration-plan, completion-report, vtxo-exited-and-already-spent

**Assessment:** Keep as-is. Completed migration folders could eventually move under Archive/ wholesale, but they're well-contained and low-noise where they are.

---

### Architecture/ (6 files) ✅ GOOD STRUCTURE

**Status: CURRENT** — well-organized, keep as-is.

- `intro.md`, `System_Overview.md`, `Data_Flow.md`, `Service_Layer.md`, `Network_Configuration_Guide.md`, `Network_Configuration_Persistence.md`

**Candidate addition:** `LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS.md` from root (device linking architecture).

---

### API/ (6 files) ✅ GOOD STRUCTURE — `Relay_Registration_API.md` added 2026-09-27 (was root `APNS_MAILBOX_SPEC.md`)

- `intro.md`, `Model_Definitions.md`, `Service_Interfaces.md`
- `Bark_Types.md` (534-line Bark API type reference) and `Bark_Daemon.md` — moved in from root 2026-07-09 (Step 17)

---

### Features/ (13 files) ✅ GOOD STRUCTURE

- `intro.md`, `Balance_Persistence.md`, `theme-system-implementation.md`
- `Tag_System.md` — rewritten against the code 2026-07-09 (Step 23); now the single tag reference covering data, service, and view layers (absorbed root `tags-view-architecture.md`)
- `Read_Only_Mode.md` (Jul 9) — secondary-device read-only mode + primary device switching (distilled from the two archived plans, Steps 11–12)
- `LNURL_Pay.md` (Jul 9) — LNURL-pay send support (distilled from the archived plan, Step 13; Bark 0.11 handles the flow natively via `payLnurl`)
- `BIP39.md` (Jul 9) — mnemonic generation/validation/storage, consolidated from the 3 root BIP39 docs (Step 16) and corrected against the actual anquii/BIP39 API
- `Accessibility.md`, `Intro_Video_Player.md`, `Scratch_Card.md`, `Signet_Faucet.md` — moved in from root 2026-07-09 (Step 19)
- `Send_Metadata.md` (1,088 lines, Jun 24) — active feature plan (contact/tag/note assignment during send)
- `send-metadata-enhancement_phase_0_complete.md` — ⚠️ phase doc; fold status into the main doc and archive once the feature completes

*(All planned root candidates are in: BIP39 consolidation — Step 16; accessibility, scratch card, signet faucet, intro video player — Step 19.)*

---

### Development/ (6 files) ✅ REWRITTEN 2026-10-07

- `README.md`, `Setup.md` (rewritten 2026-10-07), `Testing_Patterns.md`
  (rewritten 2026-10-07), `Change_Review_Playbook.md` (2026-09-21),
  `Release_Process.md` (2026-10-07 as `Release_Train.md`; rewritten and
  renamed 2026-11-23) and `Rework_Ledger.md` (2026-10-07)

**Assessment:** The earlier entry here said "Valuable, current. Keep
as-is." That was false: `Setup.md`, `Common_Tasks.md` and
`Testing_Patterns.md` still described a macOS app driving the bark CLI,
with the old project name, a test module that does not exist and a template
test layout. They were archived to `Archive/Development/` on 2026-10-07;
`Setup.md` and `Testing_Patterns.md` were rewritten from the project as it
is, `Common_Tasks.md` got no successor. Logged as a class 5 (trusted
claim) entry in `Development/Rework_Ledger.md`.

---

### Send/ (1 file) ✅ ARCHIVE PASS 2026-09-27 — only `SendView_Architecture.md` remains; the 11 guides/implementation notes below are in `Archive/Implementations/SendView/`

**Status: GOOD** — down from 23 in May; bug-fix docs archived 2026-07-08 (Step 10), architecture docs merged 2026-07-09 (Step 24).

#### Architecture (single doc)
- ✅ `SendView_Architecture.md` — consolidated from SENDVIEW_OVERVIEW + SENDVIEW_REFACTORING + SENDVIEW_REFACTORING_SUMMARY (Step 24), verified against the code

#### Reference & guides (keep)
- ✅ `SENDVIEW_USAGE_GUIDE.md`, `SENDVIEW_USAGE_EXAMPLES.md` (603 lines), `SENDVIEW_PREVIEW_STATES.md`, `SENDVIEW_MIGRATION_CHECKLIST.md`, `SENDVIEW_BANNER_COMPARISON.md`, `PAYMENT_SOURCE_FLOW_REFERENCE.md`

#### Feature-specific (keep)
- ✅ `QR_CODE_SOURCE_IMPLEMENTATION.md`, `PAYMENT_REQUEST_INFO_BANNER_GUIDE.md`, `PAYMENT_REQUEST_INFO_BANNER_IMPLEMENTATION.md`, `PAYMENT_REQUEST_INFO_BANNER_VISUAL_REFERENCE.md`, `CLIPBOARD_BANNER_ENHANCEMENT.md`

---

### Initialization/ (3 files) ✅ ARCHIVE PASS 2026-09-27 — `Launch_Sequence_Contract`, `Wallet_First_Initialization`, `STARTUP_WALLET_DETECTION_PLAN` remain; the rest below is archived

- ✅ `INITIALIZATION_FLOWS.md` (1,444 lines) — comprehensive flow doc
- ✅ `Startup_Wallet_Detection_Plan.md` (Jul 7) — **ACTIVE**: launch-to-onboarding bug hardening, Phases 1–4 done, review follow-ups remain
- ✅ `REVIEW.md` — system review
- ✅ `Wallet_First_Initialization.md` — moved in from root 2026-07-09 (Step 20)
- ⚠️ `WALLET_CREATION_ISSUES.md`, `WALLET_CREATION_ISSUES_OVERVIEW.md` — verify still current
- ⚠️ `ISSUE_1_DEVICE_REGISTRATION.md`, `ISSUE_2_ADDRESS_GENERATION.md` — Dec 2024 root-cause analyses, "ready for implementation"; verify fixes shipped, then archive (Step 25)

The 9 completed fix/tracing docs moved to `Archive/Fixes/` (Step 8).

---

### Address history/ (1 file) ✅ ARCHIVE PASS 2026-09-27 — only `Address_History.md` remains (rewrite → `Features/Address_History.md` pending)

- ✅ `Address_History.md`, `ADDRESS_IMPLEMENTATION_GUIDE.md`, `ADDRESS_QUICK_REFERENCE.md`, `ADDRESS_IMPLEMENTATION_STATUS.md`

Phase docs moved to `Archive/Implementations/Address history/`, FIX_REDECLARATION_ERRORS to `Archive/Fixes/` (Step 7).

---

### Movements/ (2 files) ✅ ARCHIVE PASS 2026-09-27 — `Bark_Movements`, `Movement_Onchain_Linking` remain

- ✅ `Bark_Movements.md` (bark movement schema reference, moved from root `movements.md` — Step 21), `Movement_Onchain_Linking.md` (moved from root — Step 21)
- ✅ `MOVEMENT_SYSTEM_COMPLETE.md`, `TRANSFER_TYPE_IMPLEMENTATION.md`, `FEE_DISPLAY_FIX.md`

Phase docs moved to `Archive/Implementations/Movements/` (Step 6); the topic is now single-homed here.

---

### BDK/ — ✅ ARCHIVED WHOLESALE 2026-09-27 to `Archive/Implementations/BDK/` (verified: describes the abandoned custom BDK wallet; folder removed)

- `BDK-Implementation-Complete.md`, `BDK-Integration-Status.md`, `BDK-Next-Steps.md`, `BDK-Improvements-2026-02-26.md`, `CPFP-Implementation-Plan.md` (1,008 lines, status corrected to Superseded — Step 22), `OnchainTransactionService-Implementation.md`

**Note:** Root-level CPFP docs archived to `Archive/Fixes/` (Step 22, 2026-07-09). ⚠️ Step 22's code check found the custom BDK onchain-wallet path (`BDKOnchainWallet`/`BDKCpfpHelper`) is dead code since the switch to Bark's built-in wallet — the *other* BDK/ docs describe that same custom integration and likely need the same verify-then-archive treatment (candidate for a future step; `BDKTransactionReader` is still live for history reading).

---

### Contacts/ (2 files) ✅ RECREATED 2026-07-09 (Step 20)

- `Default_Contact.md`, `Contact_Address_Deletion.md` — living docs moved in from root (Step 20). The 5 completed-migration docs went to `Archive/Implementations/Contacts/` on 2026-07-08 (Step 9).

---

### CloudKit/ (1 file) ✅ ARCHIVE PASS 2026-09-27 — `CloudKit_Realtime_Sync.md` remains; the three alpha setup docs are in `Archive/Implementations/CloudKit/`

- `CloudKitQuickStart.md`, `CloudKitSetupChecklist.md`, `CloudKitSyncGuidelines.md`
- `CloudKit_Realtime_Sync.md` — moved in from root (was CloudKitSyncImplementation) 2026-07-09, Step 18.

---

### Console/ — REMOVED 2026-08-10

- Console UI and `executeCommand`/`executeCustomCommand` passthrough deleted along with the feature (pre-FFI leftover); docs removed with it.

---

### Security device separation/ — ✅ ARCHIVED WHOLESALE 2026-09-27 to `Archive/Implementations/Security device separation/` (model superseded by `Architecture/Multi_Device_Design.md`)

- `IMPLEMENTATION_SUMMARY.md`, `SEPARATION_OF_CONCERNS_IMPLEMENTATION.md`, `ARCHITECTURE_DIAGRAMS.md`, `QUICK_REFERENCE.md`, `TESTING_CHECKLIST_SEPARATION.md`, `COMMIT_MESSAGE.md` (archive candidate)

---

### Payment destination selection/ (1 file) ✅ ARCHIVE PASS 2026-09-27 — `Payment_Destination_Selector.md` remains (rename pending); BUG_FIXES_SUMMARY archived

- ✅ `Payment_Destination_Selector.md` (Jun 25) — consolidated reference (replaced IMPLEMENTATION_SUMMARY, QUICK_REFERENCE, flow diagram)
- ⚠️ `BUG_FIXES_SUMMARY.md` — archive candidate

**Note:** Root-level `PAYMENT_DESTINATION_SELECTOR_README.md` (Nov 2025) predates the consolidated doc — likely superseded; verify and archive.

---

### Localization/ (4 files) ✅ ARCHIVE PASS 2026-09-27 — `Localization_Guidelines`, `Default_Value_Migration_Plan`, `Translation_Rollout_Plan`, `Translation_Glossary` (the two March 2026 migration summaries are in `Archive/Migrations/Localization/`)

- `LOCALIZATION_MIGRATION_SUMMARY.md`, `LOCALIZATION_UPDATE_SUMMARY.md`

---

### FFI initial integration/ — ✅ ARCHIVED 2026-07-08 (Step 5)

All 6 historical phase docs moved to `Archive/Implementations/FFI initial integration/`; the directory is gone.

---

### Archive/ (123 files) ✅ PROPER USE, RESTRUCTURED 2026-07-08, +52 on 2026-09-27

Now organized into category folders (plus `readme.md` index at Archive root):
- `Migrations/` (7) — completed model/architecture migrations
- `Implementations/` (46) — completed implementations and refactorings; multi-file batches keep topic subfolders (`FFI initial integration/`, `Movements/`, `Address history/`, `Contacts/`)
- `Fixes/` (15) — completed bug-fix and tracing/diagnostic docs

Steps 5–10 added 33 files; Steps 11–14 added the read-only mode, manual primary assignment, LNURL-pay, live activity, VTXO refresh, and wallet backup plans; Step 15 added the passkey plan + review (archived unimplemented — not pursued); Step 22 added the two CPFP package-relay docs to `Fixes/`; Step 23 added the tags view architecture writeup (content merged into `Features/Tag_System.md`). Archived files keep their original names per the naming policy. (Historical: until 2026-09-27 basenames also had to be unique across all of `Docs/` because the ArkeDesktop resource copy flattened paths — `Address history/PHASE_3_COMPLETE.md` was renamed `ADDRESS_HISTORY_PHASE_3_COMPLETE.md` on 2026-07-09 after it broke the macOS build. Docs moved out of `Shared/` to the repo root on 2026-09-27, so the constraint no longer exists.)

---

### Data samples/ (3 md files + JSON files)

- `Movements.md`, `Exit_Transaction_Status_History.md`, `Exit_Transaction_Status_State.md` (the latter two are raw exit-state dumps, moved from root 2026-07-08). Keep. The `CLI/` JSON samples (bark CLI output dumps) were removed 2026-08-10 with the console feature.

---

## Documentation Standards

### File Naming Conventions

- **Format:** `Title_Case_With_Underscores.md` — e.g. `Movement_Onchain_Linking.md`. Not ALL_CAPS (hard to read), not lowercase-kebab.
- **Quick Reference:** `Topic_Reference.md` (not QUICK_REFERENCE)
- **No "SUMMARY" in names** — all docs should be summaries
- **No phase numbers** — use git history for implementation phases
- **Plans:** include a `**Status:**` header line and update it when work ships; move to Archive (or convert to a feature doc) once complete
- **Declared exceptions (2026-09-27):** `Migrations/Bark-x-to-y/` folders keep `README.md` + `01-api-changes` / `02-migration-plan` / `04-completion-report` numbering (reading order); every folder index is `README.md`; `Archive/` keeps original names. Folder names may contain spaces (`Data samples/`).
- **Location:** `Docs/` sits at the repo root outside every Xcode target — rename/move with plain `git mv`, no membership pass. Use `git mv` for case-only renames.

### Documentation Lifecycle

1. **Planning:** High-level plan document — fine at root or in the feature's directory while active
2. **Implementation:** Track in git commits, not docs
3. **Completion:** Update the plan's Status header; distill lasting knowledge into a feature doc; archive the plan
4. **Maintenance:** Update feature docs as needed
5. **Deprecation:** Move to Archive with a deprecation note

### What NOT to Document

- Individual bug fixes (use git commits)
- Phase-by-phase implementation (use git history)
- Refactoring steps (use git commits)
- Temporary workarounds (use code comments)

### What TO Document

- Feature purpose and architecture
- API interfaces and usage examples
- Development workflows and testing patterns
- Configuration and troubleshooting guides

### When to Archive

Archive documentation when:
- Implementation is complete and stable
- Document describes a specific bug fix
- Document tracks phase-by-phase implementation
- Document is superseded by newer documentation

### When to Delete

Only delete when it's an exact duplicate, content has been merged elsewhere, or the file was created in error. **Default action: ARCHIVE, not DELETE.**

---

## Metrics & Health Indicators

### Current State (July 9, 2026)

| Metric | Value | Health |
|--------|-------|--------|
| Total Files | 185 | 🔴 Growing (was 157 in May) |
| Root Files | 19 | ⚠️ Improving (53 → 19 since Jul 8) |
| Archived Files | 71 | ✅ Restructured into category folders |
| Phase/Fix Docs (active dirs) | ~4 | ✅ Nearly cleared (was ~35) |
| Stale-status plan docs | 0 | ✅ Cleared (was ~7; last one, the passkey plan, archived in Step 15) |
| Total Lines | ~56,800 | — |

### Target State

| Metric | Target |
|--------|--------|
| Total active (non-Archive) files | ~110 |
| Root files | ~12 (index, inventory, active plans only) |
| Phase/fix docs outside Archive | 0 |
| Plan docs with wrong Status header | 0 |

---

## Update History

| Date | Author | Changes |
|------|--------|---------|
| 2026-11-23 | Claude Code | `Development/Release_Train.md` rewritten as `Release_Process.md` (change loop + release cuts, DECIDED 2026-11-23); fourteen inbound pointers outside `Archive/` rewritten; the backlog's "Current train" block replaced by "Next up" (Builds table + queue), Train 2's block archived verbatim in the Done log |
| 2026-09-27 | Claude Code | Archive pass: Steps 25 (partial) + 26 done and the verify-then-archive backlog cleared — 47 docs moved to Archive after code verification (root 19 → 12; Send 12 → 1; BDK, Security device separation folders archived wholesale; Initialization 8 → 3; Address history 4 → 1; Movements 5 → 2; CloudKit 4 → 1; Localization summaries → Archive/Migrations/Localization). Living 152 → 105, Archive 71 → 123. 24 links auto-repointed, plain-text mentions by hand, 2 Swift comments updated. README rewritten. Same day: `Docs/` moved from `Shared/Docs` to the repo root, outside all Xcode targets — unique-basename rule retired. Step 27 (rename pass) opened |
| 2026-07-09 | Claude Code | Step 24 completed: merged the 3 overlapping Send/ architecture docs into `Send/SendView_Architecture.md` (Send 14 → 12, total 187 → 185). Rewrote against the code — since the Dec 2025 docs, SendViewModel was decomposed into 11 per-concern files, flow views moved to `Flows/`, `AmountInputSection` moved to the ArkéUI package, iOS clipboard reading became explicit-paste-only (availability check drives button visibility), and SendView_iOS gained a QR camera scanning mode. Fixed 2 inbound references |
| 2026-07-09 | Claude Code | Step 23 completed: resolved the tags doc split — rewrote `Features/Tag_System.md` against the code and merged in the view-layer content from root `tags-view-architecture.md`, which was archived to Archive/Implementations/ (root 20 → 19, Archive 70 → 71). The feature doc had drifted badly: claimed soft delete (delete is permanent, cascade), 8 default tags (now 9 incl. the Balance system tag auto-applied to internal transfers), CloudKit sync as future (implemented, with debounced remote-change reload), and `@Environment(TagService.self)` injection (views go through WalletManager only). Critical Issue 5 fully resolved |
| 2026-07-09 | Claude Code | Step 22 completed: verified CPFP in code — the custom `BDKCpfpHelper`/`BDKOnchainWallet` path was implemented but abandoned (dead code; Bark's built-in onchain wallet handles CPFP internally since the 0.11 bindings update). Archived both root package-relay docs to Archive/Fixes/ (root 22 → 20, Archive 68 → 70); corrected BDK/CPFP-Implementation-Plan status to Superseded; flagged the rest of BDK/ for the same verify-then-archive treatment. Critical Issue 5's CPFP item resolved |
| 2026-07-09 | Claude Code | Fixed the broken ArkeDesktop build: renamed `Archive/Implementations/Address history/PHASE_3_COMPLETE.md` → `ADDRESS_HISTORY_PHASE_3_COMPLETE.md` (basename collided with the Movements file of the same name in the flattened resource copy). Documented the unique-basename requirement in the backlog notes and naming policy |
| 2026-07-09 | Claude Code | Step 21 completed: consolidated movements docs into Movements/ — movements.md → `Movements/Bark_Movements.md` (convention rename), Movement_Onchain_Linking.md moved as-is (root 24 → 22, Movements 3 → 5). Cross-linked the Movements/ docs, updated 3 movements.md mentions in MOVEMENT_SYSTEM_COMPLETE and the Data samples path in Movement_Onchain_Linking. Critical Issue 5's movements item resolved |
| 2026-07-09 | Claude Code | Step 20 completed: recreated Contacts/ with Default_Contact + Contact_Address_Deletion (renamed on move); WALLET_FIRST_INITIALIZATION → Initialization/Wallet_First_Initialization (root 27 → 24). Updated 1 mention in STARTUP_WALLET_DETECTION_PLAN |
| 2026-07-09 | Claude Code | Step 19 completed: moved 4 feature docs from root to Features/ with convention renames — Accessibility, Intro_Video_Player, Scratch_Card, Signet_Faucet (root 31 → 27, Features 9 → 13). No inbound links |
| 2026-07-09 | Claude Code | Step 18 completed: moved CloudKitSyncImplementation → `Architecture/CloudKit_Realtime_Sync.md` (root 32 → 31, CloudKit 3 → 4); fixed 1 inbound reference |
| 2026-07-09 | Claude Code | Step 17 completed: moved BarkTypes → `API/Bark_Types.md` and daemon-functionality → `API/Bark_Daemon.md` (root 34 → 32, API 3 → 5). Fixed 3 inbound references in BDK docs; gave the daemon doc a proper title |
| 2026-07-09 | Claude Code | Step 16 completed: consolidated the 3 root BIP39 docs into `Features/BIP39.md` (root 37 → 34, total 189 → 187). Rewrote content against the code — old guides documented a nonexistent `Mnemonic`/`Entropy` API and 24-word phrases; the app uses the protocol-based anquii/BIP39 API and 12-word (128-bit) mnemonics. Noted the missing-checksum-validation gap |
| 2026-07-09 | Claude Code | Step 15 completed: archived PASSKEY_INTEGRATION_PLAN + _REVIEW to Archive/Implementations/ as **not pursued** (decision by Christoph: passkeys don't bring enough benefit; plan was never implemented). Root 39 → 37, Archive 66 → 68; stale-status plan docs now 0. Updated 1 inbound reference in LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS and the Archive index |
| 2026-07-09 | Claude Code | Step 14 completed: verified all three plans shipped — Live Activity exits (2026-05-12), VTXO refresh ppm-free logic (2026-04-24), wallet backup (2026-05-07) — and archived them to Archive/Implementations/ with archive notes (root 42 → 39, Archive 63 → 66). Fixed 1 reference in DEVICE_MIGRATION_IMPLEMENTATION_PLAN_REVISED |
| 2026-07-09 | Claude Code | Step 13 completed: verified LNURL-pay shipped 2026-05-30 (Bark 0.11 now runs the flow natively via `payLnurl`, superseding the plan's app-side invoice handling), archived LNURL_PAY_IMPLEMENTATION_PLAN to Archive/Implementations/ (root 43 → 42, Archive 62 → 63), distilled current behavior into new `Features/LNURL_Pay.md`, updated 2 references in Bark 0.11.3 migration docs and the Archive index |
| 2026-07-09 | Claude Code | Steps 11–12 completed: archived READ_ONLY_MODE_IMPLEMENTATION_PLAN + MANUAL_PRIMARY_DEVICE_ASSIGNMENT to Archive/Implementations/ (root 45 → 43, Archive 60 → 62), distilled both into new `Features/Read_Only_Mode.md`, fixed 4 inbound references in 3 docs, updated Archive/readme.md index |
| 2026-07-08 | Claude Code | Steps 5–10 completed: restructured Archive/ into Migrations/Implementations/Fixes category folders (26 existing files sorted), then archived 33 files from FFI initial integration/ (dir removed), Movements/, Address history/, Initialization/, Contacts/ (dir removed), and Send/. Archive 27 → 60. ISSUE_1/2 kept pending code verification. Fixed 6 inbound references |
| 2026-07-08 | Claude Code | Naming convention decided: `Title_Case_With_Underscores.md` (per Christoph); living docs get renamed during their backlog moves, Archive keeps original names |
| 2026-07-08 | Claude Code | Renamed the two settled keepers to the new convention: DEVICE_REGISTRY_QUICK_REFERENCE → Device_Registry_Reference, DOCUMENTATION_INVENTORY → Documentation_Inventory; fixed inbound links (INITIALIZATION_FLOWS deprecation notice + 2 mentions) |
| 2026-07-08 | Claude Code | Backlog Steps 1–4 completed: moved 2 ExitTransactionStatus dumps to Data samples/, archived superseded device migration plan + 5 device registry docs (root 53 → 45, Archive 21 → 27), corrected Bark 0.11.3 migration README status, fixed cross-references in 5 docs, updated Archive/readme.md index |
| 2026-07-08 | Claude Code | Full re-inventory: 157 → 187 files. Added Migrations/ section, catalogued 16 new root docs (mostly plans), noted Send/ and Payment destination selection/ consolidations, flagged stale plan statuses, replaced Priority Actions with 26-step small-steps backlog |
| 2026-05-07 | Claude Code | Added LINKED_DEVICES_AND_VTXO_SYNC_ANALYSIS.md to inventory (device linking architecture) |
| 2026-04-24 | Claude Code | Archived 10 historical migration/refactoring docs to Archive/ directory |
| 2026-04-24 | Claude Code | Deleted duplicate PHASE_3_COMPLETE_SUMMARY 2.md from Address history/ |
| 2026-04-24 | Claude Code | Merged Intro.md into README.md and deleted duplicate |
| 2026-04-24 | Claude Code | Fixed Archive file extensions (3 files) |
| 2026-04-22 | Claude Code | Initial comprehensive inventory created |

---

## Notes for Future Maintainers

- This inventory is a living document — update it (and the backlog checkboxes) as you make changes.
- Work the Small-Steps Refinement Backlog top-to-bottom; each step is one commit.
- When a plan doc ships, update its Status header immediately — stale "Planning" headers were the biggest source of confusion in this pass.
- Automation opportunities: file counter, link checker, code-reference checker, staleness flagging (docs untouched 6+ months).

---

**END OF INVENTORY**
