//
//  MetadataImportLogicTests.swift
//  Arke
//
//  Tests for the metadata import merge policy (pure functions) and the
//  export → import round-trip / merge semantics against an in-memory store.
//  Format contract: Docs/Features/Metadata_Export_Import.md.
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

@Suite("Metadata Import Policy Tests")
struct MetadataImportPolicyTests {

    @Test("Normalization trims whitespace and lowercases")
    func normalization() {
        #expect(MetadataImportPolicy.normalize("  Groceries ") == "groceries")
        #expect(MetadataImportPolicy.normalize("TARK1abc") == "tark1abc")
    }

    @Test("Tag matching prefers UUID over name")
    func tagMatchPrecedence() {
        let sharedId = UUID()
        let nameMatchId = UUID()
        let byName = ["groceries": nameMatchId]

        // UUID present locally wins even when a different tag shares the name
        #expect(MetadataImportPolicy.matchTag(importedId: sharedId, importedName: "Groceries",
                                              localIds: [sharedId], localIdsByName: byName) == sharedId)
        // No UUID match falls back to the normalized name
        #expect(MetadataImportPolicy.matchTag(importedId: UUID(), importedName: " GROCERIES ",
                                              localIds: [], localIdsByName: byName) == nameMatchId)
        // Neither matches
        #expect(MetadataImportPolicy.matchTag(importedId: UUID(), importedName: "Rent",
                                              localIds: [], localIdsByName: byName) == nil)
    }

    @Test("Contact matching is UUID, then address, and never by name alone")
    func contactMatchPrecedence() {
        let idMatch = UUID()
        let addressMatch = UUID()
        let byAddress = ["tark1shared": addressMatch]

        #expect(MetadataImportPolicy.matchContact(importedId: idMatch, importedAddresses: ["TARK1shared"],
                                                  localIds: [idMatch], localIdsByAddress: byAddress) == idMatch)
        #expect(MetadataImportPolicy.matchContact(importedId: UUID(), importedAddresses: ["TARK1shared"],
                                                  localIds: [], localIdsByAddress: byAddress) == addressMatch)
        #expect(MetadataImportPolicy.matchContact(importedId: UUID(), importedAddresses: ["tark1other"],
                                                  localIds: [], localIdsByAddress: byAddress) == nil)
    }

    @Test("Address plan skips invalid and known addresses, and takes the format from the validator")
    func addressPlan() {
        func address(_ value: String, format: String = "Bitcoin") -> ExportedContactAddress {
            ExportedContactAddress(id: UUID(), address: value, format: format, label: nil, isPrimary: false,
                                   network: "mainnet", createdAt: Date(), updatedAt: Date())
        }

        let plan = MetadataImportPolicy.planAddresses([
            address("tark1known"),                                          // already on the contact
            address("not an address"),                                      // invalid
            address("bitcoin:bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq"),  // URI, never stored by the app
            address("tark1new", format: "Bogus"),                           // valid; file format ignored
            address("TARK1NEW")                                             // duplicate within the file
        ], existingNormalized: ["tark1known"])

        #expect(plan.rejectedCount == 2)
        #expect(plan.accepted.count == 1)
        #expect(plan.accepted.first?.destination.format == .ark)
        #expect(plan.accepted.first?.destination.network == .signet)
    }

    @Test("An address added to an existing contact is stamped after its newest address")
    func addedAddressStamp() {
        let now = Date(timeIntervalSince1970: 5000)
        #expect(MetadataImportPolicy.addedAddressStamp(after: nil, now: now) == now)
        #expect(MetadataImportPolicy.addedAddressStamp(after: Date(timeIntervalSince1970: 4000), now: now) == now)
        // A row from a device with a fast clock: the addition still sorts after it
        #expect(MetadataImportPolicy.addedAddressStamp(after: Date(timeIntervalSince1970: 9000), now: now)
                == Date(timeIntervalSince1970: 9001))
    }

    @Test("Newest-wins is a strict comparison")
    func newestWins() {
        let older = Date(timeIntervalSince1970: 1000)
        let newer = Date(timeIntervalSince1970: 2000)
        #expect(MetadataImportPolicy.importedWins(importedUpdatedAt: newer, localUpdatedAt: older))
        #expect(!MetadataImportPolicy.importedWins(importedUpdatedAt: older, localUpdatedAt: newer))
        #expect(!MetadataImportPolicy.importedWins(importedUpdatedAt: older, localUpdatedAt: older))
    }

    @Test("Imported notes only fill empty local notes")
    func noteFillPolicy() {
        #expect(MetadataImportPolicy.shouldApplyNote(imported: "coffee", local: nil))
        #expect(MetadataImportPolicy.shouldApplyNote(imported: "coffee", local: ""))
        #expect(!MetadataImportPolicy.shouldApplyNote(imported: "coffee", local: "existing"))
        #expect(!MetadataImportPolicy.shouldApplyNote(imported: nil, local: nil))
        #expect(!MetadataImportPolicy.shouldApplyNote(imported: "", local: nil))
    }
}

