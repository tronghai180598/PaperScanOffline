import SwiftUI

/// Khóa UserDefaults. Chỉ lưu tùy chọn giao diện/thao tác, không bao giờ lưu dữ liệu cá nhân.
enum SettingsKey {
    static let appearance = "settings.appearance"
    static let defaultFilter = "settings.defaultFilter"
    static let autoCapture = "settings.autoCapture"
    static let defaultPageSize = "settings.defaultPageSize"
    static let exportQuality = "settings.exportQuality"
    static let includeInDeviceBackup = "settings.includeInDeviceBackup"
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Theo hệ thống"
        case .light: return "Sáng"
        case .dark: return "Tối"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Truy cập tùy chọn từ code không phải View.
enum AppSettings {
    private static var defaults: UserDefaults { .standard }

    static var defaultFilter: FilterMode {
        FilterMode(rawValue: defaults.string(forKey: SettingsKey.defaultFilter) ?? "") ?? .enhanced
    }

    static var autoCaptureEnabled: Bool {
        get { defaults.object(forKey: SettingsKey.autoCapture) as? Bool ?? true }
        set { defaults.set(newValue, forKey: SettingsKey.autoCapture) }
    }

    static var includeInDeviceBackup: Bool {
        defaults.object(forKey: SettingsKey.includeInDeviceBackup) as? Bool ?? false
    }
}
