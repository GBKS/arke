//
//  SignetFaucetService.swift
//  Arké
//
//  Created by Assistant on 1/23/26.
//

import Foundation

// MARK: - Faucet Response Models

enum FaucetStatus: String, Codable {
    case success
    case failed
    case rateLimited = "rate_limited"
    case insufficientFunds = "insufficient_funds"
    case invalidAddress = "invalid_address"
    case error
}

nonisolated struct SignetFaucetResponse: Codable {
    let success: Bool
    let amount: Int?
    let data: FaucetData?
    let message: String?

    struct FaucetData: Codable {
        // The actual response from the Ark wallet API
        // Add fields as needed based on what the faucet returns
    }

    var isSuccess: Bool {
        success
    }

    var txid: String? {
        // Extract transaction ID from data if available
        nil
    }
}

/// Body of every non-2xx answer from `arke.cash/api/faucet` (Nitro's `createError`
/// shape). `data.retry_after` is only present on 429.
nonisolated struct SignetFaucetErrorBody: Decodable {
    let message: String?
    let data: RetryData?

    struct RetryData: Decodable {
        let retry_after: Int?
    }

    private enum CodingKeys: String, CodingKey {
        case message, data
    }

    /// `data` is whatever the route attached to the error. When it is not the
    /// retry object (a string, an array), the message must still come through
    /// rather than the whole body failing to decode.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        data = try? container.decodeIfPresent(RetryData.self, forKey: .data)
    }
}

// MARK: - Faucet Service

@Observable
@MainActor
class SignetFaucetService {

    // MARK: - Configuration

    /// Ark faucet endpoint
    private let faucetURL = "https://arke.cash/api/faucet"

    /// Wait applied to a 429 that carries neither `data.retry_after` nor a
    /// `Retry-After` header. The route always sends both; this only guards
    /// against a proxy stripping them.
    nonisolated static let defaultRetryAfterSeconds = 60

    // MARK: - Dependencies

    private let urlSession: URLSession
    private let taskManager: TaskDeduplicationManager
    private let now: @Sendable () -> Date

    // MARK: - State

    var isRequesting = false
    var lastResponse: SignetFaucetResponse?
    var lastRequestDate: Date?
    /// Set from the server's 429 wait; requests are refused locally until it passes.
    private(set) var rateLimitedUntil: Date?

    // MARK: - Initialization

    init(
        taskManager: TaskDeduplicationManager,
        urlSession: URLSession = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.taskManager = taskManager
        self.urlSession = urlSession
        self.now = now
    }

    // MARK: - Public API

    /// Request faucet funds from the Ark faucet
    /// - Parameter address: Ark address to receive the testnet coins (should start with 'ark1' or 'tark1')
    /// - Returns: Faucet response with status and details
    func requestFaucet(toAddress address: String) async throws -> SignetFaucetResponse {
        // Validate address format (basic check for Ark addresses)
        guard !address.isEmpty else {
            throw FaucetError.invalidAddress("Address cannot be empty")
        }

        guard address.hasPrefix("ark1") || address.hasPrefix("tark1") else {
            throw FaucetError.invalidAddress("Address must be a valid Ark address (starting with 'ark1' or 'tark1')")
        }

        // Refuse locally while the server's last 429 wait is still running
        if let remaining = remainingCooldownTime {
            throw FaucetError.rateLimited(message: nil, retryAfterSeconds: Int(remaining.rounded(.up)))
        }

        isRequesting = true
        defer { isRequesting = false }

        print("🚰 [SignetFaucetService] Requesting faucet for Ark address: \(address)")

        do {
            let response = try await performFaucetRequest(address: address)
            lastResponse = response
            lastRequestDate = now()
            rateLimitedUntil = nil

            print("   ✅ Faucet response: success=\(response.success)")
            if let amount = response.amount {
                print("   💰 Amount: \(amount) sats")
            }
            if let txid = response.txid {
                print("   📝 Transaction ID: \(txid)")
            }

            return response
        } catch FaucetError.rateLimited(let message, let retryAfterSeconds) {
            rateLimitedUntil = now().addingTimeInterval(TimeInterval(retryAfterSeconds))
            print("   ⏱️ Faucet rate limited for \(retryAfterSeconds)s: \(message ?? "no message")")
            throw FaucetError.rateLimited(message: message, retryAfterSeconds: retryAfterSeconds)
        } catch let error as FaucetError {
            print("   ❌ Faucet error: \(error.localizedDescription)")
            throw error
        } catch {
            print("   ❌ Unexpected error: \(error.localizedDescription)")
            throw FaucetError.networkError(error)
        }
    }

    // MARK: - Private Methods

