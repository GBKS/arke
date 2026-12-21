//
//  SendViewModel+Clipboard.swift
//  Ark wallet prototype
//
//  Created by Assistant on 12/8/25.
//
//  Automatic payment input: detection, parsing and resolution of payment
//  requests (BIP-353, Lightning Address, LNURL, BIP-21, invoices) for
//  everything that arrives as a string the user did not type — the paste
//  button, a scanned QR code, an NFC tag. One entry point,
//  `processPaymentInput(_:source:)`, so every source resolves a
//  human-readable name the same way the typed path does
//  (Docs/Features/Send_Input_Resolution.md).
//

import SwiftUI
import ArkeUI
import Bark
import OSLog

/// What became of a string handed to `SendViewModel.processPaymentInput`.
/// The view model never writes `error` or the form for a rejection; the
/// caller decides what to show, so a trigger without a user action (the
/// Mac's paste on window activation) can stay silent (review 2026-12-02, F1).
/// iOS callers hand a rejection to `rejectPaymentInput(_:reason:)`.
enum PaymentInputOutcome: Equatable {
    /// A payment request was applied and the quick flow entered
    case applied
    /// The input was recognised as a name, LNURL or resolved record but
    /// could not be resolved or parsed; the message names the reason
    case unresolved(input: String, message: String)
    /// The input is not a payment request of any known form
    case unrecognized(input: String)
    /// Another input is still being resolved; this one was dropped
    case busy
}

/// An automatic input the view model rejected, kept so the address field
/// can show it with its reason and skip validating it again
struct RejectedPaymentInput: Equatable {
    let input: String
    let reason: String
}

extension SendViewModel {

    // MARK: - Clipboard Availability

    /// Checks if clipboard has string content without reading it
    /// On iOS, this is less intrusive and doesn't trigger permission dialogs
    /// On macOS, this freely checks the clipboard
    func checkClipboardAvailability() {
        hasClipboardContent = clipboardService.hasStrings()
        logger.debug("Clipboard availability check: \(self.hasClipboardContent)")
    }

    // MARK: - Clipboard Payment Detection

    /// Checks clipboard for valid payment requests
    /// This is called when the user explicitly taps the paste button
    @discardableResult
    func checkClipboardForAddress() async -> PaymentInputOutcome {
        guard let clipboardString = clipboardService.getCurrentString() else {
            logger.debug("No clipboard content found")
            return .unrecognized(input: "")
        }

        return await processPaymentInput(clipboardString, source: .clipboard)
    }

    // MARK: - Automatic Input

