//
//  WalletView_iOS.swift
//  Ark wallet prototype
//
//  Created by Christoph on 10/16/25.
//

import SwiftUI
import SwiftData
import ArkeUI
import Bark

enum WalletTab: String, CaseIterable {
    case activity = "Activity"
    case send = "Send"
    case receive = "Receive"
    
    var systemImage: String {
        switch self {
        case .activity: return "bitcoinsign"
        case .send: return "arrow.up"
        case .receive: return "arrow.down"
        }
    }
    
    var label: String {
        return self.rawValue
    }
}

// Navigation destinations for Activity tab
enum ActivityDestination: Hashable {
    case balance
    case transaction(TransactionModel)
    case contact(ContactModel)
    case settings
    /// Settings › Linked Devices, reachable programmatically for the
    /// new-device notification tap; the Settings row itself still uses
    /// a destination-based NavigationLink.
    case linkedDevices
    case exit
    case contacts
    case tags
    case data
    case dataDetail(DataDetailItem_iOS)
}

// Enum to represent the selected item in the data view
enum DataDetailItem_iOS: Hashable {
    case vtxo(VTXOModel)
    case utxo(UTXOModel)
}

struct WalletView_iOS: View {
    @State private var selectedTab: WalletTab = .activity
    
    // Navigation paths for each tab
    @State private var activityNavPath = NavigationPath()
    @State private var sendNavPath = NavigationPath()
    @State private var receiveNavPath = NavigationPath()
    
    // State for modals and sheets
    @State private var editingContact: ContactModel?
    @State private var prefilledSendAddress: String?
    @State private var prefilledSendContact: ContactModel?
    @State private var selectedTransaction: TransactionModel?
    
    // State for activity filtering
    @State private var activityFilterTag: TagModel?
    @State private var activityFilterContact: ContactModel?
    
    // Track if this is the first appearance of the view
    @State private var hasAppearedBefore = false
    
    // Toggle for send and receive tab interactions
    @State private var sendTabDoubleTapTrigger = 0
    @State private var receiveTabDoubleTapTrigger = 0
    
    // State for tilt-to-share motion detection
    @State private var motionManager = MotionManager()
    @State private var showPaymentInfoSheet = false
    @State private var receivedPaymentInfo: ReceivedPaymentInfo?
    @State private var isTiltOverlayLocked = false

    /// The release note due on this install, presented once after the
    /// first appearance; `WhatsNewSheet` acknowledges it on dismissal
    /// (Features/Whats_New_Sheet.md §2).
    @State private var pendingWhatsNew: WhatsNewRelease?
    /// Set when this launch consumed a notification tap. The wallet is
    /// already initialized when this view first appears, so the route is
    /// taken on the first body pass, long before the release-note slot
    /// decides; without this flag the slot saw no pending route and put
    /// the note over the screen the tap opened (build 29 range review).
    @State private var notificationRouteConsumedThisLaunch = false

    @Environment(WalletManager.self) private var manager
    @Environment(NotificationTapRouter.self) private var tapRouter

    let onWalletDeleted: (() -> Void)?
    
