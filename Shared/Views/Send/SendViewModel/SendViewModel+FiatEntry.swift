//
//  SendViewModel+FiatEntry.swift
//  Arké
//
//  Entering the send amount in the user's bitcoin unit format or in the
//  display currency (Docs/Features/Fiat_Rates.md §7, Phase 4). `amount` —
//  whole sats as a string — stays the source of truth that fees,
//  validation and execution already read. Both fields are typed-text
//  buffers: a keystroke parses the text and writes `amount` once (fiat at
//  that moment's rate); a rates refresh never touches it; swapping units
//  carries the exact sats over. The rules live in AmountEntryState
//  (tested); this file wires them to the view model's fields.
//

import Foundation
import ArkeUI

extension SendViewModel {

    /// Whether the fiat field is the one being typed into
    var isFiatEntry: Bool {
        amountEntry.mode == .fiat
    }

    /// The sats-string parser/formatter pair: the send amount is always whole sats
    private static let parseSats: (String) -> Int? = { Int($0) }
    private static let formatSats: (Int) -> String = { String($0) }

    /// Writes a keystroke's sats into `amount`. A zero or empty entry leaves
    /// the amount empty, as the fiat field already did, so a typed "0" never
    /// becomes a stored "0" (DECIDED 2026-12-21). Max survives every write
    /// that lands on nothing or on the max itself (a leading zero, a clear,
    /// re-typing the number); it clears only when a non-zero amount
    /// different from the offered max is written (`Self.maxSurvives`).
    private func writeAmount(_ sats: Int?) {
        let positive = Self.positive(sats)
        let newAmount = positive.map(Self.formatSats) ?? ""
        guard newAmount != amount else { return }
        amount = newAmount
        if isSendingMax, !Self.maxSurvives(writing: positive, offeredMax: sendMaxAmount) {
            isSendingMax = false
            sendMaxAmount = nil
        }
    }

    /// nil for nothing entered or a zero
    nonisolated static func positive(_ sats: Int?) -> Int? {
        sats.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The Max rule (DECIDED 2026-12-21): a write keeps the Max flag unless
    /// it lands on a non-zero amount that differs from the offered max. An
    /// unknown max (the form applied its own fallback) survives only an
    /// empty write.
    nonisolated static func maxSurvives(writing sats: Int?, offeredMax: Int?) -> Bool {
        guard let sats = positive(sats) else { return true }
        return sats == offeredMax
    }

    // MARK: - Bitcoin field

    /// A bitcoin keystroke: keep the typed text, parse it in the unit
    /// format ("0.5" is half a bitcoin under a decimal format, 50000 sats
    /// under sats), and write the sats into `amount`
    func setBitcoinText(_ text: String, locale: Locale = .autoupdatingCurrent) {
        bitcoinAmountText = text
        let machine = FiatConversion.machineForm(fromTyped: text, locale: locale)
        let sats = machine.isEmpty ? nil : BitcoinFormatter.shared.parseUserInput(machine)
        writeAmount(sats)
    }

    /// `amount` changed from outside the bitcoin field — Max, a request's
    /// fixed amount, a clear, or the unit format itself changed — so the
    /// typed text no longer matches. Re-fill it in the current format.
    func syncBitcoinTextIfNeeded(locale: Locale = .autoupdatingCurrent) {
        guard !isFiatEntry else { return }
        let typedSats = bitcoinAmountText.isEmpty
            ? nil
            : BitcoinFormatter.shared.parseUserInput(FiatConversion.machineForm(fromTyped: bitcoinAmountText, locale: locale))
        let sats = Self.parseSats(amount)
        // A typed zero ("0", "0.") is stored as an empty amount, so compare
        // positives or the back-fill would wipe the text mid-entry
        guard Self.positive(typedSats) != Self.positive(sats) else { return }
        bitcoinAmountText = sats.map {
            FiatConversion.typedForm(fromMachine: BitcoinFormatter.shared.inputString(forSatoshis: $0), locale: locale)
        } ?? ""
    }

    // MARK: - Fiat field

    /// A fiat keystroke: keep the typed text, recompute sats once at `rate`,
    /// and write them into `amount` so everything downstream updates
    func setFiatText(_ text: String, rate: Decimal, locale: Locale = .autoupdatingCurrent) {
        fiatAmountText = text
        amountEntry.setFiatInput(FiatConversion.machineForm(fromTyped: text, locale: locale), rate: rate)
        writeAmount(amountEntry.amountSats(parseBitcoin: Self.parseSats))
    }

    /// `amount` changed from outside the fiat field while in fiat mode.
    /// Adopt the new sats and back-fill the fiat text from them. A no-op
    /// when the change came from `setFiatText` itself, so there is no
    /// feedback loop.
    func syncFiatEntryIfNeeded(rate: Decimal, currency: String, locale: Locale = .autoupdatingCurrent) {
        guard isFiatEntry else { return }
        let sats = Self.parseSats(amount).flatMap { $0 > 0 ? $0 : nil }
        guard sats != amountEntry.amountSats(parseBitcoin: Self.parseSats) else { return }
        amountEntry.adoptSatsIntoFiat(sats, rate: rate, currency: currency)
        fiatAmountText = FiatConversion.typedForm(fromMachine: amountEntry.fiatInput, locale: locale)
    }

    // MARK: - Swapping

    /// Make fiat the field. The current sats carry over unchanged; the fiat
    /// text is back-filled from them in the locale's typed form.
    func switchToFiatEntry(rate: Decimal, currency: String, locale: Locale = .autoupdatingCurrent) {
        amountEntry.bitcoinInput = amount
        amountEntry.switchToFiat(rate: rate, currency: currency, parseBitcoin: Self.parseSats)
        fiatAmountText = FiatConversion.typedForm(fromMachine: amountEntry.fiatInput, locale: locale)
    }

    /// Make bitcoin the field again, carrying the current sats over and
    /// back-filling the typed text in the unit format
    func switchToBitcoinEntry(locale: Locale = .autoupdatingCurrent) {
        amountEntry.switchToBitcoin(formatBitcoinInput: Self.formatSats, parseBitcoin: Self.parseSats)
        writeAmount(Self.parseSats(amountEntry.bitcoinInput))
        fiatAmountText = ""
        bitcoinAmountText = Self.parseSats(amount).map {
            FiatConversion.typedForm(fromMachine: BitcoinFormatter.shared.inputString(forSatoshis: $0), locale: locale)
        } ?? ""
    }
}
