import AppKit
import Carbon.HIToolbox
import Darwin
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSPopoverDelegate, NSWindowDelegate {
    private var scene: SceneController?
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private let pinState = PanelPinState()
    private let fallbackTitleInset: CGFloat = 20
    private var fallbackPanel: NSPanel?
    private var fallbackController: NSHostingController<PopoverView>?
    private let quitMenu = NSMenu()
    private var signalSources: [DispatchSourceSignal] = []
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var terminating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let scene = SceneController()
        self.scene = scene
        installSignals()
        installHotKey()
        installStatusItem(icon: scene.art.statusIcon())
        installPopover(scene: scene)
        scene.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, !self.terminating, !self.isStatusItemClearlyVisible() else { return }
            self.showFallbackPanel()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showControlPanel()
        return true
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
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
        hotKeyRef = nil
        hotKeyHandler = nil
        signalSources.forEach { $0.cancel() }
        signalSources.removeAll()
    }

    private func installHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { delegate.toggleControlPanel() }
            return noErr
        }, 1, &eventType, selfPointer, &hotKeyHandler)
        guard status == noErr else { return }
        let hotKeyID = EventHotKeyID(signature: OSType(0x504E5054), id: 1) // "PNPT"
        RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey),
                            hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    private func toggleControlPanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else if fallbackPanel?.isVisible == true {
            fallbackPanel?.orderOut(nil)
            scene?.popoverChanged(isOpen: false)
        } else {
            showControlPanel()
        }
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

    private func installStatusItem(icon: NSImage) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = status
        status.button?.image = icon
        status.button?.toolTip = "PinePoints"
        status.button?.setAccessibilityLabel("PinePoints 指针")
        status.button?.target = self
        status.button?.action = #selector(statusPressed(_:))
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        quitMenu.delegate = self
        quitMenu.addItem(makeQuitItem())
        let applicationMenu = NSMenu(title: "PinePoints")
        applicationMenu.addItem(makeQuitItem())
        let applicationItem = NSMenuItem()
        applicationItem.submenu = applicationMenu
        let menuBar = NSMenu()
        menuBar.addItem(applicationItem)
        NSApp.mainMenu = menuBar
    }

    private func makeQuitItem() -> NSMenuItem {
        let item = NSMenuItem(title: "退出并恢复指针", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.target = NSApp
        return item
    }

    private func makeHostingController(scene: SceneController) -> NSHostingController<PopoverView> {
        let content = PopoverView(preferences: scene.preferences, pinState: pinState, onChange: { [weak scene] in
            scene?.preferencesChanged()
        }, onPinChange: { [weak self] pinned in
            self?.popover.behavior = pinned ? .applicationDefined : .transient
        }, onTextHover: { [weak scene] inside in
            scene?.demoTextTracking(inside)
        }, onPreview: { [weak scene] in
            scene?.triggerPreview()
        }, onSelectPack: { [weak scene] id in
            scene?.selectSpritePack(id)
        }, onReloadPacks: { [weak self, weak scene] in
            scene?.reloadSpritePacks()
            DispatchQueue.main.async { [weak self] in self?.resizeControlPanels() }
        }, onOpenPacksFolder: { [weak scene] in
            scene?.openLocalSpritePacksFolder()
        }, onQuit: {
            NSApp.terminate(nil)
        })
        return NSHostingController(rootView: content)
    }

    private func resizeControlPanels() {
        if let view = popover.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            popover.contentSize = NSSize(width: 336, height: view.fittingSize.height)
        }
        if let panel = fallbackPanel, let view = fallbackController?.view {
            view.layoutSubtreeIfNeeded()
            let oldFrame = panel.frame
            panel.setContentSize(NSSize(width: 336, height: view.fittingSize.height + fallbackTitleInset))
            var y = oldFrame.maxY - panel.frame.height
            if let visible = panel.screen?.visibleFrame {
                y = max(visible.minY, min(y, visible.maxY - panel.frame.height))
            }
            panel.setFrameOrigin(NSPoint(x: oldFrame.minX, y: y))
        }
    }

    private func installPopover(scene: SceneController) {
        let controller = makeHostingController(scene: scene)
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 336, height: controller.view.fittingSize.height)
        popover.behavior = .transient
        popover.delegate = self
        scene.popoverFrame = { [weak self] in
            guard let self else { return nil }
            if self.popover.isShown {
                return self.popover.contentViewController?.view.window?.frame
            }
            if self.fallbackPanel?.isVisible == true {
                return self.fallbackPanel?.frame
            }
            return nil
        }
    }

    private func isStatusItemClearlyVisible() -> Bool {
        guard let window = statusItem?.button?.window,
              window.occlusionState.contains(.visible),
              window.frame.width >= 10,
              let screen = window.screen,
              screen.frame.intersects(window.frame) else { return false }
        if let rightArea = screen.auxiliaryTopRightArea, rightArea.width > 0 {
            return rightArea.intersects(window.frame)
        }
        return true
    }

    private func showControlPanel() {
        if isStatusItemClearlyVisible(), let button = statusItem?.button {
            fallbackPanel?.orderOut(nil)
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        } else {
            showFallbackPanel()
        }
    }

    private func showFallbackPanel() {
        guard let scene else { return }
        popover.performClose(nil)
        let panel: NSPanel
        if let existing = fallbackPanel {
            panel = existing
        } else {
            let controller = makeHostingController(scene: scene)
            fallbackController = controller
            let contentSize = NSSize(width: 336, height: controller.view.fittingSize.height)
            let panelSize = NSSize(width: contentSize.width, height: contentSize.height + fallbackTitleInset)
            let created = NSPanel(
                contentRect: NSRect(origin: .zero, size: panelSize),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.isMovableByWindowBackground = true
            created.isFloatingPanel = true
            created.level = .floating
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            created.isReleasedWhenClosed = false
            created.backgroundColor = .clear
            created.isOpaque = false
            created.delegate = self
            created.standardWindowButton(.miniaturizeButton)?.isHidden = true
            created.standardWindowButton(.zoomButton)?.isHidden = true

            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: panelSize))
            effect.material = .popover
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.autoresizingMask = [.width, .height]
            controller.view.frame = NSRect(origin: .zero, size: contentSize)
            controller.view.autoresizingMask = [.width, .height]
            effect.addSubview(controller.view)
            created.contentView = effect
            fallbackPanel = created
            panel = created
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            let origin = NSPoint(x: visible.maxX - panel.frame.width - 16,
                                 y: max(visible.minY, visible.maxY - panel.frame.height - 12))
            panel.setFrameOrigin(origin)
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        scene.popoverChanged(isOpen: true)
    }

    @objc private func statusPressed(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            fallbackPanel?.orderOut(nil)
            quitMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
        } else if popover.isShown {
            popover.performClose(nil)
        } else if fallbackPanel?.isVisible == true {
            fallbackPanel?.orderOut(nil)
            scene?.popoverChanged(isOpen: false)
        } else {
            fallbackPanel?.orderOut(nil)
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSPanel) === fallbackPanel {
            scene?.popoverChanged(isOpen: false)
        }
    }

    func popoverDidShow(_ notification: Notification) {
        statusItem?.button?.highlight(true)
        scene?.popoverChanged(isOpen: true)
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem?.button?.highlight(false)
        scene?.popoverChanged(isOpen: false)
    }

    func menuWillOpen(_ menu: NSMenu) { scene?.menuTracking(true) }
    func menuDidClose(_ menu: NSMenu) { scene?.menuTracking(false) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.accessory)
app.delegate = delegate
withExtendedLifetime(delegate) { app.run() }
