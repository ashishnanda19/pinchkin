import Foundation
import os

/// The product name lives in the `PRODUCT_NAME` build setting; this is its only reader.
public enum AppInfo {
    public static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Pinchkin"
    public static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// Source code, releases and questions.
    public static let website = URL(string: "https://github.com/ashishnanda19/pinchkin")!
    public static let logSubsystem = Bundle.main.bundleIdentifier ?? "local.notchstage"
}

/// One log category per module.
public enum Log {
    public static let app = Logger(subsystem: AppInfo.logSubsystem, category: "App")
    public static let notch = Logger(subsystem: AppInfo.logSubsystem, category: "NotchKit")
    public static let nowPlaying = Logger(subsystem: AppInfo.logSubsystem, category: "NowPlaying")
    public static let shelf = Logger(subsystem: AppInfo.logSubsystem, category: "Shelf")
    public static let today = Logger(subsystem: AppInfo.logSubsystem, category: "Today")
    public static let tools = Logger(subsystem: AppInfo.logSubsystem, category: "Tools")
    public static let lyrics = Logger(subsystem: AppInfo.logSubsystem, category: "Lyrics")
    public static let stage = Logger(subsystem: AppInfo.logSubsystem, category: "Stage")
    public static let updates = Logger(subsystem: AppInfo.logSubsystem, category: "Updates")
}
