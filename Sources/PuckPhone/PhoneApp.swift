import SwiftUI

@main
struct PhoneApp: App {
    @StateObject private var model = PhoneModel()

    var body: some Scene {
        WindowGroup {
            PhoneRootView()
                .environmentObject(model)
                .tint(PhoneBrand.purple)
                .preferredColorScheme(model.settings.appearance == .system ? nil : model.interfaceScheme)
        }
    }
}
