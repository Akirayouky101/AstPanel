import SwiftUI
import UIKit

@main
struct ZGDipendentiApp: App {
    @UIApplicationDelegateAdaptor(EmployeeApplicationDelegate.self) private var appDelegate
    @StateObject private var store = EmployeeAppStore()
    @State private var showingIntro = true
    @State private var introContentOpacity = 0.0

    var body: some Scene {
        WindowGroup {
            ZStack {
                EmployeeRootView()
                    .opacity(showingIntro ? introContentOpacity : 1)
                    .allowsHitTesting(!showingIntro)
                    .accessibilityHidden(showingIntro)
                if showingIntro {
                    EmployeeIntroView(onFinish: { showingIntro = false }, onContentReveal: { introContentOpacity = $0 })
                        .zIndex(1)
                }
            }
                .environmentObject(store)
                .preferredColorScheme(.light)
                .tint(EmployeePalette.accent)
                .task {
                    EmployeePushCenter.shared.validateClockPush = { payload in
                        await store.validateClockPush(payload)
                    }
                    await store.restoreSession()
                    if let pending = EmployeePushCenter.shared.consumePendingAction() {
                        await store.handlePushAction(pending)
                    }
                }
                .task(id: "\(store.profile?.id ?? "signed-out")-\(store.profile?.firstLogin == true)") {
                    guard store.profile != nil, store.profile?.firstLogin != true else { return }
                    await store.requestPushNotifications()
                }
                .onReceive(NotificationCenter.default.publisher(for: .employeeFirebaseToken)) { event in
                    guard let token = event.object as? String else { return }
                    Task { await store.registerPushToken(token) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .employeeAPNsReady)) { _ in
                    Task { await store.completePushRegistration() }
                }
                .onReceive(NotificationCenter.default.publisher(for: .employeePushAction)) { _ in
                    guard let payload = EmployeePushCenter.shared.consumePendingAction() else { return }
                    Task { await store.handlePushAction(payload) }
                }
                .onReceive(NotificationCenter.default.publisher(for: .employeePushRegistrationError)) { event in
                    let error = event.object as? Error
                    store.setPushRegistrationMessage(
                        error?.localizedDescription ?? "Impossibile registrare il dispositivo per le notifiche."
                    )
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                    Task {
                        await store.loadHome()
                        await store.requestPushNotifications()
                    }
                }
        }
    }
}