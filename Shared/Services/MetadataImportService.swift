//
//  MetadataImportService.swift
//  Arké
//
//  Imports an arke-metadata file (see MetadataExportService for the DTOs and
//  Docs/Features/Metadata_Export_Import.md for the format contract). Merge is
//  upsert-by-identity and never deletes: UUID match first, then fallback
//  identity (tag name, contact address — never contact name), newest
//  updatedAt wins where a timestamp exists. Imported contact addresses pass
//  AddressValidator, and the preview lists every address an import adds to
//  an existing contact. Annotations apply only to transactions already
//  in the local store; unmatched ones are counted and reported — re-importing
//  after the transactions sync attaches them.
//

import Foundation
import SwiftData
import ArkeUI

// MARK: - Errors

enum MetadataImportError: LocalizedError {
    case notAnArkeMetadataFile
    case unsupportedVersion(Int)
    /// The store changed between the preview and Import (usually a CloudKit
    /// sync landing), so apply would write something the sheet didn't show
    case changedSincePreview

    var errorDescription: String? {
        switch self {
        case .notAnArkeMetadataFile:
            return String(localized: "metadata_import_error_invalid", defaultValue: "This file is not an Arké data export.")
        case .unsupportedVersion(let version):
            return String(localized: "metadata_import_error_version", defaultValue: "This export file (version \(version)) was created by a newer app version. Update the app to import it.")
        case .changedSincePreview:
            return String(localized: "metadata_import_error_changed", defaultValue: "Your contacts changed while the preview was open. Import the file again to review the changes.")
        }
    }
}

// MARK: - Merge Policy (pure, unit-testable without SwiftData)

enum MetadataImportPolicy {

    /// Shared normalization for identity matching (same recipe as
    /// ContactAddressService's normalizedAddress)
    static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Name matching for tags and contacts: the app-wide look-alike key
    /// (`NameComparisonKey`), so a Cyrillic "Alice" or "Alice\u{200B}" is the
    /// same name as "Alice". Addresses keep `normalize`; a look-alike
    /// character in an address is simply a different (invalid) address.
    static func normalizeName(_ value: String) -> String {
        NameComparisonKey.make(value)
    }

    /// Local tag the imported tag merges into, if any: UUID first, then name
    static func matchTag(importedId: UUID, importedName: String,
                         localIds: Set<UUID>, localIdsByName: [String: UUID]) -> UUID? {
        if localIds.contains(importedId) { return importedId }
        return localIdsByName[normalizeName(importedName)]
    }

    /// Local contact the imported contact merges into, if any: UUID first,
    /// then any shared address. Never by name alone — a foreign file could
    /// otherwise attach its addresses to a trusted contact that merely shares
    /// a name. planContacts skips a name-only match instead.
    static func matchContact(importedId: UUID, importedAddresses: [String],
                             localIds: Set<UUID>, localIdsByAddress: [String: UUID]) -> UUID? {
        if localIds.contains(importedId) { return importedId }
        for address in importedAddresses {
            if let match = localIdsByAddress[normalize(address)] { return match }
        }
        return nil
    }

    /// The destination an imported address string stands for, or nil when it
    /// is not a single payable address. Same parser as a hand-added address
    /// (ContactAddressService); the file's own format and network strings are
    /// never trusted. URIs are rejected because the app only stores bare
    /// addresses, so an export never contains one.
    static func validatedDestination(for address: String) -> PaymentDestination? {
        guard let request = AddressValidator.parsePaymentRequest(address),
              request.destinations.count == 1,
              let destination = request.primaryDestination,
              normalize(destination.address) == normalize(address) else {
            return nil
        }
        return destination
    }

    /// Which of a contact's imported addresses would be added: valid ones not
    /// already known — on any local contact, written earlier in this import,
    /// or earlier in the same list. An address never lands on a second contact,
    /// where it would make payment attribution ambiguous.
    static func planAddresses(_ imported: [ExportedContactAddress],
                              existingNormalized: Set<String>) -> MetadataImportAddressPlan {
        var seen = existingNormalized
        var plan = MetadataImportAddressPlan()
        for address in imported {
            guard let destination = validatedDestination(for: address.address) else {
                plan.rejectedCount += 1
                continue
            }
            guard seen.insert(normalize(destination.address)).inserted else { continue }
            plan.accepted.append(MetadataImportAddress(imported: address, destination: destination))
        }
        return plan
    }

