import Foundation
import Combine
import CodexIslandCore

@MainActor
final class IslandStore: ObservableObject {
    @Published private(set) var snapshot: UnifiedSnapshot
    @Published private(set) var now: Date = Date()
    @Published private(set) var isCalibrating: Bool
    @Published var isExpanded: Bool = false
    @Published var isIslandVisible: Bool = true
    @Published var pollIntervalSeconds: Double
    @Published var historyPath: String
    @Published var codexHomePath: String
    @Published var cliPath: String
    @Published var launchAtLoginEnabled: Bool
    @Published var codexEnabled: Bool
    @Published var openCodeEnabled: Bool
    @Published var openCodeDBPath: String
    @Published var grokEnabled: Bool

    private let tokensCollector: TokensCollector
    private let coordinator: UsageCoordinator
    private let pollQueue = DispatchQueue(label: "codex.island.poll", qos: .utility)
    private var pollTimer: Timer?
    private var clockTimer: Timer?
    private let defaults = UserDefaults.standard
    private static let openCodeDefaultOffMigrationKey =
        "didDisableOpenCodeByDefaultV1"

    /// Wired by AppDelegate to present the settings window.
    var openSettingsHandler: (() -> Void)?
    /// Wired by AppDelegate to quit the app.
    var quitHandler: (() -> Void)?
    /// Wired by AppDelegate to relaunch the app.
    var restartHandler: (() -> Void)?

    /// Enabled sources in stable display order: Codex → OpenCode → Grok.
    var enabledSources: [UsageSource] {
        UsageSource.allCases.filter { isSourceEnabled($0) }
    }

    /// Overview table row count (Codex expands into model rows when available).
    var overviewRowCount: Int {
        enabledSources.reduce(0) { partial, source in
            if source == .codex,
               let models = snapshot.sources[.codex]?.modelBreakdowns,
               !models.isEmpty {
                return partial + models.count
            }
            return partial + 1
        }
    }

    func openSettings() {
        openSettingsHandler?()
    }

    func quitApp() {
        quitHandler?()
    }

    func restartApp() {
        restartHandler?()
    }

    init() {
        let tokens = TokensCollector(indexURL: TokensCollector.defaultIndexURL())
        tokensCollector = tokens
        isCalibrating = !tokens.loadedPersistentIndex

        let defaultsPaths = AppPaths.defaults()
        let hPath = defaults.string(forKey: "historyPath") ?? defaultsPaths.codexBarHistory.path
        let cPath = defaults.string(forKey: "codexHomePath") ?? defaultsPaths.codexHome.path
        let clPath = defaults.string(forKey: "cliPath") ?? defaultsPaths.codexBarCLI.path
        historyPath = hPath
        codexHomePath = cPath
        cliPath = clPath
        pollIntervalSeconds = defaults.object(forKey: "pollInterval") as? Double ?? 10
        launchAtLoginEnabled = LaunchAtLogin.isEnabled

        let cEnabled = defaults.object(forKey: "codexEnabled") as? Bool ?? true
        let openCodeStartup = OpenCodeDefaults.resolveStartup(
            storedValue: defaults.object(forKey: "openCodeEnabled") as? Bool,
            migrationCompleted: defaults.bool(
                forKey: Self.openCodeDefaultOffMigrationKey
            )
        )
        if openCodeStartup.requiresPersistence {
            defaults.set(false, forKey: "openCodeEnabled")
            defaults.set(true, forKey: Self.openCodeDefaultOffMigrationKey)
        }
        let ocEnabled = openCodeStartup.enabled
        // Default off: Grok needs credentials and would otherwise spam network on first launch.
        let resolvedGrok = defaults.object(forKey: "grokEnabled") as? Bool ?? false

        let ocPath = defaults.string(forKey: "openCodeDBPath") ?? ""
        codexEnabled = cEnabled
        openCodeEnabled = ocEnabled
        openCodeDBPath = ocPath
        grokEnabled = resolvedGrok

        let paths = AppPaths(
            codexBarHistory: URL(fileURLWithPath: hPath),
            codexHome: URL(fileURLWithPath: cPath),
            codexBarCLI: URL(fileURLWithPath: clPath)
        )
        let ocCollector = OpenCodeCollector()
        if ocEnabled {
            _ = ocCollector.openDatabase(userDefinedPath: ocPath.isEmpty ? nil : ocPath)
        }
        coordinator = UsageCoordinator(
            paths: paths,
            tokens: tokens,
            openCodeCollector: ocCollector,
            codexEnabled: cEnabled,
            openCodeEnabled: ocEnabled,
            grokEnabled: resolvedGrok
        )
        snapshot = .placeholder()
    }

