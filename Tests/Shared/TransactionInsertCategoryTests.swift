//
//  TransactionInsertCategoryTests.swift
//  Arke
//
//  The first save of a movement must look like every later one. Address
//  linking used to overwrite the category of a new row until the next upsert
//  put it back, so a refresh flashed on Activity as "Move" with a 0 sat fee
//  (seen 2026-12-18 on the simulator, 2026-12-23 on the phone).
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

@Suite("Transaction Insert Category Tests")
@MainActor
struct TransactionInsertCategoryTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([
            PersistentTransaction.self, PersistentAddress.self,
            PendingPaymentMetadata.self, PendingTagAssignment.self,
            PersistentTag.self, PersistentContact.self,
            TransactionTagAssignment.self, TransactionContactAssignment.self
        ])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
        ))
    }

    private func movement(name: String, kind: String, status: String, sentTo: String? = nil) -> String {
        let sent = sentTo.map { #"["{\"type\":\"ark\",\"value\":\"\#($0)\"}"]"# } ?? "[]"
        return """
        [{"id": 7, "status": "\(status)", "subsystem_name": "\(name)", "subsystem_kind": "\(kind)",
          "intended_balance_sats": 0, "effective_balance_sats": 0, "offchain_fee_sats": 0,
          "sent_to_addresses": \(sent), "received_on_addresses": [],
          "input_vtxo_ids": ["in"], "output_vtxo_ids": [], "exited_vtxo_ids": [], "metadata_json": "",
          "created_at": "2026-12-23T08:00:00.000+00:00", "updated_at": "2026-12-23T08:00:00.000+00:00",
          "completed_at": null}]
        """
    }

    private func insert(_ json: String, ownAddress: String? = nil) async throws -> (ModelContainer, PersistentTransaction) {
        let container = try makeContainer()
        let context = container.mainContext
        if let ownAddress {
            context.insert(PersistentAddress(
                address: ownAddress, addressType: .ark, generatedAt: Date(), derivationIndex: nil, generatedBy: .auto
            ))
            try context.save()
        }
        let tasks = TaskDeduplicationManager()
        let service = TransactionService(wallet: MockBarkWallet(), taskManager: tasks)
        service.setModelContext(context)
        service.setAddressService(AddressService(wallet: MockBarkWallet(), taskManager: tasks, modelContext: context))
        await service.upsertTransactionsFromServerData(json)
        return (container, try #require(try context.fetch(FetchDescriptor<PersistentTransaction>()).first))
    }

    @Test("A new refresh is hidden from Activity from its first save", arguments: ["pending", "successful", "failed"])
    func newRefreshIsHidden(status: String) async throws {
        let (container, row) = try await insert(movement(name: "bark.round", kind: "refresh", status: status))
        #expect(row.category == .refresh)
        #expect(TransactionVisibility.isHiddenFromActivity(
            category: row.category, status: row.transactionStatus, fees: row.fees
        ))
        // Still tagged as a move between the user's own balances
        #expect(row.liveTagAssignments.compactMap { $0.tag?.name } == ["Balance"])
        _ = container
    }

    @Test("A send to an own address keeps its category and counts as internal")
    func ownSendStaysInternal() async throws {
        let (container, row) = try await insert(
            movement(name: "bark.arkoor", kind: "send", status: "successful", sentTo: "tark1own"),
            ownAddress: "tark1own"
        )
        #expect(row.category == .offchainTransfer)
        #expect(row.isInternalTransfer)
        _ = container
    }
}
