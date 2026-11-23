//
//  AppDelegate_iOS.swift
//  Arké mobile
//
//  Handles APNs token registration and notification handling
//

import UIKit
import UserNotifications
import OSLog

class AppDelegate_iOS: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Logger for AppDelegate operations
    static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.arke", category: "AppDelegate")
    // MARK: - Initialization
    
    override init() {
        super.init()
        // Set this class as the notification center delegate
        UNUserNotificationCenter.current().delegate = self
        Self.logger.info("UNUserNotificationCenter delegate set")
    }

    // MARK: - Launch

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // BGTask handlers must be registered before this method returns —
        // later registrations are silently ignored by the API
        BackgroundTaskCoordinator.shared.registerTasks()
        return true
    }

    // MARK: - APNs Token Management
    
    /// Called when APNs successfully registers and returns a device token
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        // Convert device token to hex string
        let tokenString = deviceToken.map { String(format: "%02x", $0) }.joined()
        
        Self.logger.info("APNs device token received: \(tokenString)")
        
        // Store token for relay registration
        UserDefaults.standard.set(tokenString, forKey: "apns_device_token")
        
        // Post notification that token is available
        NotificationCenter.default.post(
            name: .apnsTokenReceived,
            object: nil,
            userInfo: ["token": tokenString]
        )
    }
    
    /// Called when APNs registration fails
    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        Self.logger.error("APNs failed to register: \(error.localizedDescription)")
        
        // Clear any stale token
        UserDefaults.standard.removeObject(forKey: "apns_device_token")
    }
    
    /// Called when a notification is received while app is in foreground or background
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Self.logger.info("APNs received remote notification at \(Date())")
        Self.logger.debug("APNs notification payload: \(String(describing: userInfo))")
        Self.logger.debug("APNs app state: \(application.applicationState.description)")
        
        // Determine if this is a silent notification
        let aps = userInfo["aps"] as? [String: Any]
        let contentAvailable = aps?["content-available"] as? Int
        let hasAlert = aps?["alert"] != nil
        let hasSound = aps?["sound"] != nil
        let hasBadge = aps?["badge"] != nil
        let isSilent = contentAvailable == 1 && !hasAlert && !hasSound && !hasBadge
        
        Self.logger.info("Notification type: \(isSilent ? "SILENT" : "VISIBLE") (content-available: \(contentAvailable ?? 0), alert: \(hasAlert), sound: \(hasSound), badge: \(hasBadge))")
        
        if isSilent {
            Self.logger.info("Processing silent notification in background - app will fetch new data without user notification")
        }
        
        // Check if this is a CloudKit notification
        if userInfo["ck"] != nil {
            Self.logger.info("CloudKit notification received")
            completionHandler(.newData)
            return
        }
        
        // Relay-initiated auth wake (Docs/Features/Background_Execution.md, "Auth wake push"): re-register the
        // mailbox authorization instead of syncing. Must be routed before the
        // generic contains("mailbox") branch below, which would funnel it into
        // a full refresh() that never re-registers. The completion handler is
        // called once the pass finishes — iOS uses the result to budget future
        // background time, so failures must not report .newData.
        if let notificationType = userInfo["type"] as? String,
           notificationType == "mailbox_auth_refresh" {
            Self.logger.info("Auth wake push received - refreshing relay authorization")
            BackgroundTaskCoordinator.shared.handleAuthWakePush(
                payloadMailboxId: userInfo["mailbox_id"] as? String
            ) { outcome in
                DispatchQueue.main.async {
                    switch outcome {
                    case .refreshed: completionHandler(.newData)
                    case .nothingToDo: completionHandler(.noData)
                    case .failed: completionHandler(.failed)
                    }
                }
            }
            return
        }

        // Check if this is a mailbox notification from relay
        // The relay sends notifications with type="mailbox_arkoor" and includes vtxo_count
        Self.logger.debug("Checking for mailbox notification...")
        if let notificationType = userInfo["type"] as? String,
           notificationType.contains("mailbox") {
            Self.logger.info("Mailbox notification confirmed (type: \(notificationType)) - posting NotificationCenter event")

            if let vtxoCount = userInfo["vtxo_count"] {
                Self.logger.info("Mailbox contains \(vtxoCount as! NSObject) VTXOs")
            }
            
            // Post notification to trigger wallet sync
            NotificationCenter.default.post(
                name: .mailboxUpdateReceived,
                object: nil
            )
            Self.logger.debug("NotificationCenter.post completed - wallet refresh triggered")

            BackgroundEventJournal.record(.mailboxPush, detail: notificationType)

            completionHandler(.newData)
            return
        } else {
            Self.logger.debug("Not a mailbox notification")
        }
        
        Self.logger.info("No actionable notification data found - returning .noData")
        completionHandler(.noData)
    }
    
    // MARK: - UNUserNotificationCenterDelegate
    
    /// Called when a notification is received while app is in the FOREGROUND
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let userInfo = notification.request.content.userInfo
        
        Self.logger.info("Received notification while app is active (foreground)")
        Self.logger.debug("Foreground notification payload: \(String(describing: userInfo))")
        
        // Check if this is a CloudKit notification
        if userInfo["ck"] != nil {
            Self.logger.info("CloudKit notification in foreground")
            // Don't show CloudKit notifications to user
            completionHandler([])
            return
        }
        
        // Check if this is a mailbox notification from relay
        // The relay sends notifications with type="mailbox_arkoor" and includes vtxo_count
        Self.logger.debug("Checking for mailbox notification...")
        if let notificationType = userInfo["type"] as? String,
           notificationType.contains("mailbox") {
            Self.logger.info("Mailbox notification confirmed (type: \(notificationType)) - posting NotificationCenter event")
            
            // Post notification to trigger wallet sync
            NotificationCenter.default.post(
                name: .mailboxUpdateReceived,
                object: nil
            )
            Self.logger.debug("NotificationCenter.post completed")
            
            // Show the notification banner (it has the amount and message)
            completionHandler([.banner, .sound])
            return
        } else {
            Self.logger.debug("Not a mailbox notification")
        }
        
        // For other notifications, show banner and sound
        completionHandler([.banner, .sound])
    }
    
    /// Called when user taps on a notification (app closed, background, or foreground)
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let content = response.notification.request.content
        let userInfo = content.userInfo

        Self.logger.info("User tapped notification")
        Self.logger.debug("Notification tap payload: \(String(describing: userInfo))")

        // Check if this is a mailbox notification
        if let notificationType = userInfo["type"] as? String,
           notificationType.contains("mailbox") {
            Self.logger.info("User tapped mailbox notification - posting NotificationCenter event")

            // Post notification to trigger wallet sync when app becomes active
            NotificationCenter.default.post(
                name: .mailboxUpdateReceived,
                object: nil
            )
            Self.logger.debug("NotificationCenter.post completed")
        }

        // Hand the destination to WalletView_iOS as state, not a broadcast:
        // on a cold start this runs before the wallet handle is open and
        // before the view exists (Features/Notification_Tap_Routing.md).
        // The exit check-in event is posted by the consumer for the same
        // reason — posted here it reached ExitProgressionService (built in
        // WalletManager.init) while its handle was still closed.
        if let route = NotificationRoute(userInfo: userInfo, categoryIdentifier: content.categoryIdentifier) {
            Self.logger.notice("Notification tap routed: \(String(describing: route), privacy: .public)")
            NotificationTapRouter.shared.park(route, deliveredAt: response.notification.date)
        } else {
            Self.logger.info("Notification tap carried no route (category: \(content.categoryIdentifier, privacy: .public))")
        }

        completionHandler()
    }
}

// MARK: - Notification Names

extension Notification.Name {
    /// Posted when APNs token is received
    static let apnsTokenReceived = Notification.Name("apnsTokenReceived")
    
    /// Posted when mailbox update notification is received
    static let mailboxUpdateReceived = Notification.Name("mailboxUpdateReceived")
    
    /// Posted when user taps exit check-in notification
    static let exitCheckInReceived = Notification.Name("exitCheckInReceived")
}
// MARK: - UIApplication.State Extension

extension UIApplication.State {
    var description: String {
        switch self {
        case .active: return "active (foreground)"
        case .inactive: return "inactive (transitioning)"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }
}

