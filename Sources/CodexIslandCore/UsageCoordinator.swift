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
            ?? OpenCodeQuotaCollector(cliURL: paths.codexBarCLI)
        self.grokCollector = grokCollector
        self.codexEnabled = codexEnabled
        self.openCodeEnabled = openCodeEnabled
        self.grokEnabled = grokEnabled
        self.supplementalOpenCodeDBPath = supplementalOpenCodeDBPath
    }

    public func collect(now: Date) async -> UnifiedSnapshot {
        let codexSnap: SourceSnapshot?
        if codexEnabled {
            codexSnap = await codexEngine.pollSource(now: now)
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
            var snapshot = SourceSnapshot.mergeSameSource(snapshots, now: now)
                ?? snapshots[0]
            let (quota, quotaHealth) = await quotaResult
            snapshot.quota = quota
            snapshot.health.removeAll { $0.collector == .quota }
            snapshot.health.append(quotaHealth)
            openCodeSnap = snapshot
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

    public func setOpenCodeDBPath(_ path: String?) {
        openCodeDBPath = path
        if let path, !path.isEmpty {
            _ = openCodeCollector.openDatabase(userDefinedPath: path)
        }
    }

    public func setCodexEnabled(_ enabled: Bool) {
        codexEnabled = enabled
    }

    public func setOpenCodeEnabled(_ enabled: Bool, databasePath: String?) {
        openCodeEnabled = enabled
        openCodeDBPath = databasePath
        guard enabled else { return }
        _ = openCodeCollector.openDatabase(
            userDefinedPath: databasePath.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    public func setGrokEnabled(_ enabled: Bool) {
        grokEnabled = enabled
    }

    public func setCLIPath(_ path: String) async {
        await openCodeQuotaCollector.setCLIURL(URL(fileURLWithPath: path))
    }
}
