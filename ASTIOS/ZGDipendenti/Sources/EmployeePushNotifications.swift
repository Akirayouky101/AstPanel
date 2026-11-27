import FirebaseCore
import FirebaseMessaging
import UIKit
import UserNotifications

extension Notification.Name {
    static let employeeFirebaseToken = Notification.Name("employeeFirebaseToken")
    static let employeeAPNsReady = Notification.Name("employeeAPNsReady")
    static let employeePushAction = Notification.Name("employeePushAction")
    static let employeePushRegistrationError = Notification.Name("employeePushRegistrationError")
}

@MainActor
final class EmployeePushCenter {
    static let shared = EmployeePushCenter()
    var validateClockPush: (([AnyHashable: Any]) async -> Bool)?
    private var pendingAction: [AnyHashable: Any]?

    func receiveAction(_ info: [AnyHashable: Any]) {
        pendingAction = info
        NotificationCenter.default.post(name: .employeePushAction, object: info)
    }

    func consumePendingAction() -> [AnyHashable: Any]? {
        defer { pendingAction = nil }
        return pendingAction
    }

    private let snoozeActionID = "CLOCK_REMINDER_SNOOZE"
    private let muteActionID = "CLOCK_REMINDER_MUTE"
    private let clockCategoryID = "CLOCK_REMINDER"

    var isConfigured: Bool { FirebaseApp.app() != nil }
    var hasAPNsToken: Bool { isConfigured && Messaging.messaging().apnsToken != nil }

    func requestAuthorization() async throws -> Bool {
        guard isConfigured else {
            throw EmployeeServiceError.requestFailed(
                "Firebase iOS non configurato. Aggiungi GoogleService-Info.plist in Sources e rigenera il progetto."
            )
        }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let granted: Bool
        if settings.authorizationStatus == .notDetermined {
            granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } else {
            granted = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
                || settings.authorizationStatus == .ephemeral
        }
        guard granted else { return false }
        UIApplication.shared.registerForRemoteNotifications()
        return true
    }

    func registrationToken() async throws -> String {
        guard isConfigured else {
            throw EmployeeServiceError.requestFailed("Firebase iOS non configurato.")
        }
        guard hasAPNsToken else {
            throw EmployeeServiceError.requestFailed("Registrazione Apple APNs non ancora completata.")
        }
        return try await withCheckedThrowingContinuation { continuation in
            Messaging.messaging().token { token, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let token, !token.isEmpty {
                    continuation.resume(returning: token)
                } else {
                    continuation.resume(throwing: EmployeeServiceError.requestFailed(
                        "Token notifiche non disponibile. Riprova tra poco."
                    ))
                }
            }
        }
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func configureNotificationCategories() {
        let snooze = UNNotificationAction(
            identifier: snoozeActionID,
            title: "Rimanda 15 min",
            options: []
        )
        let mute = UNNotificationAction(
            identifier: muteActionID,
            title: "Disattiva oggi",
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: clockCategoryID,
            actions: [snooze, mute],
            intentIdentifiers: [],
            options: []
        )
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    func actionName(for response: UNNotificationResponse) -> String? {
        switch response.actionIdentifier {
        case snoozeActionID: "snooze"
        case muteActionID: "mute_today"
        default: nil
        }
    }
}

final class EmployeeApplicationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        guard Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil else {
            return true
        }
        FirebaseApp.configure()
        UNUserNotificationCenter.current().delegate = self
        EmployeePushCenter.shared.configureNotificationCategories()
        Messaging.messaging().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Messaging.messaging().apnsToken = deviceToken
        NotificationCenter.default.post(name: .employeeAPNsReady, object: nil)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NotificationCenter.default.post(name: .employeePushRegistrationError, object: error)
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, !fcmToken.isEmpty else { return }
        NotificationCenter.default.post(name: .employeeFirebaseToken, object: fcmToken)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let payload = notification.request.content.userInfo
        if payload["type"] as? String == "clock_reminder" {
            Task { @MainActor in
                let valid: Bool
                if let validate = EmployeePushCenter.shared.validateClockPush {
                    valid = await validate(payload)
                } else {
                    valid = false
                }
                completionHandler(valid ? [.banner, .sound, .badge] : [])
            }
            return
        }
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info: [AnyHashable: Any] = [
            "action": EmployeePushCenter.shared.actionName(for: response) ?? "",
            "payload": response.notification.request.content.userInfo
        ]
        EmployeePushCenter.shared.receiveAction(info)
        completionHandler()
    }
}
