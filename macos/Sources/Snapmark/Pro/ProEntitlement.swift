import Foundation

/// Feature-flag gate for original Pro features, isolated from parity code.
public enum ProEntitlement {
    private static let defaultsKey = "snapmark.pro.enabled"

    /// Returns `true` when Pro features are enabled via environment (`SNAPMARK_PRO=1`)
    /// or persisted user preference (`snapmark.pro.enabled`).
    public static var isEnabled: Bool {
        get {
            if ProcessInfo.processInfo.environment["SNAPMARK_PRO"] == "1" {
                return true
            }
            return UserDefaults.standard.bool(forKey: defaultsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
        }
    }
}