    /// What the import does with each contact. Preview and apply both run
    /// this, and apply refuses to write when its plan's signature differs from
    /// the previewed one, so the sheet shows exactly what gets written.
    ///
    /// - A repeated UUID in the file is skipped (first wins).
    /// - A match (UUID or address) may add addresses; fields follow
    ///   newest-wins only on a UUID match, the same contact edited elsewhere,
    ///   and not when the new name is one another contact already uses.
    ///   A contact the user can't edit (faucet and other app-managed types)
    ///   takes nothing, since nothing written to it could be undone.
    /// - No match but a name the user already uses: skipped. Contact names
    ///   are unique in the app (ContactValidation), and a same-name contact
    ///   next to a trusted one is how a payment gets misdirected. Names
    ///   compare by `NameComparisonKey` (case, width, diacritics, invisible
    ///   characters and common Cyrillic/Greek look-alikes folded).
    /// - Otherwise the contact is created.
    static func planContacts(_ imported: [ExportedContact],
                             local: MetadataImportContactSnapshot) -> MetadataImportContactPlan {
        var plan = MetadataImportContactPlan()
        var knownAddresses = Set(local.idsByAddress.keys)
        var usedNames = Set(local.namesById.values.map { normalizeName($0) })
        var seenIds: Set<UUID> = []

        for contact in imported {
            guard seenIds.insert(contact.id).inserted else {
                plan.steps.append(MetadataImportContactStep(imported: contact, action: .skipDuplicateId))
                continue
            }

            let action: MetadataImportContactStep.Action
            if let localId = matchContact(importedId: contact.id, importedAddresses: contact.addresses.map(\.address),
                                          localIds: local.ids, localIdsByAddress: local.idsByAddress) {
                if local.lockedIds.contains(localId) {
                    action = .merge(localId: localId, overwriteFields: false, additions: [])
                } else {
                    let addresses = planAddresses(contact.addresses, existingNormalized: knownAddresses)
                    plan.rejectedAddresses += addresses.rejectedCount
                    let newName = normalizeName(contact.name)
                    let renamesOntoUsedName = newName != normalizeName(local.namesById[localId] ?? "")
                        && usedNames.contains(newName)
                    let overwrite = localId == contact.id
                        && !renamesOntoUsedName
                        && importedWins(importedUpdatedAt: contact.updatedAt,
                                        localUpdatedAt: local.updatedAtById[localId] ?? .distantFuture)
                    if overwrite { usedNames.insert(newName) }
                    action = .merge(localId: localId, overwriteFields: overwrite, additions: addresses.accepted)
                }
            } else if usedNames.contains(normalizeName(contact.name)) {
                action = .skipNameMatch
            } else {
                let addresses = planAddresses(contact.addresses, existingNormalized: knownAddresses)
                plan.rejectedAddresses += addresses.rejectedCount
                usedNames.insert(normalizeName(contact.name))
                action = .create(addresses: addresses.accepted)
            }

            for address in action.writtenAddresses {
                knownAddresses.insert(normalize(address.destination.address))
            }
            plan.steps.append(MetadataImportContactStep(imported: contact, action: action))
        }
        return plan
    }

    /// Timestamp for an address added to an existing contact: now, or just
    /// after the contact's newest address if that is later (a device with a
    /// fast clock), so the addition never sorts first and becomes the payee
    static func addedAddressStamp(after latest: Date?, now: Date = Date()) -> Date {
        guard let latest, latest >= now else { return now }
        return latest.addingTimeInterval(1)
    }

    /// Newest-wins for entities carrying an updatedAt timestamp
    static func importedWins(importedUpdatedAt: Date, localUpdatedAt: Date) -> Bool {
        importedUpdatedAt > localUpdatedAt
    }

    /// Transaction notes carry no timestamp to arbitrate with, so a local
    /// note is never overwritten — the imported note only fills a gap
    static func shouldApplyNote(imported: String?, local: String?) -> Bool {
        guard let imported, !imported.isEmpty else { return false }
        return local?.isEmpty != false
    }
}

/// An imported address that passed validation, with the destination the
/// validator derived from it
struct MetadataImportAddress {
    let imported: ExportedContactAddress
    let destination: PaymentDestination
}

