//
//  LinkedDevicesView.swift
//  Arké
//
//  Created by Christoph on 12/04/25.
//

import SwiftUI
import ArkeUI

struct LinkedDevicesView: View {
    @Environment(\.deviceRegistrationService) private var deviceService
    @State private var showingUnlinkAllConfirmation = false
    @State private var deviceToUnlink: DeviceRegistration?
    @State private var showingUnlinkConfirmation = false
    @State private var isUnlinking = false
    @State private var errorMessage: String?
    /// The merged two-store view. Read for the mirror-only entries the registry
    /// can't show, and for the wallet hash that scopes this list.
    @State private var otherDeviceReport: OtherDeviceReport?
    @State private var accountWalletHash: String?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.settingsLinkedDevices)
                    .font(.system(size: 28, weight: .bold, design: .default))

                Text(String(localized: "settings_manage_devices",
                            defaultValue: "Manage devices that have access to your wallet"))
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            
            // Content
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Current device
                    if let currentDevice = currentDevice {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(String(localized: "settings_this_device", defaultValue: "This Device"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                                .textCase(.uppercase)
                            
                            DeviceCard(device: currentDevice, isCurrent: true)
                        }
                    }
                    
                    // Other devices
                    if !otherDevices.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(String(localized: "settings_other_devices_count", defaultValue: "Other Devices (\(otherDevices.count))"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                                .textCase(.uppercase)
                            
                            ForEach(otherDevices) { device in
                                DeviceCard(
                                    device: device,
                                    isCurrent: false,
                                    onUnlink: {
                                        deviceToUnlink = device
                                        showingUnlinkConfirmation = true
                                    }
                                )
                            }
                        }
                    }

                    // Devices the fast mirror knows about but this device's
                    // registry copy does not. No unlink action on desktop yet
                    // (parity batch); `unlinkDevice` clears the mirror entries
                    // first and treats a row-less ID as success, and the iOS
                    // list offers it — see UnsyncedDeviceRow.
                    if let mirrorOnly = otherDeviceReport?.mirrorOnly, !mirrorOnly.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(String(localized: "settings_unsynced_devices",
                                        defaultValue: "Not Yet Synced"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                                .textCase(.uppercase)

                            ForEach(mirrorOnly) { device in
                                UnsyncedDeviceRow(device: device)
                                    .padding(12)
                                    .background(Color.orange.opacity(0.05))
                                    .cornerRadius(8)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(Color.orange.opacity(0.2), lineWidth: 1)
                                    )
                            }
                        }
                    }

                    // Say why the list is empty under that fault, as the
                    // delete screen does (`Wallet_Deletion_Ghost_Hardening.md` §11)
                    if otherDeviceReport?.ownIdentityUnknown == true {
                        Text(String(localized: "settings_devices_check_failed", defaultValue: "This device’s own identity couldn’t be read, so your other devices can’t be listed right now."))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }

                    // Danger zone
                    if !otherDevices.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L10n.settingsDangerZone)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.Arke.red)
                                .textCase(.uppercase)
                            
                            VStack(alignment: .leading, spacing: 12) {
                                Text(String(localized: "settings_unlink_all_help",
                                            defaultValue: "Use this if you've lost a device or want to revoke access from all other devices. This cannot be undone."))
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                
                                Button {
                                    showingUnlinkAllConfirmation = true
                                } label: {
                                    HStack {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                        Text(String(localized: "button_unlink_all_others",
                                                    defaultValue: "Unlink All Other Devices"))
                                    }
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Color.Arke.red)
                                    .cornerRadius(6)
                                }
                                .buttonStyle(.plain)
                                .disabled(isUnlinking)
                            }
                            .padding(16)
                            .background(Color.Arke.red.opacity(0.05))
                            .cornerRadius(8)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.Arke.red.opacity(0.2), lineWidth: 1)
                            )
                        }
                    }
                    
                    // Error message
                    if let errorMessage = errorMessage {
                        Text(errorMessage)
                            .foregroundColor(.Arke.red)
                            .font(.system(size: 13))
                            .padding(12)
                            .background(Color.Arke.red.opacity(0.1))
                            .cornerRadius(6)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .frame(minWidth: 600, minHeight: 400)
        .task {
            accountWalletHash = deviceService.accountWalletHash()
            await deviceService.loadRegisteredDevices()

            // Mirror entries are the ones the delete flow blocks on, so this
            // list has to read the same merged report the delete flow does
            otherDeviceReport = try? await deviceService.currentOtherDeviceReport()
        }
        .alert(String(localized: "settings_unlink_device", defaultValue: "Unlink Device"),
               isPresented: $showingUnlinkConfirmation, presenting: deviceToUnlink) { device in
            Button(L10n.buttonCancel, role: .cancel) { }
            Button(L10n.buttonUnlink, role: .destructive) {
                Task {
                    await unlinkDevice(device)
                }
            }
        } message: { device in
            Text(String(localized: "alert_unlink_device_message",
                        defaultValue: "Are you sure you want to unlink \(device.deviceName)? It will need to re-import the recovery phrase to regain access."))
        }
        .alert(String(localized: "button_unlink_all_others", defaultValue: "Unlink All Other Devices"),
               isPresented: $showingUnlinkAllConfirmation) {
            Button(L10n.buttonCancel, role: .cancel) { }
            Button(String(localized: "button_unlink_all_devices", defaultValue: "Unlink All (\(otherDevices.count) devices)"), role: .destructive) {
                Task {
                    await unlinkAllOtherDevices()
                }
            }
        } message: {
            Text(String(localized: "settings_unlink_all_warning",
                        defaultValue: "All other devices will lose access to the wallet. They will need to re-import the recovery phrase to regain access. This action cannot be undone."))
        }
    }
    
    // MARK: - Computed Properties
    
    private var currentDevice: DeviceRegistration? {
        deviceService.registeredDevices.first { device in
            do {
                let currentDeviceId = try deviceService.getOrCreateDeviceId()
                return device.deviceId == currentDeviceId
            } catch {
                return false
            }
        }
    }
    
    /// Other devices registered to *this* wallet.
    ///
    /// The wallet-hash scoping matches what the deletion decision has always
    /// applied. Without it this list also counted registrations left behind by
    /// other (test) wallets, so the two surfaces could disagree in both
    /// directions — too many devices here, or too few.
    private var otherDevices: [DeviceRegistration] {
        deviceService.registeredDevices.filter { device in
            do {
                let currentDeviceId = try deviceService.getOrCreateDeviceId()
                guard device.deviceId != currentDeviceId, device.isActive else { return false }
                // A missing hash means the account wallet is unknown (iCloud
                // sign-out, S10); stay unscoped rather than show nothing
                guard let accountWalletHash else { return true }
                return device.walletHash == accountWalletHash
            } catch {
                return false
            }
        }.sorted { $0.lastSeenAt > $1.lastSeenAt }
    }
    
    // MARK: - Actions
    
    private func unlinkDevice(_ device: DeviceRegistration) async {
        isUnlinking = true
        errorMessage = nil
        
        do {
            try await deviceService.unlinkDevice(device.deviceId)
        } catch {
            await MainActor.run {
                errorMessage = String(format: String(localized: "error_unlink_device",
                                                     defaultValue: "Failed to unlink device: %@"),
                                      error.localizedDescription)
            }
        }
        
        isUnlinking = false
    }
    
    private func unlinkAllOtherDevices() async {
        isUnlinking = true
        errorMessage = nil
        
        do {
            try await deviceService.unlinkAllOtherDevices()
        } catch {
            await MainActor.run {
                errorMessage = String(format: String(localized: "error_unlink_devices",
                                                     defaultValue: "Failed to unlink devices: %@"),
                                      error.localizedDescription)
            }
        }
        
        isUnlinking = false
    }
}

