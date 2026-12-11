//
//  SlotRestoreDecision.swift
//  Arké
//
//  Whether the local wallet database may be replaced by the iCloud backup
//  slot at all (Features/Backup_Restore.md §2.14, contract rule 29). The
//  slot's date is the writing device's clock at the end of a backup pass and
//  orders backup passes, not wallet content: a lost primary that is still
//  alive after a takeover, or a device whose clock was ahead when a backup
//  was stamped, both produce a slot that reads newer by date while holding
//  older state. bark opens such a copy and the newer local database is then
//  discarded. Ordering by content was tried and rejected (the SQLite change
//  counter orders one lineage, and every target scenario is a fork; review
//  2026-12-10, §2.15). The sound signal is tenure, read from this device's
//  own clock on both sides.
//

import Foundation

/// Where the local database stands relative to this device's current
/// primary tenure.
nonisolated enum SlotRestoreDecision: Equatable, Sendable {
    /// The local database was written after this device became primary, so
    /// this device wrote it as the current primary and no other copy may
    /// supersede it. Nothing is restored, whatever the slot's date says.
    case localIsAuthoritative(localModified: Date, tenureStart: Date)
    /// The local database was last written before this device became
    /// primary this time: it is frozen from an earlier tenure (a demoted,
    /// unlinked or conflict-losing device being promoted again), and the
    /// slot written by the device that was primary in between may supersede
    /// it. The date rule and the identical-bytes guard decide, as before.
    case localPredatesTenure(localModified: Date, tenureStart: Date)
    /// One of the two dates is unknown, so tenure cannot be judged. The date
    /// rule decides, as before; the reason is for the log.
    case undetermined(reason: String)

    /// Pure decision. `localModified` is the local database file's
    /// modification date: bark's last write on this device's clock, except
    /// right after a slot restore, when `copyItem` has carried the other
    /// device's backup stamp over until bark writes (that copy then reads
    /// as predating the tenure and goes to the date rule, where it is the
    /// slot's own bytes). `primaryTenureStart` is this device's own registry
    /// row's `becamePrimaryAt` (or `registeredAt` for a row older than the
    /// field), nil when the row is missing or not primary. No inter-device
    /// skew applies; a clock that was ahead at the primary claim itself and
    /// corrected later leaves a window equal to the skew in which writes
    /// read as predating the tenure (review 2026-12-10, finding 3).
    static func decide(localModified: Date?, primaryTenureStart: Date?) -> SlotRestoreDecision {
        guard let localModified else { return .undetermined(reason: "local database date unreadable") }
        guard let primaryTenureStart else { return .undetermined(reason: "no primary tenure start on this device's row") }
        if localModified > primaryTenureStart {
            return .localIsAuthoritative(localModified: localModified, tenureStart: primaryTenureStart)
        }
        return .localPredatesTenure(localModified: localModified, tenureStart: primaryTenureStart)
    }
}
