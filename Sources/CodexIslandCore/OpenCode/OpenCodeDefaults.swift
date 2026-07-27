import Foundation

public enum OpenCodeDefaults {
    public static func isEnabled(storedValue: Bool?) -> Bool {
        storedValue ?? true
    }
}
