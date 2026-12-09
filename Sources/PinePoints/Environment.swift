import AppKit
import CoreGraphics
import PineCore
import Combine

extension VisualStyle {
    var title: String {
        switch self {
        case .glass: "2.5D 玻璃"
        case .pixel: "8-bit 像素"
        }
    }
}

enum AppearanceMode: Int, CaseIterable {
    case system, day, night

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .day: "白天"
        case .night: "夜间"
        }
    }
}

enum PointerSize: Int, CaseIterable {
    case small, standard, large

    var title: String {
        switch self {
        case .small: "小"
        case .standard: "标准"
        case .large: "大"
        }
    }

    var scale: Double {
        switch self {
        case .small: 0.78
        case .standard: 1
        case .large: 1.30
        }
    }
}

@MainActor
final class Preferences: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: "treeEnabled") } }
    @Published var hidesCursor: Bool { didSet { defaults.set(hidesCursor, forKey: "hideSystemCursor") } }
    @Published var trail: Bool { didSet { defaults.set(trail, forKey: "showTrail") } }
    @Published var snow: Bool { didSet { defaults.set(snow, forKey: "dockSnow") } }
    @Published var size: PointerSize { didSet { defaults.set(size.rawValue, forKey: "pointerSize") } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearanceMode") } }
    @Published var visualStyle: VisualStyle { didSet { defaults.set(visualStyle.rawValue, forKey: "visualStyle") } }
    @Published var selectedPackID: String { didSet { defaults.set(selectedPackID, forKey: "selectedSpritePack") } }
    @Published var availablePacks: [InstalledSpritePack] = []

    @Published var textInputStyle: TextInputStyle {
        didSet { defaults.set(textInputStyle.rawValue, forKey: "textInputStyle") }
    }
    @Published var shakeLocateStyle: ShakeLocateStyle {
        didSet { defaults.set(shakeLocateStyle.rawValue, forKey: "shakeLocateStyle") }
    }
    @Published var status = "正在启动"
    @Published var demoText = ""

    init() {
        defaults.register(defaults: [
            "treeEnabled": true,
            "hideSystemCursor": true,
            "showTrail": true,
            "dockSnow": true,
            "pointerSize": PointerSize.standard.rawValue,
            "appearanceMode": AppearanceMode.system.rawValue,
            "visualStyle": VisualStyle.glass.rawValue,
            "selectedSpritePack": SpritePackManifest.builtInTreeID,
            "textInputStyle": TextInputStyle.candle.rawValue,
            "shakeLocateStyle": ShakeLocateStyle.snowGlobe.rawValue,
        ])
        enabled = defaults.bool(forKey: "treeEnabled")
        hidesCursor = defaults.bool(forKey: "hideSystemCursor")
        trail = defaults.bool(forKey: "showTrail")
        snow = defaults.bool(forKey: "dockSnow")
        size = PointerSize(rawValue: defaults.integer(forKey: "pointerSize")) ?? .standard
        appearance = AppearanceMode(rawValue: defaults.integer(forKey: "appearanceMode")) ?? .system
        visualStyle = VisualStyle(rawValue: defaults.string(forKey: "visualStyle") ?? "") ?? .glass
        selectedPackID = defaults.string(forKey: "selectedSpritePack") ?? SpritePackManifest.builtInTreeID
        textInputStyle = TextInputStyle(rawValue: defaults.string(forKey: "textInputStyle") ?? "") ?? .candle
        shakeLocateStyle = ShakeLocateStyle(rawValue: defaults.string(forKey: "shakeLocateStyle") ?? "") ?? .snowGlobe
    }

    var isNight: Bool {
        switch appearance {
        case .day: false
        case .night: true
        case .system: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
    }
}

struct QuietReasons: OptionSet, Sendable {
    let rawValue: Int

    static let lowPower = QuietReasons(rawValue: 1 << 0)
    static let reducedMotion = QuietReasons(rawValue: 1 << 1)
    static let fullScreen = QuietReasons(rawValue: 1 << 2)

    var description: String {
        var reasons: [String] = []
        if contains(.fullScreen) { reasons.append("全屏") }
        if contains(.lowPower) { reasons.append("低电量模式") }
        if contains(.reducedMotion) { reasons.append("减弱动态效果") }
        return reasons.joined(separator: "、")
    }
}

@MainActor
enum FullScreenDetector {
    static func hasFrontmostFullScreenWindow() -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != "com.apple.finder",
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]] else { return false }
        let options = NSApp.currentSystemPresentationOptions
        let tolerance = options.contains(.hideMenuBar) || options.contains(.autoHideMenuBar) ? 6.0 : 2.0
        let frames = NSScreen.screens.map { screen in
            // Quartz starts at the primary display's top-left. AppKit starts at its bottom-left.
            CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY,
                   width: screen.frame.width, height: screen.frame.height)
        }
        return windows.contains { window in
            guard (window[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier,
                  (window[kCGWindowLayer as String] as? Int) == 0,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary) else { return false }
            return frames.contains { bounds.insetBy(dx: -tolerance, dy: -tolerance).contains($0) }
        }
    }
}
