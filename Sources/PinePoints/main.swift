import AppKit
import Darwin

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var scene: SceneController?
    private var statusItem: NSStatusItem?
    private var signalSources: [DispatchSourceSignal] = []
    private let statusLine = NSMenuItem()
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let scene = SceneController()
        self.scene = scene
        installSignals()
        installMenu(icon: scene.art.statusIcon())
        scene.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        terminating = true
        guard scene?.stop() == false else { return .terminateNow }
        Task { @MainActor [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(50))
                if self?.scene?.stop() != false { break }
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        scene?.stop()
        signalSources.forEach { $0.cancel() }
        signalSources.removeAll()
    }

    private func installSignals() {
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private enum Command: Int {
        case enabled = 1, hideCursor, trail, snow
        case sizeSmall = 10, sizeStandard, sizeLarge
        case appearanceSystem = 20, appearanceDay, appearanceNight
    }

    private func installMenu(icon: NSImage) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = status
        status.button?.image = icon
        status.button?.toolTip = "PinePoints"
        status.button?.setAccessibilityLabel("PinePoints 圣诞树指针")

        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(item("启用圣诞树指针", tag: Command.enabled.rawValue))
        menu.addItem(item("隐藏系统默认箭头", tag: Command.hideCursor.rawValue))
        menu.addItem(item("雪花与星光拖尾", tag: Command.trail.rawValue))
        menu.addItem(item("Dock 顶边积雪", tag: Command.snow.rawValue))

        let size = NSMenuItem(title: "指针大小", action: nil, keyEquivalent: "")
        size.submenu = submenu(PointerSize.allCases.map { ($0.title, Command.sizeSmall.rawValue + $0.rawValue) })
        menu.addItem(size)
        let appearance = NSMenuItem(title: "灯光外观", action: nil, keyEquivalent: "")
        appearance.submenu = submenu(AppearanceMode.allCases.map { ($0.title, Command.appearanceSystem.rawValue + $0.rawValue) })
        menu.addItem(appearance)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出并恢复系统指针", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        status.menu = menu
        updateMenu()
    }

    private func submenu(_ entries: [(String, Int)]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, tag) in entries { menu.addItem(item(title, tag: tag)) }
        return menu
    }

    private func item(_ title: String, tag: Int) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: #selector(changePreference(_:)), keyEquivalent: "")
        menuItem.target = self
        menuItem.tag = tag
        return menuItem
    }

    @objc private func changePreference(_ item: NSMenuItem) {
        guard let scene, let command = Command(rawValue: item.tag) else { return }
        let settings = scene.preferences
        switch command {
        case .enabled: settings.enabled.toggle()
        case .hideCursor: settings.hidesCursor.toggle()
        case .trail: settings.trail.toggle()
        case .snow: settings.snow.toggle()
        case .sizeSmall, .sizeStandard, .sizeLarge:
            if let size = PointerSize(rawValue: item.tag - Command.sizeSmall.rawValue) { settings.size = size }
        case .appearanceSystem, .appearanceDay, .appearanceNight:
            if let appearance = AppearanceMode(rawValue: item.tag - Command.appearanceSystem.rawValue) {
                settings.appearance = appearance
            }
        }
        scene.preferencesChanged()
        updateMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        scene?.menuTracking(true)
        updateMenu()
    }

    func menuDidClose(_ menu: NSMenu) {
        scene?.menuTracking(false)
    }

    private func updateMenu() {
        guard let scene, let menu = statusItem?.menu else { return }
        let settings = scene.preferences
        statusLine.title = scene.status
        for (command, enabled) in [(Command.enabled, settings.enabled), (.hideCursor, settings.hidesCursor),
                                   (.trail, settings.trail), (.snow, settings.snow)] {
            menu.item(withTag: command.rawValue)?.state = enabled ? .on : .off
        }
        for item in menu.items {
            for entry in item.submenu?.items ?? [] {
                switch Command(rawValue: entry.tag) {
                case .sizeSmall, .sizeStandard, .sizeLarge:
                    entry.state = entry.tag == Command.sizeSmall.rawValue + settings.size.rawValue ? .on : .off
                case .appearanceSystem, .appearanceDay, .appearanceNight:
                    entry.state = entry.tag == Command.appearanceSystem.rawValue + settings.appearance.rawValue ? .on : .off
                default:
                    break
                }
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
withExtendedLifetime(delegate) { app.run() }
