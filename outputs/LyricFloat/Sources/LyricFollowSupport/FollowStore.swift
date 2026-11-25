import AppKit
import CoreFoundation

/// A separate preferences domain shared by two unsandboxed, bundled executables.
/// Each key has one responsibility; use CFPreferences to avoid stale process caches.
public enum FollowStore {
    public static let mainID = "local.youhao.LyricFloat"
    public static var helperID:String { Bundle.main.object(forInfoDictionaryKey:"LFWatcherIdentifier") as? String ?? "local.youhao.LyricFloat.MusicWatcher" }
    public static let changed = Notification.Name("local.youhao.LyricFloat.followChanged")
    private static let domain = "local.youhao.LyricFloat.Follow" as CFString
    public static func value(_ key:String) -> Any? {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key as CFString,domain)
    }
    public static func set(_ key:String,_ value:Any?) {
        CFPreferencesSetAppValue(key as CFString,value as CFPropertyList?,domain)
        CFPreferencesAppSynchronize(domain)
    }
    public static var enabled:Bool { value("enabled") as? Bool ?? false }
    public static var handled:String? { value("handledSession") as? String }
    public static var music:NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.Music").first { !$0.isTerminated }
    }
    public static var session:String? {
        guard let app = music, let date = app.launchDate else { return nil }
        return "\(app.processIdentifier):\(date.timeIntervalSince1970)"
    }
    public static var mainRunning:Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier:mainID).contains { !$0.isTerminated }
    }
    public static var helperRunning:Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier:helperID).contains { !$0.isTerminated }
    }
    public static func notify() {
        DistributedNotificationCenter.default().postNotificationName(changed,object:nil,userInfo:nil,deliverImmediately:true)
    }
}
