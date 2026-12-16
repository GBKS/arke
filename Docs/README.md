# Project Documentation

Welcome to the project documentation. It is organized to help you understand the system architecture, features, and development workflows.

**The docs are created and maintained by AI, mostly for its own use. As the project grows, it can reference basic architectural decisions, etc. In reverse, make sure to tell AI to revise docs as needed.**

`Docs/` lives at the repository root, outside every Xcode target. Nothing here is bundled or compiled, so files can be moved and renamed freely. Filenames follow `Title_Case_With_Underscores.md`; see the naming policy in [Documentation Inventory](Documentation_Inventory.md).

## Start here

- [CLAUDE.md](../CLAUDE.md) (repo root) — the operating rules every AI session follows: how Christoph works, the plan → build → review → compound loop, tooling and project-layout rules that are not derivable from the code
- [Open Follow-Ups](Open_Follow_Ups.md) — the canonical list of open items, deferred work, and decisions still owed, ordered by priority tier
- [Open Follow-Ups — Done Log](Open_Follow_Ups_Done.md) — closed items with their root-cause and verification write-ups, kept for debugging reference
- [Documentation Inventory](Documentation_Inventory.md) — what every doc is, its status, and the cleanup backlog
- [Launch Sequence Contract](Initialization/Launch_Sequence_Contract.md) — startup ordering invariants; check before touching launch code
- [Multi-Device Design](Architecture/Multi_Device_Design.md) — the guiding doc for anything touching devices, iCloud, or the seed

## Architecture

- [System Overview](Architecture/System_Overview.md), [Data Flow](Architecture/Data_Flow.md), [Service Layer](Architecture/Service_Layer.md)
- [Multi-Device Design](Architecture/Multi_Device_Design.md) — scenario catalog and capability matrix for primary/secondary devices
- [Network Configuration Guide](Architecture/Network_Configuration_Guide.md), [Network Configuration Persistence](Architecture/Network_Configuration_Persistence.md)
- [CloudKit Real-Time Sync](Architecture/CloudKit_Realtime_Sync.md) — how remote-change notifications drive service refreshes
- [Data Version Observation](Architecture/Data_Version_Observation.md), [Process State Service](Architecture/Process_State_Service.md)

## Bark (the Ark wallet library)

- [Bark Types](API/Bark_Types.md), [Bark Daemon](API/Bark_Daemon.md) — FFI type and daemon reference
- [Relay Registration API](API/Relay_Registration_API.md) — the push relay contract (`/v1/register`)
- [Bark Bindings Unadopted API](Bark_Bindings_Unadopted_API.md) — binding surface the app has not adopted yet; roadmap inspiration
- [Bark Bindings Feedback](Bark_Bindings_Feedback.md) — issues and asks for the upstream bark developers
- [Migrations/](Migrations/) — one folder per bindings bump (`README`, `01-api-changes`, `02-migration-plan`, `04-completion-report`; the 0.26 folder adds a `03-impact-analysis`), from 0.6.3 through 0.28.0
- [Bark Movements](Movements/Bark_Movements.md), [Movement Onchain Linking](Movements/Movement_Onchain_Linking.md)

## Features

