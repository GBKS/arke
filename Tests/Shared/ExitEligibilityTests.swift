//
//  ExitEligibilityTests.swift
//  ArkéTests
//
//  Pins the forced-move eligibility rules (Features/Exit_Cost_Estimate.md
//  §8): the dust partition, the id bark names in an eligibility error, and
//  the exclude-and-retry loop's stopping rules (used by the estimate and
//  by the start).
//

import Testing
import Foundation
import ArkeUI

#if os(iOS)
@testable import ArkeMobile
#else
@testable import ArkeDesktop
#endif

@Suite("Exit Eligibility")
struct ExitEligibilityTests {

    private static let idA = "0bea8c05b7c0677f5f51b9eb50e2d42d5bd22caffba7a6b47b31524764be0766:0"
    private static let idB = "7c617bdaf390db9146e74996041ebb95863e7b1cbd94a8ac8128e386142af6da:0"
    private static let idC = "e6cca45f18b27f20ea524b82aa377115b405c38517f09c94e228cf22172b2d58:0"

    /// The text bark produced on the signet wallet on 2026-11-23 (estimate).
    private static let nonStandardMessage = "Inner(message: \"Failed to estimate emergency exit fee: Non-Standard VTXO \(idA): exit chain is not relayable: the VTXO's own output is below the dust limit for its script type\")"

    /// bark's `DustLimit` text (`exit/models/error.rs` at bark-0.9.0), the
    /// explicit-ids start's refusal.
    private static let dustLimitMessage = "Inner(message: \"Dust Limit Error: The dust limit for a VTXO is 330 sats but vtxo \(idB) is only 2 sats\")"

    private func vtxo(_ id: String, sats: Int) -> VTXOModel {
        VTXOModel(id: id, amountSat: sats, expiryHeight: 0, kind: .pubkey, state: .spendable, exitDepth: 1, exitTxWeightWu: 0)
    }

    private struct TextError: Swift.Error, CustomStringConvertible {
        let description: String
    }

    // MARK: - Partition

    @Test("The dust limit is 330 sats and the boundary is exclusive")
    func partitionBoundary() {
        let partition = ExitEligibility.partition([
            vtxo("a", sats: 329), vtxo("b", sats: 330), vtxo("c", sats: 2)
        ])
        #expect(partition.movable.map(\.id) == ["b"])
        #expect(partition.unmovable.map(\.id) == ["a", "c"])
    }

    // MARK: - Error parsing

    @Test("The offending id is read out of bark's non-standard error text")
    func parsesNonStandardMessage() {
        #expect(ExitEligibility.ineligibleVtxoId(in: Self.nonStandardMessage) == Self.idA)
    }

    @Test("The offending id is read out of bark's dust-limit error text")
    func parsesDustLimitMessage() {
        #expect(ExitEligibility.ineligibleVtxoId(in: Self.dustLimitMessage) == Self.idB)
    }

    @Test("Errors that name a VTXO for another reason are not eligibility errors")
    func otherErrorsAreNil() {
        #expect(ExitEligibility.ineligibleVtxoId(in: "Inner(message: \"Unknown VTXO: \(Self.idA) is not known to this wallet\")") == nil)
        #expect(ExitEligibility.ineligibleVtxoId(in: "Inner(message: \"VTXO Already Spent: \(Self.idA) has already been spent\")") == nil)
        #expect(ExitEligibility.ineligibleVtxoId(in: "Non-Standard VTXO nope") == nil)
    }

    // MARK: - Exclude-and-retry loop

    @Test("A named VTXO is excluded and the rest run")
    func excludesAndRetries() async throws {
        var calls: [[String]] = []
        let result = try await ExitEligibility.performExcludingIneligible(ids: [Self.idA, Self.idB, Self.idC]) { ids in
            calls.append(ids)
            if ids.contains(Self.idA) { throw TextError(description: Self.nonStandardMessage) }
            return ids.count * 1_000
        }
        #expect(result.value == 2_000)
        #expect(result.acceptedIds == [Self.idB, Self.idC])
        #expect(result.excludedIds == [Self.idA])
        #expect(calls.count == 2)
    }

    @Test("Several ineligible VTXOs are excluded one per attempt, in bark's order")
    func excludesSeveral() async throws {
        let result = try await ExitEligibility.performExcludingIneligible(ids: [Self.idA, Self.idB, Self.idC]) { ids in
            if ids.contains(Self.idA) { throw TextError(description: Self.nonStandardMessage) }
            if ids.contains(Self.idB) { throw TextError(description: Self.dustLimitMessage) }
            return ids
        }
        #expect(result.value == [Self.idC])
        #expect(result.excludedIds == [Self.idA, Self.idB])
    }

    @Test("When every candidate is excluded there is nothing to run, not an error")
    func allExcludedIsNil() async throws {
        let result = try await ExitEligibility.performExcludingIneligible(ids: [Self.idA]) { _ in
            throw TextError(description: Self.nonStandardMessage)
        }
        #expect(result.value == nil)
        #expect(result.acceptedIds.isEmpty)
        #expect(result.excludedIds == [Self.idA])
    }

    @Test("An error that names no VTXO is rethrown")
    func otherErrorsRethrow() async {
        await #expect(throws: TextError.self) {
            try await ExitEligibility.performExcludingIneligible(ids: [Self.idB]) { _ in
                throw TextError(description: "Inner(message: \"chain source down\")")
            }
        }
    }

    @Test("An id that is not a candidate cannot loop forever")
    func unknownIdRethrows() async {
        var calls = 0
        await #expect(throws: TextError.self) {
            try await ExitEligibility.performExcludingIneligible(ids: [Self.idB]) { _ in
                calls += 1
                throw TextError(description: Self.nonStandardMessage)
            }
        }
        #expect(calls == 1)
    }

    @Test("The exclusion cap bounds the number of attempts")
    func capBoundsAttempts() async {
        let ids = (0..<5).map { String(repeating: "\($0)", count: 64) + ":0" }
        var calls = 0
        await #expect(throws: TextError.self) {
            try await ExitEligibility.performExcludingIneligible(ids: ids, maxExclusions: 2) { remaining in
                calls += 1
                throw TextError(description: "Non-Standard VTXO \(remaining[0]): exit chain is not relayable")
            }
        }
        #expect(calls == 3)
    }
}