struct MetadataImportAddressPlan {
    var accepted: [MetadataImportAddress] = []
    var rejectedCount = 0
}

/// Local contact facts the contact plan reads, taken once per preview or apply
struct MetadataImportContactSnapshot {
    var ids: Set<UUID> = []
    var idsByAddress: [String: UUID] = [:]
    var namesById: [UUID: String] = [:]
    var updatedAtById: [UUID: Date] = [:]
    /// Contacts the user can't edit (ContactType.canBeEdited)
    var lockedIds: Set<UUID> = []
    /// Newest address createdAt per contact, for stamping additions
    var latestAddressCreatedAtById: [UUID: Date] = [:]
}

struct MetadataImportContactStep {
    enum Action {
        case merge(localId: UUID, overwriteFields: Bool, additions: [MetadataImportAddress])
        case create(addresses: [MetadataImportAddress])
        case skipNameMatch
        case skipDuplicateId

        var writtenAddresses: [MetadataImportAddress] {
            switch self {
            case .merge(_, _, let additions): return additions
            case .create(let addresses): return addresses
            case .skipNameMatch, .skipDuplicateId: return []
            }
        }
    }

    let imported: ExportedContact
    let action: Action
}

struct MetadataImportContactPlan {
    var steps: [MetadataImportContactStep] = []
    /// Invalid addresses on contacts that are merged or created
    var rejectedAddresses = 0

    /// Everything the plan writes, in order; equal signatures mean preview and
    /// apply would write the same contacts and addresses
    var signature: [String] {
        steps.map { step in
            let id = step.imported.id.uuidString
            switch step.action {
            case .merge(let localId, let overwriteFields, let additions):
                let added = additions.map { MetadataImportPolicy.normalize($0.destination.address) }
                return "merge \(id) \(localId.uuidString) \(overwriteFields) \(added)"
            case .create(let addresses):
                return "create \(id) \(addresses.map { MetadataImportPolicy.normalize($0.destination.address) })"
            case .skipNameMatch:
                return "skipName \(id)"
            case .skipDuplicateId:
                return "skipId \(id)"
            }
        }
    }
}

// MARK: - Preview & Result

/// Addresses an import adds to a contact that already exists locally
struct MetadataImportAddressAddition: Identifiable {
    let contactId: UUID
    /// The local name, which is the contact the user recognises
    let contactName: String
    let destinations: [PaymentDestination]

    var id: UUID { contactId }
}

/// An existing contact the import renames (UUID match, newer in the file)
struct MetadataImportRename: Identifiable {
    let contactId: UUID
    let localName: String
    let importedName: String

    var id: UUID { contactId }
}

/// What an import would do — shown in the confirmation sheet before applying
struct MetadataImportPreview {
    let file: MetadataExportFile
    let newTags: Int
    let mergedTags: Int
    let newContacts: Int
    let mergedContacts: Int
    let matchedAnnotations: Int
    let unmatchedAnnotations: Int
    let willApplyProfile: Bool
    /// Per existing contact, the addresses the import adds to it
    let addressAdditions: [MetadataImportAddressAddition]
    /// Existing contacts the import renames
    let renames: [MetadataImportRename]
    /// Names of file contacts skipped because the name is already in use
    let skippedNames: [String]
    /// Imported addresses that are not valid and will be skipped
    let rejectedAddresses: Int
    /// Signature of the contact plan shown; apply checks it is unchanged
    let contactPlanSignature: [String]
}

struct MetadataImportResult {
    let createdTags: Int
    let createdContacts: Int
    let updatedContacts: Int
    let annotationsApplied: Int
    let annotationsSkipped: Int
    let profileApplied: Bool
}

// MARK: - Import Service

@MainActor
struct MetadataImportService {