@Suite("Metadata Import Service Tests")
@MainActor
struct MetadataImportServiceTests {

    // MARK: - Test Setup

    private func createTestContainer() throws -> ModelContainer {
        let schema = Schema([
            PersistentTransaction.self,
            PersistentTag.self,
            TransactionTagAssignment.self,
            PersistentContact.self,
            TransactionContactAssignment.self,
            PersistentContactAddress.self,
            PendingPaymentMetadata.self,
            PendingTagAssignment.self,
            UserProfile.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    private func makeTransaction(txid: String, notes: String? = nil) -> PersistentTransaction {
        PersistentTransaction(txid: txid, movementId: nil, type: .sent, amount: 1000,
                              date: Date(), status: .confirmed, address: nil, notes: notes)
    }

    // MARK: - Decode

    @Test("Decoding rejects non-arke files and future versions")
    func decodeValidation() throws {
        #expect(throws: MetadataImportError.self) {
            _ = try MetadataImportService.decode(Data("{\"foo\": 1}".utf8))
        }
        #expect(throws: MetadataImportError.self) {
            _ = try MetadataImportService.decode(Data("not json".utf8))
        }
        #expect(throws: MetadataImportError.self) {
            _ = try MetadataImportService.decode(Data("{\"format\": \"arke-metadata\", \"version\": 99}".utf8))
        }
    }

    // MARK: - Round-Trip

    @Test("Export from one store imports losslessly into another")
    func roundTrip() throws {
        // Source store: profile, tag, contact with address, annotated transaction
        let source = try createTestContainer()
        let sourceContext = source.mainContext

        sourceContext.insert(UserProfile(name: "Christoph", avatarData: Data([1, 2, 3])))

        let tag = PersistentTag(name: "Groceries", colorHex: "#00FF00", emoji: "🛒")
        sourceContext.insert(tag)

        let contact = PersistentContact(cachedName: "Alice", notes: "friend")
        sourceContext.insert(contact)
        let address = PersistentContactAddress(address: "TARK1abc", normalizedAddress: "tark1abc",
                                               format: .ark, label: "Spending", isPrimary: true)
        address.contact = contact
        sourceContext.insert(address)

        let transaction = makeTransaction(txid: "tx1", notes: "weekly shop")
        sourceContext.insert(transaction)
        sourceContext.insert(TransactionTagAssignment(tag: tag, transaction: transaction))
        sourceContext.insert(TransactionContactAssignment(contact: contact, transaction: transaction))
        try sourceContext.save()

        let data = try MetadataExportService.makeExportData(context: sourceContext)
        let file = try MetadataImportService.decode(data)

        // Destination store: only the bare transaction exists (came from wallet sync)
        let destination = try createTestContainer()
        let destContext = destination.mainContext
        destContext.insert(makeTransaction(txid: "tx1"))
        try destContext.save()

        let preview = try MetadataImportService.preview(file: file, context: destContext)
        #expect(preview.newTags == 1)
        #expect(preview.newContacts == 1)
        #expect(preview.matchedAnnotations == 1)
        #expect(preview.unmatchedAnnotations == 0)
        #expect(preview.willApplyProfile)

        let result = try MetadataImportService.apply(file: file, context: destContext)
        #expect(result.createdTags == 1)
        #expect(result.createdContacts == 1)
        #expect(result.annotationsApplied == 1)
        #expect(result.profileApplied)

        let importedContacts = try destContext.fetch(FetchDescriptor<PersistentContact>())
        #expect(importedContacts.count == 1)
        #expect(importedContacts.first?.cachedName == "Alice")
        #expect(importedContacts.first?.addresses?.first?.normalizedAddress == "tark1abc")
        #expect(importedContacts.first?.addresses?.first?.isPrimary == true)

        let importedTransaction = try destContext.fetch(FetchDescriptor<PersistentTransaction>()).first
        #expect(importedTransaction?.notes == "weekly shop")
        #expect(importedTransaction?.tagAssignments?.count == 1)
        #expect(importedTransaction?.contactAssignments?.count == 1)

        let profile = try destContext.fetch(FetchDescriptor<UserProfile>()).first
        #expect(profile?.name == "Christoph")
    }