// MARK: - Device Card

struct DeviceCard: View {
    let device: DeviceRegistration
    let isCurrent: Bool
    var onUnlink: (() -> Void)? = nil
    
    var body: some View {
        HStack(spacing: 16) {
            // Platform icon
            Text(device.platformIcon)
                .font(.system(size: 40))
            
            // Device info
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(device.deviceName)
                        .font(.system(size: 16, weight: .semibold))
                    
                    if isCurrent {
                        Text(L10n.settingsThisDeviceParentheses)
                            .font(.system(size: 13))
                            .foregroundColor(.secondary)
                    }
                }
                
                HStack(spacing: 8) {
                    Text(device.platformDisplayName)
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                    
                    Text(L10n.symbolBullet)
                        .foregroundColor(.secondary)
                    
                    Text(device.lastSeenRelative)
                        .font(.system(size: 13))
                        .foregroundColor(device.isStale ? .Arke.red : .secondary)
                }
                
                HStack(spacing: 6) {
                    if device.hasSeed {
                        StatusBadge(text: L10n.statusFullWallet, color: .Arke.green)
                    } else {
                        StatusBadge(text: L10n.statusMetadataOnly, color: .Arke.orange)
                    }

                    if device.isStale {
                        StatusBadge(text: String(localized: "status_stale", defaultValue: "Stale"), color: .Arke.red)
                    }
                }
            }
            
            Spacer()
            
            // Unlink button for other devices
            if !isCurrent, let onUnlink = onUnlink {
                Button {
                    onUnlink()
                } label: {
                    Text(L10n.buttonUnlink)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.Arke.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.Arke.red.opacity(0.1))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.gray.opacity(0.2), lineWidth: 1)
        )
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color
    
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .cornerRadius(4)
    }
}
