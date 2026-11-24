//
//  ExitEligibility.swift
//  Arké
//
//  Which spendable VTXOs a forced move can actually take, and how the cost
//  estimate and the start cope with the ones bark refuses. Pure logic,
//  unit-tested; ExitView_iOS drives it. Background: Features/Exit_Cost_Estimate.md §8.
//

import Foundation
import ArkeUI

enum ExitEligibility {

    /// bark refuses to exit a VTXO whose own output is below the taproot
    /// dust limit (bitcoin-ext `P2TR_DUST_SAT` = 110 vB × 3 = 330, read at
    /// `bark-0.9.0`): its exit chain is not relayable on the public network,
    /// so the estimate throws `NonStandardVtxo`, the explicit-ids start
    /// throws `DustLimit`, and the entire-wallet start skips it silently.
    /// Such a VTXO can only leave cooperatively, through a refresh.
    static let dustLimitSats = 330

    struct Partition: Equatable {
        /// VTXOs a forced move can take, as far as the amount can tell.
        var movable: [VTXOModel] = []
        /// VTXOs below the dust limit; a forced move leaves them behind.
        var unmovable: [VTXOModel] = []
    }

    /// Splits by the VTXO's own amount. bark also rejects a VTXO whose
    /// intermediate tree outputs are sub-dust; the amount cannot see that,
    /// so `performExcludingIneligible` catches those at estimate and start.
    static func partition(_ vtxos: [VTXOModel]) -> Partition {
        var result = Partition()
        for vtxo in vtxos {
            if vtxo.amountSat < dustLimitSats {
                result.unmovable.append(vtxo)
            } else {
                result.movable.append(vtxo)
            }
        }
        return result
    }

    /// The VTXO id bark names in an eligibility error, which crosses the FFI
    /// as text (`bark/src/exit/models/error.rs` at `bark-0.9.0`):
    /// `Non-Standard VTXO <id>: exit chain is not relayable: …` (estimate and
    /// start) or `Dust Limit Error: The dust limit for a VTXO is … but vtxo
    /// <id> is only …` (start). nil for any other error text, including the
    /// unknown / already-exited / already-spent / swept ones, which name a
    /// VTXO too but are not about eligibility.
    static func ineligibleVtxoId(in errorText: String) -> String? {
        let idPattern = #"[0-9a-fA-F]{64}:[0-9]+"#
        for marker in ["Non-Standard VTXO ", "but vtxo "] {
            if let range = errorText.range(of: marker + idPattern, options: .regularExpression) {
                return String(errorText[range].dropFirst(marker.count))
            }
        }
        return nil
    }

    struct ExclusionResult<Value> {
        /// nil when every candidate was excluded, so there was nothing to do.
        let value: Value?
        /// The ids the operation finally ran with.
        let acceptedIds: [String]
        /// The ids bark reported as ineligible, in the order they were found.
        let excludedIds: [String]
    }

    /// Runs `operation` on `ids`, dropping and retrying each VTXO bark
    /// reports as non-standard or sub-dust, at most `maxExclusions` times.
    /// Used for the estimate (each attempt signs a claim draft) and for the
    /// start: bark's explicit-ids start persists each exit before checking
    /// the next id, so a failure at id k leaves exits 1..k-1 started; the
    /// retry without k completes the set because bark skips ids already in
    /// the exit process. Any other error, an id bark names that is not among
    /// the candidates, or hitting the cap rethrows the last error.
    static func performExcludingIneligible<Value>(
        ids: [String],
        maxExclusions: Int = 10,
        operation: ([String]) async throws -> Value
    ) async throws -> ExclusionResult<Value> {
        var candidates = ids
        var excluded: [String] = []
        while true {
            if candidates.isEmpty {
                return ExclusionResult(value: nil, acceptedIds: [], excludedIds: excluded)
            }
            do {
                let value = try await operation(candidates)
                return ExclusionResult(value: value, acceptedIds: candidates, excludedIds: excluded)
            } catch {
                guard excluded.count < maxExclusions,
                      let offender = ineligibleVtxoId(in: String(describing: error)),
                      let index = candidates.firstIndex(of: offender) else {
                    throw error
                }
                candidates.remove(at: index)
                excluded.append(offender)
            }
        }
    }
}
