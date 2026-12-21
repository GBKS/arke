//
//  VTXODetailView.swift
//  Ark wallet prototype
//
//  Created by Christoph on 10/19/25.
//

import SwiftUI
import ArkeUI

struct VTXODetailView: View {
    let vtxo: VTXOModel
    
    @Environment(WalletManager.self) private var walletManager
    @State private var currentVtxo: VTXOModel
    @State private var currentBlockHeight: Int?
    @State private var reloadTrigger = 0
    
    // Minimum amount of sats required for a refresh operation (bark's dust floor)
    private let minimumRefreshAmountSats: UInt64 = RefreshExclusion.minimumRefreshAmountSats
    
    init(vtxo: VTXOModel) {
        self.vtxo = vtxo
        self._currentVtxo = State(initialValue: vtxo)
    }
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Header Section
                VStack(spacing: 16) {
                    HStack {
                        Image(systemName: currentVtxo.state.iconName)
                            .font(.system(size: 50))
                            .foregroundColor(currentVtxo.state.iconColor)
                        
                        VStack(alignment: .leading) {
                            Text(currentVtxo.formattedAmount)
                                .font(.largeTitle)
                                .fontWeight(.bold)
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            
                            Text(currentVtxo.state.displayName)
                                .font(.subheadline)
                                .foregroundColor(currentVtxo.state.iconColor)
                        }
                        
                        Spacer()
                    }
                }
                
                Divider()
                
                // Developer Actions Section
                VTXODeveloperActionsView(
                    vtxo: currentVtxo,
                    minimumRefreshAmountSats: minimumRefreshAmountSats
                ) {
                    await refreshVTXO()
                }
                // Its results and fee estimate are per VTXO: a new selection
                // gets a fresh view instead of the previous one's state
                .id(currentVtxo.id)
                
                // Show message if refresh is disabled due to amount being too small
                if currentVtxo.amountSat <= minimumRefreshAmountSats {
                    Text("Refresh is disabled because the amount (\(currentVtxo.formattedAmount)) is smaller than the minimum required (\(BitcoinFormatter.shared.formatAmount(Int(minimumRefreshAmountSats)))).")
                        .font(.body)
                        .lineSpacing(6)
                        .foregroundColor(.secondary)
                }
                
                Divider()
                
                // Details Section
                VStack(alignment: .leading, spacing: 16) {
                    /*
                    Text(String(localized: "balance_vtxo_details", defaultValue: "VTXO Details"))
                        .font(.headline)
                        .fontWeight(.semibold)
                    */
                    
                    VStack(spacing: 12) {
                        // Outpoint (ID)
                        DetailRow(
                            title: String(localized: "data_outpoint", defaultValue: "Outpoint"),
                            value: currentVtxo.outpoint,
                            isCopyable: true
                        )
                        
                        // Transaction ID
                        DetailRow(
                            title: L10n.activityTransactionId,
                            value: currentVtxo.txid,
                            isCopyable: true
                        )
                        
                        // Output Index
                        DetailRow(
                            title: String(localized: "data_output_index", defaultValue: "Output Index"),
                            value: String(currentVtxo.vout)
                        )
                        
                        // VTXO Kind
                        DetailRow(
                            title: String(localized: "data_vtxo_kind", defaultValue: "VTXO Kind"),
                            value: currentVtxo.kind.displayName
                        )
                        
                        // State
                        DetailRow(
                            title: String(localized: "label_state", defaultValue: "State"),
                            value: currentVtxo.state.displayName
                        )
                        
                        // Expiry Height (0 means unknown)
                        DetailRow(
                            title: String(localized: "data_expiry_height", defaultValue: "Expiry Height"),
                            value: expiryHeightValue
                        )

                        // Exit Depth
                        DetailRow(
                            title: String(localized: "data_exit_depth", defaultValue: "Exit Depth"),
                            value: currentVtxo.exitDepth.formatted()
                        )

                        // Exit Transaction Weight
                        DetailRow(
                            title: String(localized: "data_exit_transaction_weight", defaultValue: "Exit Transaction Weight"),
                            value: "\(currentVtxo.exitTxWeightWu.formatted()) WU"
                        )
                    }
                }
                
                Spacer()
            }
            .padding()
        }
        .navigationTitle(String(localized: "balance_vtxo_details", defaultValue: "VTXO Details"))
        #if os(macOS)
        .background(Color(nsColor: .windowBackgroundColor))
        #else
        .background(Color(.systemBackground))
        #endif
        .task(id: reloadTrigger) {
            await loadVTXO()
        }
    }
    
    // MARK: - Expiry Formatting

    private var expiryHeightValue: String {
        guard currentVtxo.expiryHeight > 0 else {
            return L10n.dataUnknown
        }
        var value = currentVtxo.expiryHeight.formatted()
        if let blockHeight = currentBlockHeight {
            let blocksUntilExpiry = currentVtxo.expiryHeight - blockHeight
            if blocksUntilExpiry > 0 {
                value += " (~\(BlockTimeFormatter.duration(forBlocks: blocksUntilExpiry)))"
            }
        }
        return value
    }

    // MARK: - Data Loading

    private func loadVTXO() async {
        do {
            currentBlockHeight = try? await walletManager.getLatestBlockHeight()
            let vtxos = try await walletManager.getVTXOs()
            if let updatedVtxo = vtxos.first(where: { $0.id == vtxo.id }) {
                currentVtxo = updatedVtxo
                print("✅ Refreshed VTXO data: \(updatedVtxo.id)")
            } else {
                print("⚠️ VTXO no longer exists: \(vtxo.id)")
            }
        } catch {
            print("❌ Failed to load VTXO: \(error)")
        }
    }
    
    private func refreshVTXO() async {
        reloadTrigger += 1
    }
}