    /// Resolves and applies a payment string that arrived automatically
    /// (paste, QR scan, NFC tag). A human-readable name (`user@domain`,
    /// `₿user@domain`) is accepted only once BIP-353 or Lightning Address
    /// resolution has succeeded; when both fail the outcome carries the same
    /// message the typed path shows and nothing is applied. One input at a
    /// time: a second call while a lookup is in flight returns `.busy`, so a
    /// late failure cannot paint over an earlier success (review F3).
    func processPaymentInput(_ input: String, source: PaymentRequestSource) async -> PaymentInputOutcome {
        guard !isResolvingPaymentInput else {
            logger.debug("Payment input from \(source.displayName) dropped: another input is still resolving")
            return .busy
        }
        isResolvingPaymentInput = true
        defer { isResolvingPaymentInput = false }

        let trimmedString = input.trimmingCharacters(in: .whitespacesAndNewlines)
        logger.debug("Processing payment input from \(source.displayName): \(trimmedString)")

        // The form changes only once the outcome is known: an applied
        // request replaces it (`applyPaymentRequest`), a rejection replaces
        // it through the caller (`rejectPaymentInput`), a dropped input
        // leaves it alone

        // Check if this looks like a user@domain format (ambiguous between BIP-353 and Lightning Address)
        let isUserAtDomainFormat = BIP353Resolver.isBIP353Format(trimmedString) ||
                                   LightningAddressResolver.isLightningAddressFormat(trimmedString)

        if isUserAtDomainFormat && !trimmedString.hasPrefix("₿") {
            // Ambiguous format - try both BIP-353 and Lightning Address in parallel
            logger.debug("Detected ambiguous user@domain format: \(trimmedString)")
            logger.debug("   → Trying BIP-353 and Lightning Address in parallel...")

            return await tryParallelResolution(trimmedString, source: source)
        }

        // Extract the actual LNURL if it has a lightning: prefix
        let actualLNURL: String
        if trimmedString.lowercased().hasPrefix("lightning:") {
            actualLNURL = String(trimmedString.dropFirst(10))
        } else {
            actualLNURL = trimmedString
        }

        // Check for LNURL format
        if LNURLResolver.isLNURL(actualLNURL) {
            logger.debug("Detected LNURL: \(actualLNURL)")
            if actualLNURL != trimmedString {
                logger.debug("   → Original had lightning: prefix")
            }

            do {
                let resolved = try await LNURLResolver.resolve(actualLNURL)
                logger.info("LNURL resolved successfully!")
                logger.debug("   → Min: \(resolved.minSendableSats) sats, Max: \(resolved.maxSendableSats) sats")
                logger.debug("   → Callback: \(resolved.callback)")

                // Check if this is a fixed-amount request (point-of-sale scenario)
                if let fixedAmount = resolved.fixedAmountSats {
                    logger.debug("   Fixed amount detected: \(fixedAmount) sats (POS mode)")
                }

                // Parse the LNURL as a payment request (use original trimmedString to preserve lightning: prefix if present)
                guard var paymentRequest = AddressValidator.parsePaymentRequest(trimmedString) else {
                    return .unresolved(
                        input: trimmedString,
                        message: String(localized: "send_lnurl_parse_failed", defaultValue: "Failed to parse LNURL payment request")
                    )
                }

                // Store resolved LNURL for later use during payment
                resolvedLNURL = resolved

                // If this is a fixed-amount LNURL, pre-fill the amount
                if let fixedAmount = resolved.fixedAmountSats {
                    logger.debug("   → Pre-filling fixed amount into payment request")
                    paymentRequest = PaymentRequest(
                        destinations: paymentRequest.destinations,
                        amount: fixedAmount,
                        label: paymentRequest.label,
                        message: paymentRequest.message,
                        originalString: paymentRequest.originalString
                    )
                }

                // Process the payment request with the amount pre-filled
                return await applyPaymentRequest(paymentRequest, source: source)
            } catch {
                logger.error("LNURL resolution failed: \(error.localizedDescription)")
                return .unresolved(
                    input: trimmedString,
                    message: String(localized: "send_lnurl_resolution_failed", defaultValue: "Failed to resolve LNURL: \(error.localizedDescription)")
                )
            }
        }

        // Unambiguous BIP-353 (has ₿ prefix)
        if trimmedString.hasPrefix("₿") && BIP353Resolver.isBIP353Format(trimmedString) {
            logger.debug("Detected unambiguous BIP-353 address: \(trimmedString)")

            do {
                let resolved = try await BIP353Resolver.resolve(trimmedString)
                logger.info("BIP-353 resolved successfully!")
                logger.debug("   → Original BIP-353: \(resolved.originalAddress)")
                logger.debug("   → Resolved BIP-21 URI: \(resolved.bip21URI)")

                return await applyResolvedName(resolved, input: trimmedString, source: source)
            } catch {
                logger.error("BIP-353 resolution failed: \(error.localizedDescription)")
                return .unresolved(
                    input: trimmedString,
                    message: String(localized: "send_bip353_resolution_failed", defaultValue: "Couldn't resolve this address. \(error.localizedDescription)")
                )
            }
        }

        // Not a human-readable name or LNURL: parse as a regular payment request
        guard let paymentRequest = AddressValidator.parsePaymentRequest(trimmedString) else {
            logger.debug("   Input is not a valid payment request")
            return .unrecognized(input: trimmedString)
        }
        return await applyPaymentRequest(paymentRequest, source: source)
    }

    /// Puts a rejected automatic input into the address field, marked
    /// invalid with its reason, and drops whatever form or quick flow was
    /// open: the user pasted or scanned, so the new input is the intent, and
    /// the text stays editable for the usual typo (DECIDED 2026-12-03, plan
    /// §8). The field skips validating this exact text again.
    func rejectPaymentInput(_ input: String, reason: String) {
        logger.debug("Rejecting payment input: \(input) — \(reason)")
        // Nothing was read (a denied paste prompt): there is no new input
        // to replace the form with, so the form stays and the reason goes
        // to the error box (review 2026-12-03, F3)
        guard !input.isEmpty else {
            error = reason
            return
        }
        clearAll()
        rejectedInput = RejectedPaymentInput(input: input, reason: reason)
        manualInput = input
        recipientState = .invalid(reason)
    }

