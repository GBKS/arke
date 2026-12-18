//
//  VTXOModel+Bark.swift
//  Ark wallet prototype
//
//  The `VTXOModel` value type lives in the ArkéUI package as a pure, previewable
//  model. This file maps Bark's `Vtxo` into it at the app boundary, keeping the
//  model free of Bark/FFI (which breaks previews).
//

import Foundation
import Bark
import ArkeUI

// Extension for conversion from SDK types
extension VTXOModel {
    /// Initialize from SDK's Vtxo type
    init(from vtxo: Vtxo) {
        // Map bark's VtxoState onto the VTXOState enum. Exhaustive: the old
        // string version defaulted unknowns (including "exited") to .pending,
        // silently mislabeling exited VTXOs.
        let state: VTXOState = {
            switch vtxo.state {
            case .spendable: return .spendable
            case .spent: return .spent
            case .locked: return .locked
            case .exited: return .exited
            }
        }()

        self.init(
            id: vtxo.id,
            amountSat: Int(vtxo.amountSats),
            expiryHeight: Int(vtxo.expiryHeight),
            kind: VTXOKind(barkKind: vtxo.kind) ?? .pubkey,
            state: state,
            exitDepth: vtxo.exitDepth,
            exitTxWeightWu: vtxo.exitTxWeightWu
        )
    }
}

extension VTXOKind {
    /// Maps the kind string bark-ffi puts on `Vtxo.kind` onto the app's enum.
    ///
    /// bark-ffi builds the string with `format!("{:?}", policy_type())`
    /// (`src/types.rs`), so what arrives is `VtxoPolicyKind`'s Debug name —
    /// `Pubkey`, `ServerHtlcSend`, `ServerHtlcRecv_v0`, `HarkLeaf` — not the
    /// kebab-case Display name the two mapping sites used to match, which
    /// is why HTLC coins read as plain coins (device log 2026-11-20). The
    /// match is case-insensitive, ignores hyphens so the app's own raw
    /// values and the kebab-case names still resolve, and folds `_v0`
    /// variants into their current kind. Variant list read at bark-0.9.3;
    /// `VTXOKindBarkMappingTests` pins every name. `nil` for anything else,
    /// so the caller decides what an unknown policy becomes.
    init?(barkKind: String) {
        var normalized = barkKind.lowercased().replacingOccurrences(of: "-", with: "")
        if normalized.hasSuffix("_v0") {
            normalized.removeLast(3)
        }
        switch normalized {
        case "pubkey": self = .pubkey
        case "serverhtlcsend": self = .serverHTLCSend
        case "serverhtlcrecv", "serverhtlcreceive": self = .serverHTLCRecv
        case "htlc": self = .htlc
        case "serverowned": self = .serverOwned
        case "checkpoint": self = .checkpoint
        case "expiry": self = .expiry
        case "harkleaf": self = .harkLeaf
        case "harkforfeit": self = .harkForfeit
        default: return nil
        }
    }
}
