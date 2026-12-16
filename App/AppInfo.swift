import Foundation

/// Identifies which build is running. Dev builds ("Sound Control-Dev", bundle ID ending in `.dev`)
/// run alongside the release app, so they need their own name and default shortcut.
enum AppInfo {
    static let isDev = Bundle.main.bundleIdentifier?.hasSuffix(".dev") ?? false
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Sound Control"
}
