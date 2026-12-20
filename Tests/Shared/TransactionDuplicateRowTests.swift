//
//  TransactionDuplicateRowTests.swift
//  Arke
//
//  Two `PersistentTransaction` rows can share a txid after a CloudKit merge
//  of two devices' inserts. These tests pin the two halves of the fix
//  (`Features/Transaction_Upsert_Duplicates.md`): the live assignment
//  accessors answer per row, not per txid, and the upsert's dedupe moves the
//  duplicate's assignments and notes onto the survivor before deleting it.
//

import Testing
import SwiftData
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Transaction Duplicate Row Tests")
@MainActor
struct TransactionDuplicateRowTests {

    private func createTestContainer() throws -> ModelContainer {
        let schema = Schema([
            PersistentTransaction.self,
            PendingPaymentMetadata.self,
            PendingTagAssignment.self,
            PersistentTag.self,
            PersistentContact.self,
            PersistentContactAddress.self,
            TransactionTagAssignment.self,
            TransactionContactAssignment.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    private func makeService(context: ModelContext) -> TransactionService {
        let service = TransactionService(wallet: MockBarkWallet(), taskManager: TaskDeduplicationManager())
        service.setModelContext(context)
        return service
    }

    private func makeRow(txid: String, date: Date, notes: String? = nil, context: ModelContext) -> PersistentTransaction {
        let row = PersistentTransaction(
            txid: txid,
            movementId: 42,
            type: .received,
            amount: 50_000,
            date: date,
            status: .confirmed,
            address: nil,
            notes: notes
        )
        context.insert(row)
        return row
    }

    private func movementJson() -> String {
        """
        [{
            "id": 42,
            "status": "completed",
            "subsystem_kind": "receive",
            "subsystem_name": "bark.arkoor",
            "intended_balance_sats": 50000,
            "effective_balance_sats": 50000,
            "offchain_fee_sats": 0,
            "sent_to_addresses": [],
            "received_on_addresses": [],
            "input_vtxo_ids": [],
            "output_vtxo_ids": ["vtxo-1"],
            "exited_vtxo_ids": [],
            "metadata_json": "",
            "created_at": "2026-07-18T10:00:00.000+00:00",
            "updated_at": "2026-07-18T10:00:00.000+00:00",
            "completed_at": "2026-07-18T10:00:00.000+00:00"
        }]
        """
    }

    @Test("Live assignment lookups answer per row, not per txid")
    func liveAccessorsAreRowKeyed() throws {
        let container = try createTestContainer()
        let context = container.mainContext
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let first = makeRow(txid: "movement_42", date: base, context: context)
        let second = makeRow(txid: "movement_42", date: base.addingTimeInterval(1), context: context)
        let groceries = PersistentTag(name: "Groceries", colorHex: "#FFFFFF", emoji: "🛒")
        let rent = PersistentTag(name: "Rent", colorHex: "#FFFFFF", emoji: "🏠")
        context.insert(groceries)
        context.insert(rent)
        context.insert(TransactionTagAssignment(tag: groceries, transaction: first))
        context.insert(TransactionTagAssignment(tag: rent, transaction: second))
        try context.save()

        #expect(first.liveTagAssignments.compactMap(\.tag?.name) == ["Groceries"])
        #expect(second.liveTagAssignments.compactMap(\.tag?.name) == ["Rent"])
        #expect(!first.hasTag(rent))
        #expect(second.hasTag(rent))
    }

    @Test("The upsert folds duplicate rows onto the earlier one and keeps both sides' assignments")
    func duplicateRowsAreMergedBeforeDeletion() async throws {
        let container = try createTestContainer()
        let context = container.mainContext
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        // Inserted later-dated first, so "first fetched" and "earliest" differ
        let later = makeRow(txid: "movement_42", date: base.addingTimeInterval(60), notes: "from device B", context: context)
        let earlier = makeRow(txid: "movement_42", date: base, context: context)
        let groceries = PersistentTag(name: "Groceries", colorHex: "#FFFFFF", emoji: "🛒")
        let rent = PersistentTag(name: "Rent", colorHex: "#FFFFFF", emoji: "🏠")
        let alice = PersistentContact(cachedName: "Alice")
        context.insert(groceries)
        context.insert(rent)
        context.insert(alice)
        context.insert(TransactionTagAssignment(tag: groceries, transaction: earlier))
        context.insert(TransactionTagAssignment(tag: rent, transaction: later))
        // The same tag on both rows must not end up twice on the survivor
        context.insert(TransactionTagAssignment(tag: groceries, transaction: later))
        context.insert(TransactionContactAssignment(contact: alice, transaction: later))
        try context.save()

        let service = makeService(context: context)
        await service.upsertTransactionsFromServerData(movementJson())

        let rows = try context.fetch(FetchDescriptor<PersistentTransaction>(
            predicate: #Predicate { $0.txid == "movement_42" }
        ))
        #expect(rows.count == 1)
        let survivor = try #require(rows.first)
        // The earlier row by date survives (the upsert then tracks the
        // movement's own date on it, as for any existing row)
        #expect(survivor.persistentModelID == earlier.persistentModelID)
        #expect(Set(survivor.liveTagAssignments.compactMap(\.tag?.name)) == ["Groceries", "Rent"])
        #expect(survivor.liveTagAssignments.count == 2)
        #expect(survivor.liveContactAssignments.compactMap(\.contact?.cachedName) == ["Alice"])
        #expect(survivor.notes == "from device B")

        // No orphaned assignment rows point at the deleted duplicate
        let tagRows = try context.fetch(FetchDescriptor<TransactionTagAssignment>())
        #expect(tagRows.allSatisfy { $0.transaction?.persistentModelID == survivor.persistentModelID })
    }
}