    init(onWalletDeleted: (() -> Void)? = nil) {
        self.onWalletDeleted = onWalletDeleted
        
        // Customize navigation bar appearance
        let appearance = UINavigationBarAppearance()
        appearance.largeTitleTextAttributes = [
            .font: UIFont(descriptor: UIFontDescriptor.preferredFontDescriptor(withTextStyle: .largeTitle).withDesign(.serif)!, size: 34)
        ]
        appearance.titleTextAttributes = [
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold)
        ]
        
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
    }
    
    // Custom binding to detect tab re-selection
    private var selectedTabBinding: Binding<WalletTab> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                let oldValue = selectedTab
                
                print("📍 [WalletView_iOS] Tab selection: \(oldValue) → \(newValue)")
                
                // Detect tab re-selection (tapping already-selected tab)
                if newValue == oldValue {
                    print("👆 [WalletView_iOS] Tab re-selection detected: \(newValue)")
                    
                    // Handle Send tab re-selection - toggle input method
                    if newValue == .send {
                        sendTabDoubleTapTrigger += 1
                        print("   └─ sendTabDoubleTapTrigger incremented to: \(sendTabDoubleTapTrigger)")
                    }
                    
                    // Handle Receive tab re-selection - toggle display mode
                    if newValue == .receive {
                        receiveTabDoubleTapTrigger += 1
                        print("   └─ receiveTabDoubleTapTrigger incremented to: \(receiveTabDoubleTapTrigger)")
                    }
                    
                    // Could handle other tabs here (e.g., scroll to top on Activity)
                    
                }
                
                // Clear send prefilled data when navigating away from send
                if oldValue == .send && newValue != .send {
                    prefilledSendAddress = nil
                    prefilledSendContact = nil
                    print("   └─ Cleared send prefilled data")
                }
                
                // Always update the state
                selectedTab = newValue
            }
        )
    }
    
    var body: some View {
        TabView(selection: selectedTabBinding) {
            // MARK: - Activity Tab
            NavigationStack(path: $activityNavPath) {
                ActivityView_iOS(
                    selectedTransaction: $selectedTransaction,
                    filterTag: activityFilterTag?.toPersistentTag(),
                    filterContact: activityFilterContact?.toPersistentContact(),
                    onClearFilter: {
                        activityFilterTag = nil
                        activityFilterContact = nil
                    },
                    onNavigate: { destination in
                        activityNavPath.append(destination)
                    },
                    onNavigateToReceive: {
                        selectedTab = .receive
                    }
                )
                .navigationDestination(for: ActivityDestination.self) { destination in
                    switch destination {
                    case .balance:
                        BalanceView_iOS()
                    case .transaction(let transaction):
                        TransactionDetailView_iOS(
                            transaction: transaction,
                            onNavigateToContact: { contact in
                                activityNavPath.append(ActivityDestination.contact(contact))
                            },
                            onNavigateToTag: { tag in
                                // Apply tag filter and pop back to activity view
                                activityFilterTag = tag
                                activityFilterContact = nil
                                
                                // Pop navigation stack back to root
                                if !activityNavPath.isEmpty {
                                    activityNavPath.removeLast(activityNavPath.count)
                                }
                            }
                        )
                    case .contact(let contact):
                        ContactDetailView_iOS(
                            contact: contact,
                            onSendToAddress: { address in
                                // Navigate to send tab with prefilled data
                                prefilledSendAddress = address.address
                                prefilledSendContact = contact
                                selectedTab = .send
                            },
                            onEdit: {
                                editingContact = contact
                            },
                            onDelete: {
                                Task {
                                    await deleteContact(contact)
                                }
                            },
                            onNavigateToActivity: { contact in
                                if let contact {
                                    print("🔄 [WalletView_iOS] Activity tab: Filtering by contact: \(contact.displayName)")
                                    activityFilterContact = contact
                                } else {
                                    print("🔄 [WalletView_iOS] Activity tab: Clearing contact filter")
                                    activityFilterContact = nil
                                }
                                
                                // Clear any tag filter to avoid conflicts
                                activityFilterTag = nil
                                
                                // Pop navigation stack back to root
                                if !activityNavPath.isEmpty {
                                    activityNavPath.removeLast(activityNavPath.count)
                                }
                                
                                // ActivityView_iOS will automatically re-render with the new filter
                            }
                        )
                    case .settings:
                        SettingsView_iOS(
                            onWalletDeleted: onWalletDeleted,
                            onNavigateToActivity: {
                                // Pop entire navigation stack to return to Activity root
                                if !activityNavPath.isEmpty {
                                    activityNavPath.removeLast(activityNavPath.count)
                                }
                            },
                            onNavigateToBalance: {
                                activityNavPath.append(ActivityDestination.balance)
                            }
                        )
                    case .linkedDevices:
                        LinkedDevicesView_iOS(onNavigateToActivity: {
                            if !activityNavPath.isEmpty {
                                activityNavPath.removeLast(activityNavPath.count)
                            }
                        })
                    case .exit:
                        ExitView_iOS(
                            onNavigateToBalance: {
                                activityNavPath.append(ActivityDestination.balance)
                            },
                            onNavigateToActivity: {
                                // Pop entire navigation stack to return to Activity root
                                if !activityNavPath.isEmpty {
                                    activityNavPath.removeLast(activityNavPath.count)
                                }
                            }
                        )
                    case .contacts:
                        // Note: This is currently unused - contacts are accessed via SendView
                        // Consider removing this case if not needed
                        ContactsView_iOS(
                            onSelectContact: { contact, address in
                                // Navigate to send tab with prefilled data
                                prefilledSendAddress = address.address
                                prefilledSendContact = contact
                                selectedTab = .send
                            },
                            onNavigateToActivity: { contact in
                                // Already on activity tab, just apply the filter and pop back
                                activityFilterContact = contact
                                activityFilterTag = nil
                                if !activityNavPath.isEmpty {
                                    activityNavPath.removeLast(activityNavPath.count)
                                }
                            }
                        )
                        .navigationTitle(L10n.contactsTitle)
                    case .tags:
                        TagsView_iOS { tag in
                            // Apply tag filter and pop back to activity view
                            activityFilterTag = tag
                            activityNavPath.removeLast()
                        }
                        .navigationTitle(L10n.tagsTitle)
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                    case .data:
                        // Only show data view in primary mode (requires ASP connection)
                        if !manager.isReadOnlyMode {
                            DataView_iOS(onNavigateToDetail: { dataItem in
                                activityNavPath.append(ActivityDestination.dataDetail(dataItem))
                            })
                        } else {
                            Text(String(localized: "data_readonly_unavailable", defaultValue: "Data view not available in read-only mode"))
                        }
                    case .dataDetail(let dataItem):
                        switch dataItem {
                        case .vtxo(let vtxo):
                            VTXODetailView(vtxo: vtxo)
                        case .utxo(let utxo):
                            UTXODetailView(utxo: utxo)
                        }
                    }
                }
            }
            .tabItem {
                Label {
                    Text(String(localized: "accessibility_tab_activity", defaultValue: "Activity"))
                } icon: {
                    Image(systemName: WalletTab.activity.systemImage)
                        .font(.system(size: 24, weight: .semibold))
                }
                .labelStyle(.iconOnly)
            }
            .tag(WalletTab.activity)
            
            // MARK: - Send Tab (only in primary mode)
            if !manager.isReadOnlyMode {
                NavigationStack(path: $sendNavPath) {
                SendView_iOS(
                    prefilledRecipient: prefilledSendAddress,
                    prefilledContact: prefilledSendContact,
                    onNavigateToContact: { contact in
                        sendNavPath.append(contact)
                    },
                    onNavigateToActivity: { contact in
                        if let contact {
                            print("🔄 [WalletView_iOS] Navigating to Activity tab with contact filter: \(contact.displayName)")
                        } else {
                            print("🔄 [WalletView_iOS] Navigating to Activity tab (no filter)")
                        }
                        
                        // Set the contact filter
                        activityFilterContact = contact
                        
                        // Clear any tag filter to avoid conflicts
                        activityFilterTag = nil
                        
                        // Clear the send navigation path
                        if !sendNavPath.isEmpty {
                            sendNavPath.removeLast(sendNavPath.count)
                        }
                        
                        // Clear the activity navigation path to ensure we're at root
                        if !activityNavPath.isEmpty {
                            activityNavPath.removeLast(activityNavPath.count)
                        }
                        
                        // Switch to activity tab
                        selectedTab = .activity
                        
                        // Clear send prefilled data
                        prefilledSendAddress = nil
                        prefilledSendContact = nil
                    },
                    doubleTapTrigger: sendTabDoubleTapTrigger
                )
                .navigationBarHidden(true)
                .navigationDestination(for: ContactModel.self) { contact in
                    ContactDetailView_iOS(
                        contact: contact,
                        onSendToAddress: { address in
                            // Pop back and fill the send form
                            sendNavPath.removeLast()
                            prefilledSendAddress = address.address
                            prefilledSendContact = contact
                        },
                        onEdit: {
                            editingContact = contact
                        },
                        onDelete: {
                            Task {
                                await deleteContact(contact)
                            }
                        },
                        onNavigateToActivity: { contact in
                            // Clear any filters when navigating from send tab
                            activityFilterContact = contact
                            activityFilterTag = nil
                            
                            // Clear the activity navigation path to ensure we're at root
                            if !activityNavPath.isEmpty {
                                activityNavPath.removeLast(activityNavPath.count)
                            }
                            
                            // Navigate to activity tab
                            selectedTab = .activity
                        }
                    )
                }
            }
                .tabItem {
                    Label {
                        Text(String(localized: "accessibility_tab_send", defaultValue: "Send"))
                    } icon: {
                        Image(systemName: WalletTab.send.systemImage)
                            .font(.system(size: 24, weight: .semibold))
                    }
                    .labelStyle(.iconOnly)
                }
                .tag(WalletTab.send)
            }
            
            // MARK: - Receive Tab
            // In read-only mode, Lightning invoice generation is hidden (requires ASP)
            // but addresses still work via CloudKit sync
            NavigationStack(path: $receiveNavPath) {
                ReceiveView_iOS(
                    doubleTapTrigger: receiveTabDoubleTapTrigger
                )
            }
            // Received-payment sound and haptic only while the user is on this tab
            .receivePaymentFeedback(isActive: selectedTab == .receive)
            .tabItem {
                Label {
                    Text(String(localized: "accessibility_tab_receive", defaultValue: "Receive"))
                } icon: {
                    Image(systemName: WalletTab.receive.systemImage)
                        .font(.system(size: 24, weight: .semibold))
                }
                .labelStyle(.iconOnly)
            }
            .tag(WalletTab.receive)
        }
        .tint(Color.Arke.gold)
        // Exchange-rate refreshes live on the wallet root so they only run
        // once a wallet exists (Fiat_Rates.md) — not during onboarding
        .fiatRatesRefreshTriggers()
        .sheet(item: $editingContact) { contact in
            NavigationStack {
                ContactEditor_iOS(
                    editingContact: contact,
                    onSave: { updatedContact in
                        Task {
                            await updateContact(updatedContact)
                        }
                        editingContact = nil
                    },
                    onCancel: {
                        editingContact = nil
                    },
                    onDelete: { contactToDelete in
                        Task {
                            await deleteContact(contactToDelete)
                        }
                        editingContact = nil
                    }
                )
                .environment(manager)
                .environment(manager.contactServiceForEnvironment)
            }
        }
        .overlay(alignment: .center) {
            // Tilt-activated share overlay - placed at TabView level to cover everything
            // Only visible when on Activity tab
            TiltShareOverlay_iOS(
                arkAddress: manager.arkAddress,
                onchainAddress: manager.onchainAddress,
                isVisible: (motionManager.isForwardTilted || isTiltOverlayLocked) && selectedTab == .activity,
                isLocked: $isTiltOverlayLocked,
                onNavigateToSend: { bip21URI in
                    // Navigate to send tab with pre-filled BIP-21 URI
                    prefilledSendAddress = bip21URI
                    selectedTab = .send
                },
                onNavigateToContactEditor: { address, _ in
                    // For now, just navigate to send view with the address
                    // User can add to contacts from the SendView_iOS interface
                    prefilledSendAddress = address
                    selectedTab = .send
                },
                onPaymentInfoReceived: { paymentInfo in
                    // Store received payment info and show sheet
                    receivedPaymentInfo = paymentInfo
                    showPaymentInfoSheet = true
                }
            )
        }
        .sheet(isPresented: $showPaymentInfoSheet) {
            if let receivedInfo = receivedPaymentInfo {
                PaymentInfoReceivedSheet(
                    receivedInfo: receivedInfo,
                    onPay: { uri in
                        prefilledSendAddress = uri
                        selectedTab = .send
                        receivedPaymentInfo = nil
                    },
                    onNavigateToContact: { contact in
                        // Navigate to contact detail view
                        activityNavPath.append(ActivityDestination.contact(contact))
                        receivedPaymentInfo = nil
                    },
                    onDismiss: {
                        receivedPaymentInfo = nil
                    }
                )
                .environment(manager)
            }
        }
        .sheet(item: $pendingWhatsNew) { release in
            WhatsNewSheet(release: release)
        }
        .task {
            // Only refresh if this view has appeared before
            // On first appearance, MainView_iOS has already called initialize()
            // which loads all data. We only want to refresh on subsequent
            // appearances (e.g., returning from background, navigating back)
            if hasAppearedBefore {
                print("🔄 [WalletView_iOS] 📍 REFRESH: Calling refresh() (hasAppearedBefore=true)")
                print("   └─ Location: WalletView_iOS .task block (subsequent appearance)")
                await manager.refresh()
                print("✅ [WalletView_iOS] 📍 REFRESH: Complete")
            } else {
                print("⏭️ [WalletView_iOS] 📍 SKIP: Skipping refresh (hasAppearedBefore=false)")
                print("   └─ Data already loaded by MainView_iOS initialization")
                hasAppearedBefore = true
                await presentWhatsNewIfDue()
            }
        }
        .onAppear {
            // Start motion monitoring if on Activity tab
            if selectedTab == .activity {
                motionManager.startMonitoring()
            }
            PaymentFeedback.shared.preload()
        }
        .onDisappear {
            motionManager.stopMonitoring()
        }
        .onChange(of: selectedTab) { oldValue, newValue in
            // Start/stop motion monitoring based on tab selection
            if newValue == .activity {
                motionManager.startMonitoring()
            } else {
                motionManager.stopMonitoring()
            }
        }
        // A tapped notification waits in the router until the wallet is
        // initialized; both triggers funnel into one consumer so a tap that
        // arrives before or after initialization is handled the same way
        // (Features/Notification_Tap_Routing.md).
        .onChange(of: tapRouter.pendingRoute, initial: true) { _, _ in
            consumePendingNotificationRoute()
        }
        .onChange(of: manager.isInitialized) { _, _ in
            consumePendingNotificationRoute()
        }
    }

    // MARK: - Notification Tap Routing

    /// The release note slot: after the wallet's first appearance has
    /// settled, show the current note once per install. A launch spoken
    /// for by a notification tap or another sheet keeps the note for the
    /// next launch; nothing is acknowledged until the sheet is dismissed
    /// (Features/Whats_New_Sheet.md §2.2).
    private func presentWhatsNewIfDue() async {
        // Let MainView's wallet transition finish before a sheet rides on it
        try? await Task.sleep(for: .seconds(0.8))
        guard !Task.isCancelled else { return }
        let decision = WhatsNewPresentation.decide(
            lastSeen: WhatsNewStore().lastSeenReleaseID,
            current: WhatsNewCatalog.current?.id,
            hasPendingRoute: tapRouter.pendingRoute != nil || notificationRouteConsumedThisLaunch,
            otherSheetShowing: showPaymentInfoSheet || editingContact != nil
        )
        if case .present = decision, let release = WhatsNewCatalog.current {
            pendingWhatsNew = release
        }
    }

    private func consumePendingNotificationRoute() {
        guard manager.isInitialized, tapRouter.pendingRoute != nil, let tap = tapRouter.take() else { return }
        notificationRouteConsumedThisLaunch = true
        print("🔔 [WalletView_iOS] Consuming notification route: \(tap.route)")
        Task { @MainActor in
            await navigate(toNotificationRoute: tap.route, deliveredAt: tap.deliveredAt)
        }
    }

    private func navigate(toNotificationRoute route: NotificationRoute, deliveredAt: Date) async {
        if route == .exitCheckIn && !manager.isReadOnlyMode {
            // Posted here rather than in the app delegate so the wallet
            // handle is open when ExitProgressionService acts on it. The
            // service ignores it until its own launch pass has started.
            NotificationCenter.default.post(name: .exitCheckInReceived, object: nil)
        }

        // If the user moves on while the refresh below runs, the tap is
        // stale: do not yank them out of whatever they opened.
        let pathCountAtTap = activityNavPath.count
        let tabAtTap = selectedTab

        var target = route.resolveTarget(transactions: [], deliveredAt: deliveredAt)
        if route.needsRefreshedTransactions {
            // The first call usually joins the refresh the tap triggered
            // through .mailboxUpdateReceived, but it can also join one that
            // started before the push arrived and holds pre-payment data;
            // when nothing fresh enough shows up, refresh once more.
            for attempt in 1...2 {
                await manager.refresh()
                let transactions = manager.transactionServiceInstance?.transactions ?? []
                target = route.resolveTarget(transactions: transactions, deliveredAt: deliveredAt)
                if target != .activity { break }
                if case .receivedPayment(let count) = route, count > 1 { break }
                print("🔔 [WalletView_iOS] Notification route \(route): no fresh match after refresh \(attempt)")
            }
            guard activityNavPath.count == pathCountAtTap, selectedTab == tabAtTap else {
                print("🔔 [WalletView_iOS] Notification route \(route) abandoned: user navigated during refresh")
                return
            }
        }

        // Exits are a primary-device feature; a secondary that still holds
        // an old check-in reminder lands on Activity instead of an error.
        if target == .exit && manager.isReadOnlyMode {
            target = .activity
        }
        // Compact on purpose: the model carries the invoice and preimage,
        // and this line ends up in the exportable debug log
        let targetDescription: String
        if case .transaction(let transaction) = target {
            targetDescription = "transaction(\(transaction.txid))"
        } else {
            targetDescription = String(describing: target)
        }
        print("🔔 [WalletView_iOS] Notification route \(route) → \(targetDescription)")

        if !activityNavPath.isEmpty {
            activityNavPath.removeLast(activityNavPath.count)
        }
        if selectedTab == .send {
            // Same clearing the tab binding's setter does when leaving Send
            prefilledSendAddress = nil
            prefilledSendContact = nil
        }
        selectedTab = .activity

        switch target {
        case .activity:
            break
        case .transaction(let transaction):
            activityNavPath.append(ActivityDestination.transaction(transaction))
        case .exit:
            activityNavPath.append(ActivityDestination.exit)
        case .balance:
            activityNavPath.append(ActivityDestination.balance)
        case .linkedDevices:
            // Settings first so Back lands where the notification text points
            activityNavPath.append(ActivityDestination.settings)
            activityNavPath.append(ActivityDestination.linkedDevices)
        }
    }

    // MARK: - Contact Management Methods
    
    private func deleteContact(_ contact: ContactModel) async {
        do {
            try await manager.deleteContact(contact.id)
            print("✅ Successfully deleted contact: \(contact.displayName)")
        } catch {
            print("❌ Failed to delete contact: \(error)")
        }
    }
    
    private func updateContact(_ contact: ContactModel) async {
        do {
            try await manager.updateContact(contact)
            print("✅ Successfully updated contact: \(contact.displayName)")
        } catch {
            print("❌ Failed to update contact: \(error)")
        }
    }
}