    /// Decode and validate an export file. Probes format/version first so a
    /// newer file version fails with a clear message instead of a decode error.
    static func decode(_ data: Data) throws -> MetadataExportFile {
        struct EnvelopeProbe: Codable {
            var format: String
            var version: Int
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        guard let probe = try? decoder.decode(EnvelopeProbe.self, from: data),
              probe.format == MetadataExportFile.currentFormat else {
            throw MetadataImportError.notAnArkeMetadataFile
        }
        guard probe.version <= MetadataExportFile.currentVersion else {
            throw MetadataImportError.unsupportedVersion(probe.version)
        }

        do {
            return try decoder.decode(MetadataExportFile.self, from: data)
        } catch {
            throw MetadataImportError.notAnArkeMetadataFile
        }
    }

    /// Dry-run the merge against the local store for the confirmation sheet
    static func preview(file: MetadataExportFile, context: ModelContext) throws -> MetadataImportPreview {
        let local = try LocalSnapshot(context: context)

        var newTags = 0, mergedTags = 0
        for tag in file.tags {
            if MetadataImportPolicy.matchTag(importedId: tag.id, importedName: tag.name,
                                             localIds: local.tagIds, localIdsByName: local.tagIdsByName) != nil {
                mergedTags += 1
            } else {
                newTags += 1
            }
        }

        let snapshot = try contactSnapshot(context: context)
        let plan = MetadataImportPolicy.planContacts(file.contacts, local: snapshot)

        var newContacts = 0, mergedContacts = 0
        var additionsByContactId: [UUID: [PaymentDestination]] = [:]
        var additionOrder: [UUID] = []
        var renames: [MetadataImportRename] = []
        var skippedNames: [String] = []
        for step in plan.steps {
            switch step.action {
            case .merge(let localId, let overwriteFields, let additions):
                mergedContacts += 1
                let localName = snapshot.namesById[localId] ?? ""
                if overwriteFields, step.imported.name != localName {
                    renames.append(MetadataImportRename(contactId: localId, localName: localName,
                                                        importedName: step.imported.name))
                }
                guard !additions.isEmpty else { continue }
                if additionsByContactId[localId] == nil { additionOrder.append(localId) }
                additionsByContactId[localId, default: []].append(contentsOf: additions.map(\.destination))
            case .create:
                newContacts += 1
            case .skipNameMatch:
                skippedNames.append(step.imported.name)
            case .skipDuplicateId:
                continue
            }
        }
        let addressAdditions = additionOrder.map { id in
            MetadataImportAddressAddition(contactId: id, contactName: snapshot.namesById[id] ?? "",
                                          destinations: additionsByContactId[id] ?? [])
        }

        let matched = file.transactionAnnotations.filter { local.txids.contains($0.txid) }.count

        return MetadataImportPreview(
            file: file,
            newTags: newTags,
            mergedTags: mergedTags,
            newContacts: newContacts,
            mergedContacts: mergedContacts,
            matchedAnnotations: matched,
            unmatchedAnnotations: file.transactionAnnotations.count - matched,
            willApplyProfile: shouldApplyProfile(file.profile, context: context),
            addressAdditions: addressAdditions,
            renames: renames,
            skippedNames: skippedNames,
            rejectedAddresses: plan.rejectedAddresses,
            contactPlanSignature: plan.signature
        )
    }

    /// Apply the merge. Never deletes; saves once at the end. With
    /// `previewedContactPlan`, throws `changedSincePreview` before writing
    /// anything if the contacts would come out differently from the preview.
    static func apply(file: MetadataExportFile, context: ModelContext,
                      previewedContactPlan: [String]? = nil) throws -> MetadataImportResult {
        var createdTags = 0, createdContacts = 0, updatedContacts = 0
        var annotationsApplied = 0, annotationsSkipped = 0

        // Contacts are planned first so a changed plan aborts before any write
        let snapshot = try contactSnapshot(context: context)
        let plan = MetadataImportPolicy.planContacts(file.contacts, local: snapshot)
        if let previewedContactPlan, previewedContactPlan != plan.signature {
            throw MetadataImportError.changedSincePreview
        }

        // Tags — build the importedTagId → local model map used by annotations.
        // On a UUID match the imported fields win (same tag edited elsewhere);
        // on a name match the local tag stays untouched and just absorbs the
        // imported id's assignments (no timestamp to arbitrate fields with).
        let localTags = try context.fetch(FetchDescriptor<PersistentTag>())
        var tagsById = Dictionary(localTags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var tagsByName = Dictionary(localTags.map { (MetadataImportPolicy.normalizeName($0.name), $0) }, uniquingKeysWith: { first, _ in first })

        var tagForImportedId: [UUID: PersistentTag] = [:]
        for imported in file.tags {
            if let byId = tagsById[imported.id] {
                byId.name = imported.name
                byId.colorHex = imported.colorHex
                byId.emoji = imported.emoji
                tagForImportedId[imported.id] = byId
            } else if let byName = tagsByName[MetadataImportPolicy.normalizeName(imported.name)] {
                tagForImportedId[imported.id] = byName
            } else {
                let tag = PersistentTag(id: imported.id, name: imported.name, colorHex: imported.colorHex,
                                        emoji: imported.emoji, createdDate: imported.createdDate,
                                        isSystemTag: imported.isSystemTag)
                context.insert(tag)
                tagsById[tag.id] = tag
                tagsByName[MetadataImportPolicy.normalizeName(tag.name)] = tag
                tagForImportedId[imported.id] = tag
                createdTags += 1
            }
        }

        // Contacts — executes the plan the preview showed
        let localContacts = try context.fetch(FetchDescriptor<PersistentContact>())
        let contactsById = Dictionary(localContacts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Running per contact, so two file contacts merging into one local
        // contact both stamp after everything already on it
        var latestCreatedAtById = snapshot.latestAddressCreatedAtById

        var contactForImportedId: [UUID: PersistentContact] = [:]
        for step in plan.steps {
            let imported = step.imported
            switch step.action {
            case .merge(let localId, let overwriteFields, let additions):
                guard let existing = contactsById[localId] else { continue }
                if overwriteFields {
                    existing.cachedName = imported.name
                    existing.notes = imported.notes
                    existing.avatarData = imported.avatarData
                    // Keep the imported timestamp so newest-wins stays stable
                    // across devices and repeated imports
                    existing.updatedAt = imported.updatedAt
                    updatedContacts += 1
                }
                // Never primary, fresh row id, stamped after the contact's
                // newest address: the payee is the primary, else the oldest
                // address (liveAddresses sorts by createdAt), so a file's flag
                // or a back-dated timestamp can't redirect a trusted contact
                for planned in additions {
                    let stamp = MetadataImportPolicy.addedAddressStamp(after: latestCreatedAtById[localId])
                    insertAddress(planned, id: UUID(), isPrimary: false, createdAt: stamp, updatedAt: stamp,
                                  into: existing, context: context)
                    latestCreatedAtById[localId] = stamp
                }
                contactForImportedId[imported.id] = existing

            case .create(let addresses):
                // contactType never comes from the file: the app-managed types
                // can't be edited or deleted, so a file could lock a contact
                let contact = PersistentContact(id: imported.id, cachedName: imported.name, notes: imported.notes,
                                                avatarData: imported.avatarData, createdAt: imported.createdAt,
                                                updatedAt: imported.updatedAt)
                context.insert(contact)
                // A contact the import creates keeps the file's values
                var hasPrimary = false
                for planned in addresses {
                    let isPrimary = planned.imported.isPrimary && !hasPrimary
                    insertAddress(planned, id: planned.imported.id, isPrimary: isPrimary,
                                  createdAt: planned.imported.createdAt, updatedAt: planned.imported.updatedAt,
                                  into: contact, context: context)
                    hasPrimary = hasPrimary || isPrimary
                }
                contactForImportedId[imported.id] = contact
                createdContacts += 1

            case .skipNameMatch, .skipDuplicateId:
                continue
            }
        }

        // Annotations — only for transactions already in the store
        let localTransactions = try context.fetch(FetchDescriptor<PersistentTransaction>())
        let transactionsByTxid = Dictionary(localTransactions.map { ($0.txid, $0) }, uniquingKeysWith: { first, _ in first })

        for annotation in file.transactionAnnotations {
            guard let transaction = transactionsByTxid[annotation.txid] else {
                annotationsSkipped += 1
                continue
            }

            if MetadataImportPolicy.shouldApplyNote(imported: annotation.notes, local: transaction.notes) {
                transaction.notes = annotation.notes
            }

            // Fetch-resolved (associatedTags/associatedContacts): the cached
            // assignment arrays can list rows a CloudKit import already deleted
            let existingTagIds = Set(transaction.associatedTags.map(\.id))
            for assignment in annotation.tagAssignments {
                guard let tag = tagForImportedId[assignment.tagId], !existingTagIds.contains(tag.id) else { continue }
                context.insert(TransactionTagAssignment(tag: tag, transaction: transaction, assignedDate: assignment.assignedDate))
            }

            let existingContactIds = Set(transaction.associatedContacts.map(\.id))
            for assignment in annotation.contactAssignments {
                guard let contact = contactForImportedId[assignment.contactId], !existingContactIds.contains(contact.id) else { continue }
                context.insert(TransactionContactAssignment(contact: contact, transaction: transaction, assignedDate: assignment.assignedDate))
            }

            annotationsApplied += 1
        }

        // Profile — only if unconfigured locally, or the imported one is newer
        var profileApplied = false
        if let imported = file.profile, shouldApplyProfile(imported, context: context) {
            let profiles = try context.fetch(FetchDescriptor<UserProfile>())
            if let existing = profiles.first {
                existing.name = imported.name
                existing.avatarData = imported.avatarData
                existing.updatedAt = imported.updatedAt
            } else {
                context.insert(UserProfile(name: imported.name, avatarData: imported.avatarData,
                                           createdAt: imported.createdAt, updatedAt: imported.updatedAt))
            }
            profileApplied = true
        }

        try context.save()

        return MetadataImportResult(
            createdTags: createdTags,
            createdContacts: createdContacts,
            updatedContacts: updatedContacts,
            annotationsApplied: annotationsApplied,
            annotationsSkipped: annotationsSkipped,
            profileApplied: profileApplied
        )
    }

    // MARK: - Helpers

    /// Local store lookups for the dry-run preview
    private struct LocalSnapshot {
        let tagIds: Set<UUID>
        let tagIdsByName: [String: UUID]
        let txids: Set<String>

        init(context: ModelContext) throws {
            let tags = try context.fetch(FetchDescriptor<PersistentTag>())
            tagIds = Set(tags.map(\.id))
            tagIdsByName = Dictionary(tags.map { (MetadataImportPolicy.normalizeName($0.name), $0.id) }, uniquingKeysWith: { first, _ in first })

            let transactions = try context.fetch(FetchDescriptor<PersistentTransaction>())
            txids = Set(transactions.map(\.txid))
        }
    }

    private static func shouldApplyProfile(_ imported: ExportedProfile?, context: ModelContext) -> Bool {
        guard let imported else { return false }
        let profiles = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        guard let existing = profiles.first(where: { $0.isConfigured }) else { return true }
        return MetadataImportPolicy.importedWins(importedUpdatedAt: imported.updatedAt, localUpdatedAt: existing.updatedAt)
    }

    /// Local contact facts for planContacts. Sorted by id so that when two
    /// local contacts share an address, preview and apply pick the same one.
    private static func contactSnapshot(context: ModelContext) throws -> MetadataImportContactSnapshot {
        let contacts = try context.fetch(FetchDescriptor<PersistentContact>())
            .sorted { $0.id.uuidString < $1.id.uuidString }
        var snapshot = MetadataImportContactSnapshot()
        for contact in contacts {
            snapshot.ids.insert(contact.id)
            snapshot.namesById[contact.id] = snapshot.namesById[contact.id] ?? contact.cachedName
            snapshot.updatedAtById[contact.id] = snapshot.updatedAtById[contact.id] ?? contact.updatedAt
            if !contact.type.canBeEdited { snapshot.lockedIds.insert(contact.id) }
            // liveAddresses: the cached array can hold import-deleted rows
            for address in contact.liveAddresses {
                if snapshot.idsByAddress[address.normalizedAddress] == nil {
                    snapshot.idsByAddress[address.normalizedAddress] = contact.id
                }
                snapshot.latestAddressCreatedAtById[contact.id] = max(
                    snapshot.latestAddressCreatedAtById[contact.id] ?? address.createdAt, address.createdAt)
            }
        }
        return snapshot
    }

    /// Insert one validated address; format and network come from the
    /// validator, never from the file
    private static func insertAddress(_ planned: MetadataImportAddress, id: UUID, isPrimary: Bool,
                                      createdAt: Date, updatedAt: Date,
                                      into contact: PersistentContact, context: ModelContext) {
        let destination = planned.destination
        let address = PersistentContactAddress(
            id: id,
            address: destination.address,
            normalizedAddress: MetadataImportPolicy.normalize(destination.address),
            format: destination.format,
            label: planned.imported.label,
            isPrimary: isPrimary,
            network: destination.network,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        address.contact = contact
        context.insert(address)
    }
}
