import AppKit
import SwiftUI
import CodexIslandCore

@main
struct CodexIslandMain {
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
    private var store: IslandStore!
    private var notchController: NotchController?
    private var settingsWindow: NSWindow?
    private var hotKey: GlobalHotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        store = IslandStore()
        store.openSettingsHandler = { [weak self] in
            self?.openSettings()
        }
        store.quitHandler = { [weak self] in
            self?.quit()
        }
        store.restartHandler = { [weak self] in
            self?.restart()
        }
        notchController = NotchController(store: store)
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
        key.registerControlD { [weak self] in
            self?.notchController?.toggleVisibility()
        }
        hotKey = key
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "circle.hexagongrid.fill",
                accessibilityDescription: "Codex Island"
            )
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Refresh", action: #selector(refresh), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Expand Island", action: #selector(expandIsland), keyEquivalent: "e"))
        let toggle = NSMenuItem(
            title: "Show / Hide Island (⌃D)",
            action: #selector(toggleIsland),
            keyEquivalent: "d"
        )
        toggle.keyEquivalentModifierMask = [.control]
        menu.addItem(toggle)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Codex Island", action: #selector(quit), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func refresh() {
        store.refreshNow()
    }

    @objc private func expandIsland() {
        notchController?.expand()
    }

    @objc private func toggleIsland() {
        notchController?.toggleVisibility()
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(store: store)
            let hosting = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Codex Island Settings"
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
