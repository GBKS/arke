//
//  BoardAmountLimits.swift
//  Arké
//
//  The server's board limits as the boarding form checks them, so an
//  oversized or undersized board is refused on the device with the limit
//  shown instead of being left to the server (Tier 3 "Boarding form ignores
//  the server's maxVtxoAmount" and "Board pre-check against the server's
//  board limits", built 2026-12-21). Pure; the form and X-Ray read it.
//

import Foundation
import ArkeUI

nonisolated struct BoardAmountLimits: Equatable, Sendable {
    /// `ArkInfo.minBoardAmountSats`
    let minimumSats: Int
    /// The tighter of `maxBoardAmountSats` and `maxVtxoAmountSats`, when the
    /// server sets either; a board makes one VTXO, so both cap it
    let maximumSats: Int?
    /// `maxBoardAmountSats == 0`: the server is not cosigning boards
    let boardsDisabled: Bool

    enum Verdict: Equatable, Sendable {
        case ok
        case belowMinimum(minimumSats: Int)
        case aboveMaximum(maximumSats: Int)
        case boardsDisabled
    }

    init(minimumSats: Int, maximumSats: Int?, boardsDisabled: Bool) {
        self.minimumSats = minimumSats
        self.maximumSats = maximumSats
        self.boardsDisabled = boardsDisabled
    }

    init(arkInfo: ArkInfoModel) {
        let disabled = arkInfo.maxBoardAmount == 0
        let caps = [arkInfo.maxBoardAmount, arkInfo.maxVtxoAmount].compactMap { $0 }.filter { $0 > 0 }
        self.init(
            minimumSats: arkInfo.minBoardAmount,
            maximumSats: caps.min(),
            boardsDisabled: disabled
        )
    }

    func verdict(for amountSats: Int) -> Verdict {
        if boardsDisabled { return .boardsDisabled }
        if amountSats < minimumSats { return .belowMinimum(minimumSats: minimumSats) }
        if let maximumSats, amountSats > maximumSats { return .aboveMaximum(maximumSats: maximumSats) }
        return .ok
    }
}