    private func performFaucetRequest(address: String) async throws -> SignetFaucetResponse {
        // Construct request
        guard let url = URL(string: faucetURL) else {
            throw FaucetError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30

        // Request body
        let requestBody: [String: Any] = [
            "address": address
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        // Perform request
        let (data, response) = try await urlSession.data(for: request)

        // Check HTTP response
        guard let httpResponse = response as? HTTPURLResponse else {
            throw FaucetError.invalidResponse
        }

        return try Self.decodeResponse(
            statusCode: httpResponse.statusCode,
            retryAfterHeader: httpResponse.value(forHTTPHeaderField: "Retry-After"),
            data: data
        )
    }

    // MARK: - Response Decision

    /// Maps one HTTP answer from the faucet route to a response or a typed error.
    /// Pure, so the mapping is unit-tested without a network.
    ///
    /// - 2xx: `{ success, amount, data }`; `success: false` is a server error,
    ///   an unreadable body an invalid response (the sats may still arrive;
    ///   it must not read as a network failure).
    /// - 400: invalid address.
    /// - 429: rate limited; the wait is `data.retry_after`, else the `Retry-After`
    ///   header in seconds, else `defaultRetryAfterSeconds`. The message is shown as-is.
    /// - 503: the route could not read its limit store; temporary, message as-is.
    /// - anything else: server error with the message, or a bare HTTP error.
    nonisolated static func decodeResponse(
        statusCode: Int,
        retryAfterHeader: String?,
        data: Data
    ) throws -> SignetFaucetResponse {
        let decoder = JSONDecoder()

        if (200...299).contains(statusCode) {
            guard let faucetResponse = try? decoder.decode(SignetFaucetResponse.self, from: data) else {
                throw FaucetError.invalidResponse
            }
            guard faucetResponse.isSuccess else {
                throw FaucetError.serverError(faucetResponse.message ?? "Request failed")
            }
            return faucetResponse
        }

        let body = try? decoder.decode(SignetFaucetErrorBody.self, from: data)
        let message = body?.message.flatMap { $0.isEmpty ? nil : $0 }

        switch statusCode {
        case 429:
            throw FaucetError.rateLimited(
                message: message,
                retryAfterSeconds: retryAfterSeconds(body: body, header: retryAfterHeader)
            )
        case 503:
            throw FaucetError.unavailable(
                message ?? String(
                    localized: "error_faucet_unavailable",
                    defaultValue: "The faucet is unavailable right now. Try again later."
                )
            )
        default:
            if let message {
                if message.contains("Invalid Ark address") {
                    throw FaucetError.invalidAddress(message)
                }
                throw FaucetError.serverError(message)
            }
            throw FaucetError.httpError(statusCode: statusCode)
        }
    }

    /// `data.retry_after` wins over the `Retry-After` header; only positive
    /// integer seconds count (the route never sends an HTTP-date).
    nonisolated static func retryAfterSeconds(body: SignetFaucetErrorBody?, header: String?) -> Int {
        if let seconds = body?.data?.retry_after, seconds > 0 {
            return seconds
        }
        if let header, let seconds = Int(header.trimmingCharacters(in: .whitespaces)), seconds > 0 {
            return seconds
        }
        return defaultRetryAfterSeconds
    }

    // MARK: - Utility Methods

    /// Get remaining time before next request is allowed
    var remainingCooldownTime: TimeInterval? {
        guard let rateLimitedUntil else { return nil }
        let remaining = rateLimitedUntil.timeIntervalSince(now())
        return remaining > 0 ? remaining : nil
    }

    /// Check if we can make a request right now
    var canMakeRequest: Bool {
        remainingCooldownTime == nil
    }
}

// MARK: - Faucet Errors

nonisolated enum FaucetError: LocalizedError {
    case invalidAddress(String)
    /// `message` is the server's own text, shown as-is when present; a local
    /// cooldown refusal has no message and shows the countdown instead.
    case rateLimited(message: String?, retryAfterSeconds: Int)
    case insufficientFunds(String)
    case serverError(String)
    /// HTTP 503: the faucet route could not check its limits and sent nothing.
    case unavailable(String)
    case networkError(Error)
    case invalidResponse
    case invalidURL
    case httpError(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .invalidAddress(let message):
            return String(localized: "error_faucet_invalid_address %@", defaultValue: "Invalid Address: \(message)")
        case .rateLimited(let message, let seconds):
            return message ?? Self.cooldownDescription(seconds: seconds)
        case .insufficientFunds(let message):
            return String(localized: "error_faucet_empty %@", defaultValue: "Faucet Empty: \(message)")
        case .serverError(let message):
            return String(localized: "error_faucet_server_error %@", defaultValue: "Server Error: \(message)")
        case .unavailable(let message):
            return message
        case .networkError(let error):
            return String(localized: "error_faucet_network_error %@", defaultValue: "Network Error: \(error.localizedDescription)")
        case .invalidResponse:
            return String(localized: "error_faucet_invalid_response",
                          defaultValue: "The faucet answered, but its reply could not be read. The coins may still arrive; check Activity in a moment.")
        case .invalidURL:
            return String(localized: "error_faucet_invalid_url", defaultValue: "Invalid faucet URL configuration")
        case .httpError(let statusCode):
            return String(localized: "error_faucet_http_error %lld", defaultValue: "HTTP Error: \(statusCode)")
        }
    }

    /// Localized "wait N minutes/seconds" line for a running cooldown. Under
    /// a minute it counts seconds; from a minute up it rounds up to whole
    /// minutes like the route's own "Try again in N minutes", so the two
    /// lines agree when shown moments apart. Never "0 seconds".
    static func cooldownDescription(seconds: Int) -> String {
        let seconds = max(seconds, 1)
        if seconds < 60 {
            return String(localized: "error_faucet_rate_limited_seconds \(seconds)")
        }
        return String(localized: "error_faucet_rate_limited_minutes \((seconds + 59) / 60)")
    }
}
