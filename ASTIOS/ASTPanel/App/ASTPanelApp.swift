import SwiftUI

@main
struct ASTPanelApp: App {
    var body: some Scene {
        WindowGroup {
            WebAppContainerView()
                .environment(\.locale, Locale(identifier: "it_IT"))
                .preferredColorScheme(.light)
        }
    }
}