    // MARK: - Resolution Helpers

    /// Tries both BIP-353 and Lightning Address resolution in parallel for ambiguous user@domain formats.
    /// Whichever succeeds first is applied. Both failing rejects the input:
    /// a name nothing could resolve is not a destination, however
    /// address-shaped it looks (plan §2.3). A Lightning win over a BIP-353
    /// record that exists but cannot be trusted warns and does not block
    /// (DECIDED 2026-12-21): `resolutionWarning` names the failed check.
    /// When Lightning wins before the BIP-353 lookup has reported, the
    /// lookup finishes on its own and posts the warning late, if the input
    /// is still the one on screen.
    private func tryParallelResolution(_ address: String, source: PaymentRequestSource) async -> PaymentInputOutcome {
        resolutionWarning = nil
        // Race both resolution methods - whichever succeeds first wins
        return await withTaskGroup(of: ResolutionResult.self) { group in
            // Launch BIP-353 resolution
            group.addTask { [self] in
                do {
                    let resolved = try await BIP353Resolver.resolve(address)
                    self.logger.info("BIP-353 resolution won the race!")
                    self.logger.debug("   → Resolved BIP-21 URI: \(resolved.bip21URI)")

                    return .bip353Success(resolved)
                } catch {
                    self.logger.error("BIP-353 resolution failed: \(error.localizedDescription)")
                    return .bip353Failure(error)
                }
            }

            // Launch Lightning Address resolution
            group.addTask { [self] in
                do {
                    let resolved = try await LightningAddressResolver.resolve(address)
                    self.logger.info("Lightning Address resolution won the race!")
                    return .lightningSuccess(resolved)
                } catch {
                    self.logger.error("Lightning Address resolution failed: \(error.localizedDescription)")
                    return .lightningFailure(error)
                }
            }

            // Wait for first successful result
            var bip353Error: Swift.Error?
            var lightningError: Swift.Error?

            for await result in group {
                switch result {
                case .bip353Success(let resolved):
                    // BIP-353 succeeded - cancel other task and use this result
                    group.cancelAll()
                    return await applyResolvedName(resolved, input: address, source: source)

                case .lightningSuccess:
                    // Lightning Address succeeded - cancel other task and use this result.
                    // The address is its own destination; the validator classifies it
                    group.cancelAll()
                    guard let paymentRequest = AddressValidator.parsePaymentRequest(address) else {
                        return .unrecognized(input: address)
                    }
                    let outcome = await applyPaymentRequest(paymentRequest, source: source)
                    if let bip353Error {
                        resolutionWarning = Self.lostRaceWarning(for: bip353Error)
                    } else {
                        finishBIP353CheckInBackground(for: address)
                    }
                    return outcome

                case .bip353Failure(let failure):
                    bip353Error = failure

                case .lightningFailure(let failure):
                    lightningError = failure
                }

                // Both have failed: reject, with the same message the typed path shows
                if let bip353Error, let lightningError {
                    logger.error("Both BIP-353 and Lightning Address resolution failed")
                    return .unresolved(
                        input: address,
                        message: String(localized: "send_address_resolution_failed", defaultValue: "Couldn't resolve this address. BIP-353: \(bip353Error.localizedDescription) Lightning: \(lightningError.localizedDescription)")
                    )
                }
            }

            return .unrecognized(input: address)
        }
    }

    /// The warning for a Lightning win over an untrusted BIP-353 record, or
    /// nil when the name simply has no usable BIP-353 record (nothing was
    /// downgraded then). The stronger check is named with its own reason.
    static func lostRaceWarning(for bip353Error: Swift.Error) -> String? {
        guard let error = bip353Error as? BIP353Resolver.BIP353Error else { return nil }
        switch error {
        case .dnssecValidationFailed, .resolversDisagree, .resolverFailure, .multipleBitcoinRecords:
            return String(localized: "send_bip353_check_failed_warning %@", defaultValue: "Paying over this name's Lightning address, which relies on the website's certificate alone. The stronger BIP-353 check failed: \(error.localizedDescription)")
        case .invalidFormat, .noDNSRecord, .noBitcoinRecord, .dnsLookupFailed:
            return nil
        }
    }

