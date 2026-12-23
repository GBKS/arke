//
//  WalletManager+ServerWait.swift
//  Arké
//
//  How long a refresh waits for bark's server calls. bark sets no connect
//  timeout, so a server that accepts the connection and never answers used to
//  hold the refresh, and every refresh that joined it, until a restart.
//  Docs/Features/Offline_Experience.md §2.3.
//

import Foundation
import OSLog

extension WalletManager {
    /// One handshake. Healthy ones take one to two seconds
    static let handshakeWaitLimit: Duration = .seconds(10)

    /// The Ark sync. After a failed handshake it may dial once more and hang
    /// the same way, so it only gets time for its chain and database work.
    /// The first sync of a wallet may resume a recovery from the phrase, and
    /// stopping early would show an imported wallet as empty; bark's own
    /// request timeout (10 minutes) bounds it once connected.
    static func arkSyncWaitLimit(handshakeSucceeded: Bool, hasSyncedBefore: Bool) -> Duration {
        guard handshakeSucceeded else { return hasSyncedBefore ? .seconds(5) : .seconds(30) }
        return hasSyncedBefore ? .seconds(30) : .seconds(600)
    }

    /// Round progress before a pull's refresh. Quick with a healthy server;
    /// the refresh and `RoundProgressionService` pick up what it misses
    static let roundProgressWaitLimit: Duration = .seconds(3)

    /// A refresh or the launch is running, or bark still works on a server
    /// call, also one the app stopped waiting for. Deletion waits on this, not only on
    /// `isLoadingWalletData`: such a call keeps the database open and may
    /// still write to it.
    var isWalletBusy: Bool {
        isLoadingWalletData || runningServerCalls > 0
    }

    /// Runs `operation` but waits no longer than `limit` for it.
    ///
    /// Giving up does not stop the call: bark runs it on its own runtime and
    /// ignores Swift's cancellation (verified at bark-0.9.3). It is counted in
    /// `runningServerCalls` until it ends, and its result goes to `onLate`.
    /// Never use this around a wallet open: an abandoned one would keep the
    /// database locked and refuse the next.
    /// - Returns: the result, or nil when the limit came first
    func waitForServer<T: Sendable>(
        upTo limit: Duration,
        operation: @escaping @MainActor () async -> T,
        onLate: @escaping @MainActor (T) async -> Void
    ) async -> T? {
        runningServerCalls += 1
        // Counted until its result is handled, so a deletion cannot start
        // under what `onLate` writes
        return await waitAtMost(limit, for: operation, onLate: onLate) {
            self.runningServerCalls -= 1
        }
    }

    /// Before a final backup (hand-over, local-only deletion). A refresh, round or exit pass in
    /// flight still writes to the database, and what lands after the copy is
    /// missing on the next primary. Not seen here: what the user started from
    /// a screen a moment ago (`Docs/Features/Wallet_Close_Silent_Server.md` §8).
    static let finalBackupWaitLimit: Duration = .seconds(10)

    func waitBeforeFinalBackup() async {
        if await !waitForDatabaseWriters(upTo: Self.finalBackupWaitLimit) {
            Self.logger.error("⚠️ [WalletManager] A bark call is still running — the final backup may miss what it writes")
        }
    }

    /// - Returns: whether all of them have ended
    func waitForDatabaseWriters(upTo limit: Duration) async -> Bool {
        var isWriting: Bool {
            runningServerCalls > 0
                || roundProgressionService?.isChecking == true
                || vtxoRefreshService?.isChecking == true
                || (exitProgressionService?.runningPasses ?? 0) > 0
        }
        let deadline = ContinuousClock.now.advanced(by: limit)
        while isWriting, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        return !isWriting
    }
}

/// Runs `operation` but waits no longer than `limit` for it. The operation
/// itself goes on: its late result goes to `onLate`, and `onEnd` runs once it
/// is over, in time or not.
/// - Returns: the result, or nil when the limit came first
@MainActor
func waitAtMost<T: Sendable>(
    _ limit: Duration,
    for operation: @escaping @MainActor () async -> T,
    onLate: @escaping @MainActor (T) async -> Void,
    onEnd: @escaping @MainActor () -> Void = {}
) async -> T? {
    let wait = ServerWait<T>()
    return await withCheckedContinuation { continuation in
        wait.continuation = continuation
        let timer = Task {
            do { try await Task.sleep(for: limit) } catch { return }
            _ = wait.finish(with: nil)
        }
        Task {
            let result = await operation()
            if wait.finish(with: result) {
                timer.cancel()
            } else {
                await onLate(result)
            }
            onEnd()
        }
    }
}

/// Lets the first of result and time limit end the wait, and only once
@MainActor
private final class ServerWait<T: Sendable> {
    var continuation: CheckedContinuation<T?, Never>?

    func finish(with result: T?) -> Bool {
        guard let continuation else { return false }
        self.continuation = nil
        continuation.resume(returning: result)
        return true
    }
}