    func start() {
        LaunchAtLogin.enableOnFirstLaunchIfNeeded()
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        refreshNow()
        restartPollTimer()
        restartClockTimer()
    }

    func isSourceEnabled(_ source: UsageSource) -> Bool {
        switch source {
        case .codex: codexEnabled
        case .opencode: openCodeEnabled
        case .grok: grokEnabled
        }
    }

    func setSourceEnabled(_ source: UsageSource, enabled: Bool) {
        switch source {
        case .codex: codexEnabled = enabled
        case .opencode: openCodeEnabled = enabled
        case .grok: grokEnabled = enabled
        }
        applySourceVisibility()
    }

    /// Hot-apply source visibility toggles (persist + collector + refresh).
    func applySourceVisibility() {
        defaults.set(codexEnabled, forKey: "codexEnabled")
        defaults.set(openCodeEnabled, forKey: "openCodeEnabled")
        defaults.set(grokEnabled, forKey: "grokEnabled")
        let path = openCodeEnabled ? (openCodeDBPath.isEmpty ? nil : openCodeDBPath) : nil
        Task {
            await coordinator.setCodexEnabled(codexEnabled)
            await coordinator.setOpenCodeEnabled(openCodeEnabled, databasePath: path)
            await coordinator.setGrokEnabled(grokEnabled)
            refreshNow()
        }
    }

    func applySettings() {
        defaults.set(historyPath, forKey: "historyPath")
        defaults.set(codexHomePath, forKey: "codexHomePath")
        defaults.set(cliPath, forKey: "cliPath")
        defaults.set(pollIntervalSeconds, forKey: "pollInterval")
        defaults.set(codexEnabled, forKey: "codexEnabled")
        defaults.set(openCodeEnabled, forKey: "openCodeEnabled")
        defaults.set(openCodeDBPath, forKey: "openCodeDBPath")
        defaults.set(grokEnabled, forKey: "grokEnabled")
        _ = LaunchAtLogin.setEnabled(launchAtLoginEnabled)
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        Task {
            let path = openCodeEnabled ? (openCodeDBPath.isEmpty ? nil : openCodeDBPath) : nil
            await coordinator.setCLIPath(cliPath)
            await coordinator.setCodexEnabled(codexEnabled)
            await coordinator.setOpenCodeEnabled(openCodeEnabled, databasePath: path)
            await coordinator.setGrokEnabled(grokEnabled)
        }
        restartPollTimer()
        refreshNow()
    }

    func refreshNow() {
        let calibrating = isCalibrating
        if calibrating {
            NSLog("codex_island_token_index_rebuild_started")
        }
        Task { [weak self] in
            guard let self else { return }
            let startedAt = Date()
            let snap = await self.coordinator.collect(now: startedAt)
            self.snapshot = snap.retainingSuccessfulData(from: self.snapshot)
            self.now = Date()
            self.isCalibrating = false
            if calibrating {
                let elapsed = Date().timeIntervalSince(startedAt)
                let codexSnap = snap.sources[.codex]
                let tokenHealth = codexSnap?.health.first { $0.collector == .tokens }
                if tokenHealth?.status == .error {
                    NSLog(
                        "codex_island_token_index_rebuild_failed error=%@ elapsed=%.3f",
                        tokenHealth?.errorCode?.rawValue ?? "unknown",
                        elapsed
                    )
                } else {
                    NSLog("codex_island_token_index_rebuild_finished elapsed=%.3f", elapsed)
                }
            }
        }
    }

    private func restartPollTimer() {
        pollTimer?.invalidate()
        let interval = max(5, min(60, pollIntervalSeconds))
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshNow()
            }
        }
    }

    private func restartClockTimer() {
        clockTimer?.invalidate()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.now = Date()
            }
        }
    }
}