    /// Lightning won before BIP-353 reported: let the DNS check finish and
    /// warn late if it finds a record it cannot trust. The warning lands
    /// only while the same name is still the request on screen.
    private func finishBIP353CheckInBackground(for address: String) {
        Task { [weak self] in
            let result: Swift.Error?
            do {
                _ = try await BIP353Resolver.resolve(address)
                result = nil
            } catch {
                result = error
            }
            guard let self, let result,
                  let warning = Self.lostRaceWarning(for: result),
                  self.currentPaymentRequest?.originalString == address else { return }
            self.logger.warning("BIP-353 check finished after the Lightning win and failed: \(result.localizedDescription)")
            self.resolutionWarning = warning
        }
    }

    /// Result type for parallel resolution
    private enum ResolutionResult {
        case bip353Success(BIP353Resolver.ResolvedBIP353)
        case bip353Failure(Swift.Error)
        case lightningSuccess(LightningAddressResolver.ResolvedLightningAddress)
        case lightningFailure(Swift.Error)
    }

    /// Applies a BIP-353 resolution: parses the resolved BIP-21 URI and keeps
    /// the human-readable name as the request's original string so rows can
    /// title themselves with it (`PaymentRequest.resolvedFromName`). A record
    /// whose URI the validator cannot parse is a resolution failure with its
    /// own message, not an unrecognised input (review F2)
    private func applyResolvedName(_ resolved: BIP353Resolver.ResolvedBIP353, input: String, source: PaymentRequestSource) async -> PaymentInputOutcome {
        logger.debug("applyResolvedName()")
        logger.debug("   → bip21URI: \(resolved.bip21URI)")
        logger.debug("   → original name: \(resolved.originalAddress)")

        guard let parsed = AddressValidator.parsePaymentRequest(resolved.bip21URI) else {
            logger.error("   Resolved BIP-21 URI is not a valid payment request")
            return .unresolved(input: input, message: L10n.sendResolvedAddressUnparseable)
        }

        let paymentRequest = PaymentRequest(
            destinations: parsed.destinations,
            amount: parsed.amount,
            label: parsed.label,
            message: parsed.message,
            originalString: resolved.originalAddress  // Store the human-readable BIP-353 address
        )
        return await applyPaymentRequest(paymentRequest, source: source)
    }

    /// Applies a parsed payment request: clears the form and enters quick mode
    /// - Parameters:
    ///   - paymentRequest: The parsed and possibly amended payment request
    ///   - source: Where the request came from, for the quick flow's header
    private func applyPaymentRequest(_ paymentRequest: PaymentRequest, source: PaymentRequestSource) async -> PaymentInputOutcome {
        // Now that we have valid payment data, clear existing state
        logger.debug("Clearing existing state before applying \(source.displayName) data")
        manualInput = ""
        amount = ""
        error = nil
        selectedDestination = nil
        rankedDestinations = []
        currentPaymentRequest = nil
        recipientState = .idle
        rejectedInput = nil

        // Debug log all payment request details
        logger.debug("   Payment request details:")
        logger.debug("      Original string: \(paymentRequest.originalString)")
        logger.debug("      Destinations: \(paymentRequest.destinations.count)")
        if let primary = paymentRequest.primaryDestination {
            logger.debug("      Primary format: \(primary.format.rawValue) (\(primary.format.displayName))")
            logger.debug("      Primary network: \(primary.network?.displayName ?? "N/A")")
            logger.debug("      Primary address: \(primary.address)")
        }
        logger.debug("      Amount: \(paymentRequest.amount?.description ?? "N/A") sats")
        logger.debug("      Label: \(paymentRequest.label ?? "N/A")")
        logger.debug("      Message: \(paymentRequest.message ?? "N/A")")
        logger.debug("      Has alternatives: \(paymentRequest.hasAlternatives)")

        if paymentRequest.hasAlternatives {
            logger.debug("      Alternative destinations:")
            for (index, dest) in paymentRequest.alternativeDestinations.enumerated() {
                logger.debug("         [\(index + 1)] \(dest.format.displayName): \(dest.shortAddress)")
            }
        }

        // Automatic input (paste, scan, tag) always lands in quick mode:
        // the user did not type the address and is unlikely to edit it
        logger.debug("   → Using quick mode (\(source.displayName))")
        await enterQuickMode(paymentRequest: paymentRequest, source: source)

        return .applied
    }
}
