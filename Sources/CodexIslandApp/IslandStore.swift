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
    @Published var openCodeEnabled: Bool
    @Published var openCodeDBPath: String
    @Published var grokEnabled: Bool

    private let tokensCollector: TokensCollector
    private let coordinator: UsageCoordinator
    private let pollQueue = DispatchQueue(label: "codex.island.poll", qos: .utility)
    private var pollTimer: Timer?
    private var clockTimer: Timer?
    private let defaults = UserDefaults.standard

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

        let ocEnabled = OpenCodeDefaults.isEnabled(
            storedValue: defaults.object(forKey: "openCodeEnabled") as? Bool
        )
        let ocPath = defaults.string(forKey: "openCodeDBPath") ?? ""
        openCodeEnabled = ocEnabled
        openCodeDBPath = ocPath
        let gEnabled = GrokDefaults.isEnabled(
            storedValue: defaults.object(forKey: "grokEnabled") as? Bool
        )
        grokEnabled = gEnabled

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
            openCodeEnabled: ocEnabled,
            grokEnabled: gEnabled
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

    func applySettings() {
        defaults.set(historyPath, forKey: "historyPath")
        defaults.set(codexHomePath, forKey: "codexHomePath")
        defaults.set(cliPath, forKey: "cliPath")
        defaults.set(pollIntervalSeconds, forKey: "pollInterval")
        defaults.set(openCodeEnabled, forKey: "openCodeEnabled")
        defaults.set(openCodeDBPath, forKey: "openCodeDBPath")
        defaults.set(grokEnabled, forKey: "grokEnabled")
        _ = LaunchAtLogin.setEnabled(launchAtLoginEnabled)
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        Task {
            let path = openCodeEnabled ? (openCodeDBPath.isEmpty ? nil : openCodeDBPath) : nil
            await coordinator.setCLIPath(cliPath)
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
