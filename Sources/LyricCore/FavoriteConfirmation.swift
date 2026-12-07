import Foundation

public enum FavoriteConfirmation {
    public static func perform(action: () throws -> Void, confirmed: () throws -> Bool,
                               attempts: Int = 8, wait: () -> Void) throws -> Bool {
        var actionError: Error?
        do { try action() } catch { actionError = error }
        for attempt in 0..<max(1,attempts) {
            if attempt > 0 { wait() }
            // A track-change error must stop verification, not be hidden by a timeout.
            if try confirmed() { return true }
        }
        if let actionError { throw actionError }
        return false
    }
}