- Exits: [Exit Architecture](Features/Exit_Architecture.md), [Exit Blocked State](Features/Exit_Blocked_State.md), [Exit Completion Issues](Features/Exit_Completion_Issues.md), [Exit Refresh Coordination](Features/Exit_Refresh_Coordination.md), [Exit Cost Estimate](Features/Exit_Cost_Estimate.md)
- Refresh: [Refresh Deduplication](Features/Refresh_Deduplication.md), [Scheduled Refresh](Features/Scheduled_Refresh.md), [Refresh Pass Retirement (bark 0.9.1)](Features/Refresh_Pass_Retirement.md), [Launch: Ark Data Before the Onchain Sync](Features/Launch_Ark_First_Refresh.md), [Wallet State Divergence](Features/Wallet_State_Divergence.md)
- Connectivity and diagnostics: [Offline Experience](Features/Offline_Experience.md), [Lightning Receive State](Features/Lightning_Receive_State.md), [Debug Log Export](Features/Debug_Log_Export.md), [Launch Performance](Initialization/Launch_Performance.md)
- Background: [Background Execution](Features/Background_Execution.md), [Launch Init Deferral](Features/Launch_Init_Deferral.md) — PROPOSED 2026-11-25, the 0xdead10cc launch-half fix, [Background Activity Journal](Features/Background_Activity_Journal.md), [Relay Registration API](API/Relay_Registration_API.md)
- Devices and wallet lifecycle: [Device Linking](Features/Device_Linking.md) — per-device state model, link screen, make-primary flow, delete-flow remedy, launch check; steps 1–5 BUILT 2026-11-14 to 2026-11-16, docs and translations 2026-11-16; [Read-Only Mode](Features/Read_Only_Mode.md), [Wallet Deletion and Rejoin](Features/Wallet_Deletion_And_Rejoin.md), [Delete Everywhere: Skip the Final Backup](Features/Wallet_Deletion_Backup_Skip.md), [Device Registry Reference](Device_Registry_Reference.md), [Wallet First Initialization](Initialization/Wallet_First_Initialization.md), [Startup Wallet Detection Plan](Initialization/Startup_Wallet_Detection_Plan.md), [Backup Restore](Features/Backup_Restore.md)
- Payments: [SendView Architecture](Send/SendView_Architecture.md), [Payment Destination Selector](Send/Payment_Destination_Selector.md), [Send Metadata](Features/Send_Metadata.md), [Lightning Send Settlement](Features/Lightning_Send_Settlement.md), [LNURL Pay](Features/LNURL_Pay.md), [Mainnet Fee Rate Ceiling](Features/Mainnet_Fee_Rate_Ceiling.md), [BIP-353 DNSSEC](Features/BIP353_DNSSEC.md), [Board and Offboard](Features/Board_And_Offboard.md)
- Data: [Balance Persistence](Features/Balance_Persistence.md), [Tag System](Features/Tag_System.md), [Metadata Export/Import](Features/Metadata_Export_Import.md), [Address History](Features/Address_History.md), [BDK Transaction Reader Removal](Features/BDK_Transaction_Reader_Removal.md), [Transaction Upsert Duplicates](Features/Transaction_Upsert_Duplicates.md), [Activity Row Dating](Features/Activity_Row_Dating.md)
- Contacts: [Default Contact](Contacts/Default_Contact.md), [Contact Address Deletion](Contacts/Contact_Address_Deletion.md)
- UI and platform: [Theme System](Features/Theme_System.md), [Desktop Parity](Features/Desktop_Parity.md), [Accessibility](Features/Accessibility.md), [Intro Video Player](Features/Intro_Video_Player.md), [Scratch Card](Features/Scratch_Card.md), [Signet Faucet](Features/Signet_Faucet.md), [BIP39](Features/BIP39.md)
- Agents: [MCP Server](Features/MCP_Server.md) — PROPOSED three-track plan (desktop parity → approved single payments → policy engine); [Siri AI and App Intents](Features/Siri_And_App_Intents.md) — PROPOSED, behind desktop parity, second client of the same bootstrap and executor
- Refactors in flight: [Previewable Models Extraction Plan](Previewable_Models_Extraction_Plan.md) (paused at Phase 3b)

## Localization

- [Localization Guidelines](Localization/Localization_Guidelines.md) — semantic keys, `defaultValue:`, catalog rules
- [Default Value Migration Plan](Localization/Default_Value_Migration_Plan.md), [Translation Rollout Plan](Localization/Translation_Rollout_Plan.md), [Translation Glossary](Localization/Translation_Glossary.md)
- [BitcoinFormatter Locale Guide](Localization/Bitcoin_Formatter_Locale_Guide.md)

## API Reference

- [Service Interfaces](API/Service_Interfaces.md), [Model Definitions](API/Model_Definitions.md), [API index](API/README.md)

## Development

- [Setup Guide](Development/Setup.md), [Testing Patterns](Development/Testing_Patterns.md) — both rewritten 2026-10-07 from the project as it is
- [Change Review Playbook](Development/Change_Review_Playbook.md) — how review passes are run and recorded
- [Contract Audit, November 2026](Development/Contract_Audit_2026_11.md) — claims audit of the launch contract and the multi-device design against the code, 2026-11-12
- [Release Process](Development/Release_Process.md) — one change at a time through plan → build → review → device → record; TestFlight builds are cuts across finished changes, recorded in the Builds table atop the backlog; definition of done per tier (DECIDED 2026-11-23, replacing the stage-gated train)
- [Exploration Season](Development/Exploration_Season.md) — PROPOSED: a four-phase season of trains favouring features over stability, starting with scope docs; the floor, flags and the sorted roadmap features
- [Platform Porting Rules](Development/Platform_Porting_Rules.md) — PROPOSED: how a view moves between ArkeMobile and ArkeDesktop (layout, input, API shims, lifecycle, verification) so an agent can run a port from a checklist

## Data samples

- [Movements](Data%20samples/Movements.md), [Exit Transaction Status History](Data%20samples/Exit_Transaction_Status_History.md), [Exit Transaction Status State](Data%20samples/Exit_Transaction_Status_State.md) — raw dumps used as parser fixtures

## Archive

Historical implementation, migration, and fix documentation, kept under original names: [Archive index](Archive/readme.md). Nothing in `Archive/` is a current reference; when an archived doc contradicts a living one, the living one wins.

## Contributing to documentation

- Plans carry a `**Status:**` line and move to `Archive/` (or become a feature doc) when the work ships.
- Record open items in [Open Follow-Ups](Open_Follow_Ups.md), not only in chat or memory.
- New files use `Title_Case_With_Underscores.md`. Migrations folders keep their numbered names; `README.md` and `Archive/` are exempt.

---
*Last updated: October 7, 2026*
