import Foundation

public actor UsageCoordinator {
    public let codexEngine: TelemetryEngine
    public let openCodeCollector: OpenCodeCollector
    public let supplementalOpenCodeCollector: OpenCodeCollector?
    public let openCodeQuotaCollector: OpenCodeQuotaCollector
    public let grokCollector: GrokCollector
    public var codexEnabled: Bool
    public var openCodeEnabled: Bool
    public var openCodeDBPath: String?
    public var supplementalOpenCodeDBPath: String?
    public var grokEnabled: Bool

    public init(
        paths: AppPaths = .defaults(),
        tokens: TokensCollector = TokensCollector(),
        openCodeCollector: OpenCodeCollector = OpenCodeCollector(),
        openCodeQuotaCollector: OpenCodeQuotaCollector? = nil,
        grokCollector: GrokCollector = GrokCollector(),
        codexEnabled: Bool = true,
        openCodeEnabled: Bool = true,
        grokEnabled: Bool = true,
        supplementalOpenCodeCollector: OpenCodeCollector? = OpenCodeCollector(
            queue: DispatchQueue(label: "opencode.collector.executor", qos: .utility)
        ),
        supplementalOpenCodeDBPath: String? = OpenCodePaths.executorDatabasePath().path
    ) {
        self.codexEngine = TelemetryEngine(paths: paths, tokens: tokens)
        self.openCodeCollector = openCodeCollector
        self.supplementalOpenCodeCollector = supplementalOpenCodeCollector
        self.openCodeQuotaCollector = openCodeQuotaCollector
            ?? OpenCodeQuotaCollector(
                databaseURL: OpenCodePaths.discover()
            )
        self.grokCollector = grokCollector
        self.codexEnabled = codexEnabled
        self.openCodeEnabled = openCodeEnabled
        self.grokEnabled = grokEnabled
        self.supplementalOpenCodeDBPath = supplementalOpenCodeDBPath
    }

    public func collect(now: Date) async -> UnifiedSnapshot {
        let codexSnap: SourceSnapshot?
        if codexEnabled {
            codexSnap = codexEngine.pollSource(now: now)
        } else {
            codexSnap = nil
        }

        let openCodeSnap: SourceSnapshot?
        if openCodeEnabled {
            async let quotaResult = openCodeQuotaCollector.collect(now: now)
            if openCodeCollector.dbPath == nil {
                _ = openCodeCollector.openDatabase(userDefinedPath: openCodeDBPath)
            }
            var snapshots = [openCodeCollector.snapshot(now: now)]
            if
                let supplementalOpenCodeCollector,
                let path = supplementalOpenCodeDBPath,
                !path.isEmpty
            {
                let supplementalURL = URL(fileURLWithPath: path).standardizedFileURL
                let primaryURL = openCodeCollector.dbPath?.standardizedFileURL
                if
                    primaryURL != supplementalURL,
                    FileManager.default.isReadableFile(atPath: supplementalURL.path)
                {
                    if supplementalOpenCodeCollector.dbPath?.standardizedFileURL
                        != supplementalURL
                    {
                        _ = supplementalOpenCodeCollector.openDatabase(
                            userDefinedPath: supplementalURL.path
                        )
                    }
                    snapshots.append(
                        supplementalOpenCodeCollector.snapshot(now: now)
                    )
                }
            }
            let snapshot = SourceSnapshot.mergeSameSource(snapshots, now: now)
                ?? snapshots[0]
            let (quota, quotaHealth) = await quotaResult
            openCodeSnap = SourceSnapshot(
                source: .opencode,
                quota: quota,
                rollingUsage: snapshot.rollingUsage,
                minuteUsage: snapshot.minuteUsage,
                hourSummary: snapshot.hourSummary,
                usageStatistics: snapshot.usageStatistics,
                tasks: snapshot.tasks,
                health: snapshot.health + [quotaHealth]
            )
        } else {
            openCodeSnap = nil
        }

        let grokSnap: SourceSnapshot?
        if grokEnabled {
            grokSnap = await grokCollector.snapshot(now: now)
        } else {
            grokSnap = nil
        }

        return UnifiedSnapshot.merge(
            codex: codexSnap,
            opencode: openCodeSnap,
            grok: grokSnap,
            now: now
        )
    }

    public func setOpenCodeDBPath(_ path: String?) async {
        openCodeDBPath = path
        if let path, !path.isEmpty {
            _ = openCodeCollector.openDatabase(userDefinedPath: path)
        }
        await refreshQuotaDatabaseURL()
    }

    /// Point the quota collector at the effective database path (user-defined or discovered).
    private func refreshQuotaDatabaseURL() async {
        let path = openCodeDBPath.flatMap { $0.isEmpty ? nil : $0 }
        await openCodeQuotaCollector.setDatabaseURL(OpenCodePaths.discover(userDefined: path))
    }

    public func setCodexEnabled(_ enabled: Bool) {
        codexEnabled = enabled
    }

    public func setOpenCodeEnabled(_ enabled: Bool, databasePath: String?) async {
        openCodeEnabled = enabled
        openCodeDBPath = databasePath
        guard enabled else { return }
        _ = openCodeCollector.openDatabase(
            userDefinedPath: databasePath.flatMap { $0.isEmpty ? nil : $0 }
        )
        await refreshQuotaDatabaseURL()
    }

    public func setGrokEnabled(_ enabled: Bool) {
        grokEnabled = enabled
    }
}
