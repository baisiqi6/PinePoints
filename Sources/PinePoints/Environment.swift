import AppKit
import CoreGraphics
import PineCore

enum AppearanceMode: Int, CaseIterable {
    case system, day, night

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .day: "始终白天"
        case .night: "始终夜间亮灯"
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
final class Preferences {
    private let defaults = UserDefaults.standard

    var enabled: Bool { didSet { defaults.set(enabled, forKey: "treeEnabled") } }
    var hidesCursor: Bool { didSet { defaults.set(hidesCursor, forKey: "hideSystemCursor") } }
    var trail: Bool { didSet { defaults.set(trail, forKey: "showTrail") } }
    var snow: Bool { didSet { defaults.set(snow, forKey: "dockSnow") } }
    var size: PointerSize { didSet { defaults.set(size.rawValue, forKey: "pointerSize") } }
    var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearanceMode") } }

    init() {
        defaults.register(defaults: [
            "treeEnabled": true,
            "hideSystemCursor": true,
            "showTrail": true,
            "dockSnow": true,
            "pointerSize": PointerSize.standard.rawValue,
            "appearanceMode": AppearanceMode.system.rawValue,
        ])
        enabled = defaults.bool(forKey: "treeEnabled")
        hidesCursor = defaults.bool(forKey: "hideSystemCursor")
        trail = defaults.bool(forKey: "showTrail")
        snow = defaults.bool(forKey: "dockSnow")
        size = PointerSize(rawValue: defaults.integer(forKey: "pointerSize")) ?? .standard
        appearance = AppearanceMode(rawValue: defaults.integer(forKey: "appearanceMode")) ?? .system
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
