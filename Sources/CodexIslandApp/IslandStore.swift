import Foundation
import Combine
import CodexIslandCore

@MainActor
final class IslandStore: ObservableObject {
    @Published private(set) var snapshot: IslandSnapshot
    @Published private(set) var now: Date = Date()
    @Published var isExpanded: Bool = false
    @Published var isIslandVisible: Bool = true
    @Published var pollIntervalSeconds: Double
    @Published var historyPath: String
    @Published var codexHomePath: String
    @Published var cliPath: String
    @Published var launchAtLoginEnabled: Bool

    private let tokensCollector = TokensCollector()
    private let pollQueue = DispatchQueue(label: "codex.island.poll", qos: .utility)
    private var pollTimer: Timer?
    private var clockTimer: Timer?
    private let defaults = UserDefaults.standard

    init() {
        let defaultsPaths = AppPaths.defaults()
        historyPath = defaults.string(forKey: "historyPath") ?? defaultsPaths.codexBarHistory.path
        codexHomePath = defaults.string(forKey: "codexHomePath") ?? defaultsPaths.codexHome.path
        cliPath = defaults.string(forKey: "cliPath") ?? defaultsPaths.codexBarCLI.path
        pollIntervalSeconds = defaults.object(forKey: "pollInterval") as? Double ?? 10
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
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
        _ = LaunchAtLogin.setEnabled(launchAtLoginEnabled)
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        restartPollTimer()
        refreshNow()
    }

    func refreshNow() {
        let paths = AppPaths(
            codexBarHistory: URL(fileURLWithPath: historyPath),
            codexHome: URL(fileURLWithPath: codexHomePath),
            codexBarCLI: URL(fileURLWithPath: cliPath)
        )
        let tokens = tokensCollector
        pollQueue.async {
            let engine = TelemetryEngine(paths: paths, tokens: tokens)
            let snap = engine.poll()
            DispatchQueue.main.async {
                self.snapshot = snap
                self.now = Date()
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
