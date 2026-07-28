import Foundation

public enum GrokDefaults {
    public static func isEnabled(storedValue: Bool?) -> Bool {
        storedValue ?? true
    }

    public static func grokHomeURL(
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL {
        GrokCredentialsStore.grokHomeURL(env: env, fileManager: fileManager)
    }
}
