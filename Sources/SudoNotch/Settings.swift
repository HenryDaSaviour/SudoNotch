import SwiftUI
import Combine

enum Corner: String, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
}

/// UserDefaults-backed property that also fires `objectWillChange` on the owning ObservableObject.
@propertyWrapper
struct Pref<Value> {
    let key: String
    let defaultValue: Value

    init(_ key: String, _ defaultValue: Value) {
        self.key = key
        self.defaultValue = defaultValue
    }

    @available(*, unavailable, message: "Only usable inside ObservableObject classes")
    var wrappedValue: Value {
        get { fatalError() }
        set { fatalError() }
    }

    static subscript<Instance: ObservableObject>(
        _enclosingInstance instance: Instance,
        wrapped wrappedKeyPath: ReferenceWritableKeyPath<Instance, Value>,
        storage storageKeyPath: ReferenceWritableKeyPath<Instance, Pref>
    ) -> Value where Instance.ObjectWillChangePublisher == ObservableObjectPublisher {
        get {
            let s = instance[keyPath: storageKeyPath]
            return (UserDefaults.standard.object(forKey: s.key) as? Value) ?? s.defaultValue
        }
        set {
            instance.objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: instance[keyPath: storageKeyPath].key)
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    /// On Macs with a real notch the notch stays on, and only the bottom two corners are drawn.
    static var hasHardwareNotch: Bool { NSScreen.screens.contains { $0.safeAreaInsets.top > 0 } }

    private init() {
        // The notch and the rounded corners can't both be off (an older saved setting could have been)
        if (!notchEnabled && !cornersEnabled) || (Self.hasHardwareNotch && !notchEnabled) { notchEnabled = true }
    }

    // Notch
    @Pref("notchEnabled", true) var notchEnabled: Bool
    /// macOS only lists an app in the Force Quit window if it also has a Dock icon (agent apps are left out of both), so this is opt-in.
    @Pref("showInDock", false) var showInDock: Bool
    /// How the menu opens from the top-right corner when the notch is off: "genie" (warps out of the corner) or "slide".
    @Pref("cornerStyle", "genie") var cornerStyleRaw: String
    var cornerStyle: CornerStyle { CornerStyle(rawValue: cornerStyleRaw) ?? .genie }
    @Pref("notchWidth", 190.0) var notchWidth: Double
    @Pref("notchHeight", 32.0) var notchHeight: Double
    @Pref("matchMenuBar", true) var matchMenuBar: Bool
    @Pref("hoverToOpen", true) var hoverToOpen: Bool
    @Pref("hoverDelay", 0.12) var hoverDelay: Double
    @Pref("hideInFullscreen", true) var hideInFullscreen: Bool
    @Pref("showOnLockScreen", true) var showOnLockScreen: Bool
    @Pref("hideFromSharing", false) var hideFromSharing: Bool
    @Pref("showMusicActivity", true) var showMusicActivity: Bool
    @Pref("batteryAlerts", true) var batteryAlerts: Bool
    @Pref("bluetoothAlerts", true) var bluetoothAlerts: Bool
    @Pref("hudEnabled", true) var hudEnabled: Bool
    @Pref("lastTab", "music") var lastTab: String
    @Pref("checkForUpdates", true) var checkForUpdates: Bool

    // Corners
    @Pref("cornersEnabled", true) var cornersEnabled: Bool
    @Pref("cornerRadius", 12.0) var cornerRadius: Double
    /// The rounded corners cut off the cursor (it slips underneath them) instead of the cursor drawing on top.
    @Pref("cursorUnderCorners", true) var cursorUnderCorners: Bool
    /// ...except in the top-right corner when it is what opens the menu (notch switched off).
    @Pref("menuCornerShowsCursor", true) var menuCornerShowsCursor: Bool
    @Pref("accentHex", "#0A84FF") var accentHex: String


    var accentColor: NSColor { NSColor(hex: accentHex) ?? .systemBlue }
    var accentBinding: Binding<Color> {
        Binding(
            get: { Color(nsColor: self.accentColor) },
            set: { self.accentHex = NSColor($0).hexString }
        )
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

enum CornerStyle: String { case genie, slide }