    // MARK: - Merge Semantics

    @Test("UUID-matched contact: newer import overwrites, older import is ignored")
    func contactNewestWins() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let older = Date(timeIntervalSince1970: 1000)
        let newer = Date(timeIntervalSince1970: 2000)

        let contactId = UUID()
        let local = PersistentContact(id: contactId, cachedName: "Alice Local", updatedAt: newer)
        context.insert(local)
        try context.save()

        // Older import loses: fields stay local
        var file = emptyFile()
        file.contacts = [ExportedContact(id: contactId, name: "Alice Old", notes: nil, avatarData: nil,
                                         contactType: "standard", createdAt: older, updatedAt: older, addresses: [])]
        var result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.updatedContacts == 0)
        #expect(local.cachedName == "Alice Local")

        // Newer import wins: fields and timestamp adopt the imported values
        let newest = Date(timeIntervalSince1970: 3000)
        file.contacts = [ExportedContact(id: contactId, name: "Alice New", notes: "updated", avatarData: nil,
                                         contactType: "standard", createdAt: older, updatedAt: newest, addresses: [])]
        result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.updatedContacts == 1)
        #expect(local.cachedName == "Alice New")
        #expect(local.updatedAt == newest)
    }

    @Test("Name-matched tag does not duplicate and absorbs assignments")
    func tagNameMerge() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let localTag = PersistentTag(name: "Groceries", colorHex: "#111111", emoji: "🥕")
        context.insert(localTag)
        context.insert(makeTransaction(txid: "tx1"))
        try context.save()

        var file = emptyFile()
        let importedTagId = UUID()
        file.tags = [ExportedTag(id: importedTagId, name: " groceries ", colorHex: "#222222",
                                 emoji: "🛒", createdDate: Date(), isSystemTag: false)]
        file.transactionAnnotations = [ExportedTransactionAnnotation(
            txid: "tx1", notes: nil,
            tagAssignments: [ExportedTagAssignment(tagId: importedTagId, assignedDate: Date())],
            contactAssignments: [])]

        let result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.createdTags == 0)

        // The assignment landed on the existing local tag; its fields are untouched
        let tags = try context.fetch(FetchDescriptor<PersistentTag>())
        #expect(tags.count == 1)
        #expect(tags.first?.colorHex == "#111111")
        #expect(tags.first?.tagAssignments?.count == 1)
    }

    @Test("Existing local notes and assignments survive a re-import")
    func importIsIdempotentAndNonDestructive() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let tag = PersistentTag(name: "Rent", colorHex: "#333333", emoji: "🏠")
        context.insert(tag)
        let transaction = makeTransaction(txid: "tx1", notes: "my own note")
        context.insert(transaction)
        try context.save()

        var file = emptyFile()
        file.tags = [ExportedTag(id: tag.id, name: "Rent", colorHex: "#333333", emoji: "🏠",
                                 createdDate: Date(), isSystemTag: false)]
        file.transactionAnnotations = [ExportedTransactionAnnotation(
            txid: "tx1", notes: "imported note",
            tagAssignments: [ExportedTagAssignment(tagId: tag.id, assignedDate: Date())],
            contactAssignments: [])]

        // Apply twice: the local note survives and the assignment isn't duplicated
        _ = try MetadataImportService.apply(file: file, context: context)
        _ = try MetadataImportService.apply(file: file, context: context)

        #expect(transaction.notes == "my own note")
        #expect(transaction.tagAssignments?.count == 1)
    }

    @Test("Annotations for unknown transactions are skipped and counted")
    func unmatchedAnnotations() throws {
        let container = try createTestContainer()
        let context = container.mainContext
        try context.save()

        var file = emptyFile()
        file.transactionAnnotations = [ExportedTransactionAnnotation(txid: "unknown", notes: "hi",
                                                                     tagAssignments: [], contactAssignments: [])]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.unmatchedAnnotations == 1)

        let result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.annotationsApplied == 0)
        #expect(result.annotationsSkipped == 1)
    }

    @Test("Configured local profile only yields to a newer import")
    func profileMerge() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let newer = Date(timeIntervalSince1970: 2000)
        context.insert(UserProfile(name: "Local Me", updatedAt: newer))
        try context.save()

        var file = emptyFile()
        file.profile = ExportedProfile(name: "Old Me", avatarData: nil,
                                       createdAt: Date(timeIntervalSince1970: 500),
                                       updatedAt: Date(timeIntervalSince1970: 1000))
        var result = try MetadataImportService.apply(file: file, context: context)
        #expect(!result.profileApplied)

        file.profile = ExportedProfile(name: "New Me", avatarData: nil,
                                       createdAt: Date(timeIntervalSince1970: 500),
                                       updatedAt: Date(timeIntervalSince1970: 3000))
        result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.profileApplied)
        #expect(try context.fetch(FetchDescriptor<UserProfile>()).first?.name == "New Me")
    }

    // MARK: - Foreign files and existing contacts

    @Test("A contact that shares only a name is skipped, not merged and not duplicated")
    func nameOnlyMatchIsSkipped() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let local = PersistentContact(cachedName: "Alice")
        context.insert(local)
        try context.save()

        var file = emptyFile()
        file.contacts = [ExportedContact(id: UUID(), name: " alice ", notes: nil, avatarData: nil,
                                         contactType: "standard", createdAt: Date(), updatedAt: Date(),
                                         addresses: [exportedAddress("tark1stranger", isPrimary: true)])]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.newContacts == 0)
        #expect(preview.mergedContacts == 0)
        #expect(preview.skippedNames == [" alice "])

        let result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.createdContacts == 0)
        #expect(try context.fetch(FetchDescriptor<PersistentContact>()).count == 1)
        #expect(local.liveAddresses.isEmpty)
    }

    @Test("An address held by another local contact is never added to the matched one")
    func addressOfAnotherContactNotAdded() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        for (name, value) in [("Alice", "tark1alice"), ("Bob", "tark1bob")] {
            let contact = PersistentContact(cachedName: name)
            context.insert(contact)
            let address = PersistentContactAddress(address: value, normalizedAddress: value, format: .ark)
            address.contact = contact
            context.insert(address)
        }
        try context.save()

        var file = emptyFile()
        file.contacts = [ExportedContact(id: UUID(), name: "X", notes: nil, avatarData: nil, contactType: "standard",
                                         createdAt: Date(), updatedAt: Date(),
                                         addresses: [exportedAddress("tark1alice"), exportedAddress("tark1bob")])]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.addressAdditions.isEmpty)

        _ = try MetadataImportService.apply(file: file, context: context)
        let holders = try context.fetch(FetchDescriptor<PersistentContactAddress>())
            .filter { $0.normalizedAddress == "tark1bob" }
        #expect(holders.count == 1)
    }

    @Test("A contact the user can't edit takes no imported addresses or fields")
    func lockedContactUntouched() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let faucet = PersistentContact(cachedName: "Faucet", updatedAt: Date(timeIntervalSince1970: 1000),
                                       contactType: .faucet)
        context.insert(faucet)
        let own = PersistentContactAddress(address: "tark1faucet", normalizedAddress: "tark1faucet", format: .ark)
        own.contact = faucet
        context.insert(own)
        try context.save()

        var file = emptyFile()
        file.contacts = [ExportedContact(id: faucet.id, name: "Renamed", notes: nil, avatarData: nil,
                                         contactType: "standard", createdAt: Date(),
                                         updatedAt: Date(timeIntervalSince1970: 4_000_000_000),
                                         addresses: [exportedAddress("tark1faucet"), exportedAddress("tark1extra")])]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.addressAdditions.isEmpty)
        #expect(preview.renames.isEmpty)

        _ = try MetadataImportService.apply(file: file, context: context)
        #expect(faucet.cachedName == "Faucet")
        #expect(faucet.liveAddresses.count == 1)
    }

    @Test("A repeated contact UUID in the file is skipped, so preview and apply agree")
    func duplicateIdInFile() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let id = UUID()
        var file = emptyFile()
        file.contacts = [
            ExportedContact(id: id, name: "Bob's Pizza", notes: nil, avatarData: nil, contactType: "standard",
                            createdAt: Date(), updatedAt: Date(timeIntervalSince1970: 1000),
                            addresses: [exportedAddress("tark1pizza", isPrimary: true)]),
            ExportedContact(id: id, name: "Alice", notes: nil, avatarData: nil, contactType: "standard",
                            createdAt: Date(), updatedAt: Date(timeIntervalSince1970: 2000),
                            addresses: [exportedAddress("tark1other")])
        ]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.newContacts == 1)

        let result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.createdContacts == 1)
        let contact = try context.fetch(FetchDescriptor<PersistentContact>()).first
        #expect(contact?.cachedName == "Bob's Pizza")
        #expect(contact?.liveAddresses.map(\.normalizedAddress) == ["tark1pizza"])
    }

    @Test("A newer UUID-matched contact's rename is disclosed")
    func renameDisclosed() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let local = PersistentContact(cachedName: "Bob's Pizza", updatedAt: Date(timeIntervalSince1970: 1000))
        context.insert(local)
        try context.save()

        var file = emptyFile()
        file.contacts = [ExportedContact(id: local.id, name: "Alice", notes: nil, avatarData: nil,
                                         contactType: "standard", createdAt: Date(),
                                         updatedAt: Date(timeIntervalSince1970: 2000), addresses: [])]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.renames.map(\.localName) == ["Bob's Pizza"])
        #expect(preview.renames.map(\.importedName) == ["Alice"])
    }

    @Test("Addresses merged into an existing contact are disclosed and never become its payee")
    func mergedAddressesNeverBecomePayee() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        // A local contact with one non-primary address: its payee is the oldest address
        let localCreated = Date(timeIntervalSince1970: 1_000_000)
        let local = PersistentContact(cachedName: "Alice")
        context.insert(local)
        let own = PersistentContactAddress(address: "tark1alice", normalizedAddress: "tark1alice", format: .ark,
                                           isPrimary: false, createdAt: localCreated, updatedAt: localCreated)
        own.contact = local
        context.insert(own)
        try context.save()

        // A foreign file matches by the shared address and brings a primary,
        // back-dated address plus an invalid one
        var file = emptyFile()
        file.contacts = [ExportedContact(id: UUID(), name: "Someone", notes: nil, avatarData: nil,
                                         contactType: "standard", createdAt: Date(), updatedAt: Date(),
                                         addresses: [exportedAddress("tark1alice"),
                                                     exportedAddress("tark1attacker", isPrimary: true,
                                                                     createdAt: Date(timeIntervalSince1970: 0)),
                                                     exportedAddress("garbage")])]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.mergedContacts == 1)
        #expect(preview.rejectedAddresses == 1)
        #expect(preview.addressAdditions.count == 1)
        #expect(preview.addressAdditions.first?.contactName == "Alice")
        #expect(preview.addressAdditions.first?.destinations.map(\.address) == ["tark1attacker"])

        _ = try MetadataImportService.apply(file: file, context: context)

        let addresses = local.liveAddresses
        #expect(addresses.count == 2)
        #expect(addresses.allSatisfy { !$0.isPrimary })
        // liveAddresses sorts by createdAt, so the contact's own address stays first
        #expect(addresses.first?.normalizedAddress == "tark1alice")
        #expect(addresses.last?.createdAt ?? .distantPast > localCreated)
    }

    @Test("An address match adds addresses but never renames or retypes the contact")
    func addressMatchKeepsLocalFields() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let local = PersistentContact(cachedName: "Alice", updatedAt: Date(timeIntervalSince1970: 1000))
        context.insert(local)
        let own = PersistentContactAddress(address: "tark1alice", normalizedAddress: "tark1alice", format: .ark)
        own.contact = local
        context.insert(own)
        try context.save()

        // Far-future timestamp and a locked type: both must be ignored
        var file = emptyFile()
        file.contacts = [ExportedContact(id: UUID(), name: "Renamed", notes: "x", avatarData: nil,
                                         contactType: ContactType.developer.rawValue,
                                         createdAt: Date(), updatedAt: Date(timeIntervalSince1970: 4_000_000_000),
                                         addresses: [exportedAddress("tark1alice"), exportedAddress("tark1extra")])]

        let result = try MetadataImportService.apply(file: file, context: context)
        #expect(result.updatedContacts == 0)
        #expect(local.cachedName == "Alice")
        #expect(local.type == .standard)
        #expect(local.updatedAt == Date(timeIntervalSince1970: 1000))
        #expect(local.liveAddresses.count == 2)
    }

    @Test("Imported contacts never carry a locked contact type")
    func newContactTypeIsStandard() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        var file = emptyFile()
        file.contacts = [ExportedContact(id: UUID(), name: "Faucet", notes: nil, avatarData: nil,
                                         contactType: ContactType.faucet.rawValue, createdAt: Date(), updatedAt: Date(),
                                         addresses: [])]
        _ = try MetadataImportService.apply(file: file, context: context)

        #expect(try context.fetch(FetchDescriptor<PersistentContact>()).first?.type == .standard)
    }

    @Test("Two imported contacts merging into one local contact add a shared address once")
    func repeatedAdditionWrittenOnce() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let local = PersistentContact(cachedName: "Alice")
        context.insert(local)
        let own = PersistentContactAddress(address: "tark1alice", normalizedAddress: "tark1alice", format: .ark)
        own.contact = local
        context.insert(own)
        try context.save()

        func twin() -> ExportedContact {
            ExportedContact(id: UUID(), name: "A", notes: nil, avatarData: nil, contactType: "standard",
                            createdAt: Date(), updatedAt: Date(),
                            addresses: [exportedAddress("tark1alice"), exportedAddress("tark1extra")])
        }
        var file = emptyFile()
        file.contacts = [twin(), twin()]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.addressAdditions.flatMap(\.destinations).count == 1)

        _ = try MetadataImportService.apply(file: file, context: context)
        #expect(local.liveAddresses.count == 2)
    }

    @Test("Apply refuses to write when contacts changed after the preview")
    func changedSincePreview() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        var file = emptyFile()
        file.contacts = [ExportedContact(id: UUID(), name: "F", notes: nil, avatarData: nil, contactType: "standard",
                                         createdAt: Date(), updatedAt: Date(),
                                         addresses: [exportedAddress("tark1alice"), exportedAddress("tark1x")])]
        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.newContacts == 1)

        // Alice arrives (a CloudKit sync) while the sheet is open: F would now merge into her
        let alice = PersistentContact(cachedName: "Alice")
        context.insert(alice)
        let own = PersistentContactAddress(address: "tark1alice", normalizedAddress: "tark1alice", format: .ark)
        own.contact = alice
        context.insert(own)
        try context.save()

        #expect(throws: MetadataImportError.self) {
            _ = try MetadataImportService.apply(file: file, context: context,
                                                previewedContactPlan: preview.contactPlanSignature)
        }
        #expect(alice.liveAddresses.count == 1)
    }

    @Test("A UUID-matched rename onto a name another contact uses is not applied")
    func renameOntoUsedNameRefused() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        let bob = PersistentContact(cachedName: "Bob", updatedAt: Date(timeIntervalSince1970: 1000))
        context.insert(bob)
        context.insert(PersistentContact(cachedName: "Alice"))
        try context.save()

        var file = emptyFile()
        file.contacts = [ExportedContact(id: bob.id, name: "alice", notes: nil, avatarData: nil,
                                         contactType: "standard", createdAt: Date(),
                                         updatedAt: Date(timeIntervalSince1970: 2000), addresses: [])]

        let preview = try MetadataImportService.preview(file: file, context: context)
        #expect(preview.renames.isEmpty)

        _ = try MetadataImportService.apply(file: file, context: context,
                                            previewedContactPlan: preview.contactPlanSignature)
        #expect(bob.cachedName == "Bob")
    }

    @Test("A contact the import creates keeps the file's primary flag")
    func newContactKeepsPrimary() throws {
        let container = try createTestContainer()
        let context = container.mainContext

        var file = emptyFile()
        file.contacts = [ExportedContact(id: UUID(), name: "Bob", notes: nil, avatarData: nil,
                                         contactType: "standard", createdAt: Date(), updatedAt: Date(),
                                         addresses: [exportedAddress("tark1bob", isPrimary: true)])]

        _ = try MetadataImportService.apply(file: file, context: context)

        let contact = try context.fetch(FetchDescriptor<PersistentContact>()).first
        #expect(contact?.primaryAddress?.normalizedAddress == "tark1bob")
        #expect(contact?.primaryAddress?.format == .ark)
    }

    // MARK: - Helpers

    private func exportedAddress(_ address: String, isPrimary: Bool = false,
                                 createdAt: Date = Date()) -> ExportedContactAddress {
        ExportedContactAddress(id: UUID(), address: address, format: "Ark", label: nil, isPrimary: isPrimary,
                               network: "signet", createdAt: createdAt, updatedAt: createdAt)
    }

    private func emptyFile() -> MetadataExportFile {
        MetadataExportFile(format: MetadataExportFile.currentFormat,
                           version: MetadataExportFile.currentVersion,
                           exportedAt: Date(), appVersion: nil, network: "signet",
                           profile: nil, tags: [], contacts: [], transactionAnnotations: [])
    }
}
