import Foundation

public actor UsageCoordinator {
    public let codexEngine: TelemetryEngine
    public let openCodeCollector: OpenCodeCollector
    public var openCodeDBPath: String?

    public init(
        paths: AppPaths = .defaults(),
        tokens: TokensCollector = TokensCollector(),
        openCodeCollector: OpenCodeCollector = OpenCodeCollector()
    ) {
        self.codexEngine = TelemetryEngine(paths: paths, tokens: tokens)
        self.openCodeCollector = openCodeCollector
    }

    public func collect(now: Date) async -> UnifiedSnapshot {
        async let codexSnap = codexEngine.pollSource(now: now)

        let openCodeSnap: SourceSnapshot?
        if openCodeCollector.enabled || openCodeDBPath != nil {
            if openCodeCollector.dbPath == nil {
                _ = openCodeCollector.openDatabase(userDefinedPath: openCodeDBPath)
            }
            openCodeSnap = openCodeCollector.snapshot(now: now)
        } else {
            openCodeSnap = nil
        }

        return UnifiedSnapshot.merge(
            codex: await codexSnap,
            opencode: openCodeSnap,
            now: now
        )
    }

    public func setOpenCodeDBPath(_ path: String?) {
        openCodeDBPath = path
        if let path, !path.isEmpty {
            _ = openCodeCollector.openDatabase(userDefinedPath: path)
        }
    }
}
