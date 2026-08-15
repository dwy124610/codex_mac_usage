import AppKit
import SwiftUI
import CodexUsageCore

@main
struct CodexUsageMain {
    static func main() {
        // Second instance: exit silently. Never activate — that steals focus when a
        // LaunchAgent/login-item double-start races the already-running accessory app.
        guard let instanceLock = SingleInstanceGuard.acquire() else {
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(instanceLock) {
            app.run()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var store: UsageStore!
    private var notchController: UsagePanelController?
    private var settingsWindow: NSWindow?
    private var hotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        store = UsageStore()
        store.openSettingsHandler = { [weak self] in
            self?.openSettings()
        }
        store.quitHandler = { [weak self] in
            self?.quit()
        }
        store.restartHandler = { [weak self] in
            self?.restart()
        }
        notchController = UsagePanelController(store: store)
        setupStatusItem()
        store.start()
        notchController?.showCompact()
        registerHotKey()
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey?.unregister()
    }

    private func registerHotKey() {
        let key = GlobalHotKey()
        key.registerCommandD { [weak self] in
            self?.notchController?.summonOrSendBack()
        }
        hotKey = key
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "circle.hexagongrid.fill",
                accessibilityDescription: "Codex Usage"
            )
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Refresh", action: #selector(refresh), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Expand Panel", action: #selector(expandUsage), keyEquivalent: "e"))
        let toggle = NSMenuItem(
            title: "Bring to Front / Send to Back (⌘D)",
            action: #selector(summonUsage),
            keyEquivalent: "d"
        )
        toggle.keyEquivalentModifierMask = [.command]
        menu.addItem(toggle)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Codex Usage", action: #selector(quit), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func refresh() {
        store.refreshNow()
    }

    @objc private func expandUsage() {
        notchController?.expand()
    }

    @objc private func summonUsage() {
        notchController?.summonOrSendBack()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(store: store)
            let hosting = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Codex Usage Settings"
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 480, height: 340))
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// Relaunch after a short delay so the single-instance lock can release first.
    @objc private func restart() {
        let appPath = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "sleep 0.6; open \"\(appPath)\"",
        ]
        try? process.run()
        NSApp.terminate(nil)
    }
}
