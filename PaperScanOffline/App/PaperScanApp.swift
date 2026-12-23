import SwiftUI

@main
struct PaperScanApp: App {
    @StateObject private var store = DocumentStore()
    @AppStorage(SettingsKey.appearance) private var appearance: AppAppearance = .system

    init() {
        // Ảnh tạm của phiên chụp trước (nếu app bị tắt giữa chừng) được dọn khi khởi động.
        CaptureProcessor.cleanStagingDirectory()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(appearance.colorScheme)
        }
    }
}
