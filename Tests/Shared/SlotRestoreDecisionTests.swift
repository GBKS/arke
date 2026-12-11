//
//  SlotRestoreDecisionTests.swift
//  ArkéTests
//
//  The tenure decision in front of the launch restore's date rule (contract
//  rule 29, Features/Backup_Restore.md §2.14). Failure modes: a primary's
//  own database treated as replaceable (the lost-primary and clock-skew
//  losses); a database frozen from an earlier tenure treated as
//  authoritative (the hand-back regression the change-counter rule had); an
//  unknown date silently decided.
//

import Foundation
import Testing

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Slot Restore Decision Tests")
struct SlotRestoreDecisionTests {

    private let tenureStart = Date(timeIntervalSince1970: 1_765_000_000)

    @Test("A database written after this device became primary is authoritative")
    func writtenDuringTenure() {
        let written = tenureStart.addingTimeInterval(90)
        #expect(SlotRestoreDecision.decide(localModified: written, primaryTenureStart: tenureStart)
                == .localIsAuthoritative(localModified: written, tenureStart: tenureStart))
    }

    @Test("A database last written before this tenure is frozen and goes to the date rule")
    func writtenBeforeTenure() {
        let written = tenureStart.addingTimeInterval(-86_400)
        #expect(SlotRestoreDecision.decide(localModified: written, primaryTenureStart: tenureStart)
                == .localPredatesTenure(localModified: written, tenureStart: tenureStart))
    }

    @Test("A database written at the very instant of the tenure start is not authoritative")
    func writtenAtTenureStart() {
        #expect(SlotRestoreDecision.decide(localModified: tenureStart, primaryTenureStart: tenureStart)
                == .localPredatesTenure(localModified: tenureStart, tenureStart: tenureStart))
    }

    @Test("A missing date on either side is undetermined, never decided")
    func missingDates() {
        guard case .undetermined = SlotRestoreDecision.decide(localModified: nil, primaryTenureStart: tenureStart) else {
            Issue.record("missing local date must be undetermined"); return
        }
        guard case .undetermined = SlotRestoreDecision.decide(localModified: tenureStart, primaryTenureStart: nil) else {
            Issue.record("missing tenure start must be undetermined"); return
        }
    }
}
