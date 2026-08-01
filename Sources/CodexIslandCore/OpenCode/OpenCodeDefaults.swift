import Foundation

public enum OpenCodeDefaults {
    public static func isEnabled(storedValue: Bool?) -> Bool {
        storedValue ?? false
    }

    public static func resolveStartup(
        storedValue: Bool?,
        migrationCompleted: Bool
    ) -> (enabled: Bool, requiresPersistence: Bool) {
        guard migrationCompleted else {
            return (enabled: false, requiresPersistence: true)
        }
        return (
            enabled: isEnabled(storedValue: storedValue),
            requiresPersistence: false
        )
    }
}
