//
//  WalletManager+Reconnect.swift
//  Arké
//
//  Getting back online: the user's retry (pull to refresh, the button in the
//  Connection Status sheet) and the automatic one (network back, return to
//  the foreground). Docs/Features/Offline_Experience.md §2.2.
//

import Foundation
import Network
import ArkeUI
import OSLog
#if os(iOS)
import UIKit
#endif

/// Turns network path updates into "the network came back" events. The first
/// update only sets the baseline, and a switch between two working networks
/// is not a return.
nonisolated struct NetworkReturnDetector: Sendable {
    private var wasSatisfied: Bool?

    mutating func returned(isSatisfied: Bool) -> Bool {
        defer { wasSatisfied = isSatisfied }
        return isSatisfied && wasSatisfied == false
    }
}

extension WalletManager {
    /// What a trigger still has to do once the passes in flight have ended
    nonisolated enum ReconnectStep: Equatable, Sendable {
        /// The launch could not open the wallet: run the launch again
        case reopen
        /// Open, but the last handshake failed: a refresh makes a new one
        case refresh
        /// Connected, or no wallet yet (onboarding)
        case nothing
    }

    nonisolated static func reconnectStep(walletOpenFailed: Bool, isInitialized: Bool, isConnected: Bool) -> ReconnectStep {
        if walletOpenFailed { return .reopen }
        return isInitialized && !isConnected ? .refresh : .nothing
    }

    /// Whether a failed open may be tried again without a relaunch, judged
    /// before that open. A second pass repeats the slot-restore decision, and
    /// a failed open can change its inputs: bark may leave an empty database
    /// behind, or migrate a frozen one and move its date into this tenure.
    /// Only a database that already outranks every slot copy stays the answer
    /// (contract rule 29; review 2026-12-22, F7 and R1).
    nonisolated static func mayReopen(after decision: SlotRestoreDecision?) -> Bool {
        if case .localIsAuthoritative = decision { return true }
        return false
    }

    /// Whether a manual retry can do anything: not while the first open is
    /// still running, nor when only a relaunch may try again
    var canRetryConnection: Bool {
        !isReadOnlyMode && (isInitialized || walletOpenFailed)
    }

    /// The user asked for fresh data. Opens the wallet first when the launch
    /// could not; the launch path ends in its own refresh. Returns when the
    /// refresh is done, or as soon as its handshake has failed: the rest of the
    /// pass runs on, but it cannot bring the connection back.
    func refreshOrReopen() async {
        guard walletOpenFailed, !isReadOnlyMode, !isDeletionInProgress else {
            if refreshContinuesOffline {
                await reconnectBesideOfflinePass()
            } else {
                await refreshUntilDoneOrOffline()
            }
            return
        }
        Self.logger.notice("🔁 [Reconnect] Wallet did not open earlier — trying again")
        // The restore check and the open write to disk; a suspension in the
        // middle is the 0xdead10cc kill (launch contract rule 25)
        await withBackgroundActivityAssertion("wallet-reopen") {
            while isHeadlessOpenInFlight {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            guard walletOpenFailed, !isReadOnlyMode, !isDeletionInProgress else { return }
            await initialize()
        }
    }

    private func refreshUntilDoneOrOffline() async {
        var isDone = false
        Task {
            await refresh()
            isDone = true
        }
        while !isDone, !refreshContinuesOffline {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
    }

    /// A pass without a server is still running, and a refresh would only join
    /// it. Dials on its own, so a server that is back is noticed at once, and
    /// loads the data when that pass has ended.
    private func reconnectBesideOfflinePass() async {
        guard !isReadOnlyMode, !isDeletionInProgress else { return }
        let generation = closeGeneration
        guard await refreshServer(), !walletClosed(since: generation) else { return }
        Self.logger.notice("🔁 [Reconnect] Connected beside a pass that runs without a server")
        lateHandshakes += 1
        processStateService?.updateConnectionStatus(connected: true)

        guard !isFollowUpRefreshQueued else { return }
        isFollowUpRefreshQueued = true
        Task {
            defer { isFollowUpRefreshQueued = false }
            while isLoadingWalletData {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            guard !walletClosed(since: generation) else { return }
            await refresh()
        }
    }

    /// The network came back, or the app returned to the foreground.
    ///
    /// The daemon wake runs at once and on every trigger, as the foreground
    /// return always did: its streams can be dead while the verdict still
    /// says connected, and a refresh does not restart them. What a wake cannot
    /// fix, a closed wallet or a failed verdict, waits for the passes in
    /// flight, because one that started offline is about to fail.
    func reconnectIfNeeded(trigger: String) async {
        Task { await wakeDaemonAfterForeground() }

        reconnectRequests += 1
        guard !isReconnecting else { return }
        isReconnecting = true
        defer { isReconnecting = false }

        var handledRequests: Int
        repeat {
            // Not for a pass that runs on without a server; see `refreshOrReopen`
            while isLoadingWalletData, !refreshContinuesOffline {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            handledRequests = reconnectRequests
            // Checked after the wait: a reopen must not start in the
            // background. The next foreground return asks again
            guard isInForeground, !isReadOnlyMode, !isDeletionInProgress else { return }

            let step = Self.reconnectStep(
                walletOpenFailed: walletOpenFailed,
                isInitialized: isInitialized,
                isConnected: connectionStatus.isConnected
            )
            Self.logger.notice("🔁 [Reconnect] \(trigger, privacy: .public): \(String(describing: step), privacy: .public)")
            switch step {
            case .reopen, .refresh: await refreshOrReopen()
            case .nothing: break
            }
        } while reconnectRequests != handledRequests
    }

    private var isInForeground: Bool {
        #if os(iOS)
        UIApplication.shared.applicationState != .background
        #else
        true
        #endif
    }

    /// Idempotent; the watch lives as long as the manager
    func startWatchingForNetworkReturn() {
        #if os(iOS)
        guard networkReturnTask == nil, wallet is BarkWalletFFI else { return }
        networkReturnTask = Task { [weak self] in
            var detector = NetworkReturnDetector()
            for await path in NWPathMonitor() {
                guard detector.returned(isSatisfied: path.status == .satisfied) else { continue }
                // Its own task, so a slow attempt never holds up path updates
                Task { [weak self] in
                    // DNS and routes lag the path update by a moment
                    try? await Task.sleep(for: .seconds(1))
                    // In the background the foreground return does this instead
                    guard let self, self.isInForeground else { return }
                    await self.reconnectIfNeeded(trigger: "network back")
                }
            }
        }
        #endif
    }
}
