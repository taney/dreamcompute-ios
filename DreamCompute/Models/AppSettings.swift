import Foundation

enum AppearancePreference: String, CaseIterable, Identifiable, Codable {
    case auto
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

enum DisplayZoomPreference: String, CaseIterable, Identifiable, Codable {
    case small
    case normal
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "Small"
        case .normal: return "Normal"
        case .large: return "Large"
        }
    }
}

enum VNCScaleMode: String, CaseIterable, Identifiable, Codable {
    case fit
    case fill
    case native

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: return "Fit"
        case .fill: return "Fill"
        case .native: return "1:1"
        }
    }
}

enum PointerMode: String, CaseIterable, Identifiable, Codable {
    case touch
    case trackpad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .touch: return "Touch"
        case .trackpad: return "Trackpad"
        }
    }
}

struct AppSettings: Equatable {
    var appearance: AppearancePreference
    var displayZoom: DisplayZoomPreference
    var trackpadSensitivity: Double
    var defaultScale: VNCScaleMode
    var pointerMode: PointerMode
    var sshAutoReconnect: Bool

    static let `default` = AppSettings(
        appearance: .auto,
        displayZoom: .normal,
        trackpadSensitivity: 1.15,
        defaultScale: .fit,
        pointerMode: .touch,
        sshAutoReconnect: true
    )

    private enum Key {
        static let appearance = "dc.appearance"
        static let zoom = "dc.displayZoom"
        static let sensitivity = "dc.trackpadSensitivity"
        static let scale = "dc.defaultScale"
        static let pointer = "dc.pointerMode"
        static let sshAutoReconnect = "dc.sshAutoReconnect"
    }

    static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        var settings = AppSettings.default
        if let raw = defaults.string(forKey: Key.appearance),
           let value = AppearancePreference(rawValue: raw) {
            settings.appearance = value
        }
        if let raw = defaults.string(forKey: Key.zoom),
           let value = DisplayZoomPreference(rawValue: raw) {
            settings.displayZoom = value
        }
        if defaults.object(forKey: Key.sensitivity) != nil {
            settings.trackpadSensitivity = defaults.double(forKey: Key.sensitivity)
        }
        if let raw = defaults.string(forKey: Key.scale),
           let value = VNCScaleMode(rawValue: raw) {
            settings.defaultScale = value
        }
        if let raw = defaults.string(forKey: Key.pointer),
           let value = PointerMode(rawValue: raw) {
            settings.pointerMode = value
        }
        if defaults.object(forKey: Key.sshAutoReconnect) != nil {
            settings.sshAutoReconnect = defaults.bool(forKey: Key.sshAutoReconnect)
        }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(appearance.rawValue, forKey: Key.appearance)
        defaults.set(displayZoom.rawValue, forKey: Key.zoom)
        defaults.set(trackpadSensitivity, forKey: Key.sensitivity)
        defaults.set(defaultScale.rawValue, forKey: Key.scale)
        defaults.set(pointerMode.rawValue, forKey: Key.pointer)
        defaults.set(sshAutoReconnect, forKey: Key.sshAutoReconnect)
    }
}
