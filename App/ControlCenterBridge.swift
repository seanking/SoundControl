import AppKit
import ApplicationServices

/// Switches to AirPlay speakers by driving Control Center's Sound list through the Accessibility API.
///
/// Starting an AirPlay session system-wide is reserved for Apple-entitled processes, so this is the
/// only route a third-party app has. Everything is found by accessibility identifier, never by screen
/// position: the menu extra (`com.apple.menuextra.controlcenter`), the Sound module's output button
/// (`controlcenter-airplay`), and one toggle per output (`sound-device-<name>`).
@MainActor
final class ControlCenterBridge {
    struct Entry: Equatable {
        let name: String
        let isSelected: Bool
    }

    enum BridgeError: LocalizedError {
        case notTrusted
        case missing(String)
        case notFound(String)

        var errorDescription: String? {
            switch self {
            case .notTrusted:
                "\(AppInfo.name) needs Device Control and Data Access (Accessibility) to switch AirPlay speakers "
                    + "through Control Center. Turn it on in System Settings, then pick the speaker again."
            case .missing(let what):
                "Couldn't find \(what) in Control Center. This macOS version may have changed its layout."
            case .notFound(let name):
                "“\(name)” isn't in Control Center's Sound list right now."
            }
        }
    }

    private static let menuExtraID = "com.apple.menuextra.controlcenter"
    private static let outputsButtonID = "controlcenter-airplay"
    private static let devicePrefix = "sound-device-"
    // The menu extra lives in MenuBarAgent on macOS 27 and in ControlCenter on earlier versions.
    private static let menuExtraHosts = ["com.apple.MenuBarAgent", "com.apple.controlcenter"]

    static var isTrusted: Bool { AXIsProcessTrusted() }

    private static var hasPrompted = false

    /// Shows the system "allow Accessibility" prompt the first time; returns false once it has been
    /// shown this launch, so callers can point at System Settings instead of prompting again.
    static func requestTrust() -> Bool {
        guard !hasPrompted else { return false }
        hasPrompted = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        return true
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Reads every output Control Center offers, in its order.
    func scan() async throws -> [Entry] {
        try await withSoundList { entries($0) }
    }

    /// Presses the `occurrence`-th toggle named `name` (names can repeat, e.g. three "Living Room"s).
    /// Returns the list as it looked while Control Center was open.
    func select(name: String, occurrence: Int) async throws -> [Entry] {
        try await withSoundList { window in
            let matches = descendants(of: window).filter { identifier($0) == Self.devicePrefix + name }
            guard matches.indices.contains(occurrence) else { throw BridgeError.notFound(name) }
            AXUIElementPerformAction(matches[occurrence], kAXPressAction as CFString)
            return entries(window)
        }
    }

    // MARK: Control Center navigation

    private func withSoundList<T>(_ body: (AXUIElement) throws -> T) async throws -> T {
        guard Self.isTrusted else { throw BridgeError.notTrusted }
        guard let controlCenter = Self.application(Self.menuExtraHosts[1]) else {
            throw BridgeError.missing("the Control Center process")
        }
        guard let menuExtra = Self.menuExtraHosts.lazy.compactMap({ Self.menuExtra(in: $0) }).first else {
            throw BridgeError.missing("the Control Center menu bar item")
        }

        if window(of: controlCenter) == nil {
            AXUIElementPerformAction(menuExtra, kAXPressAction as CFString)
        }
        defer { Task { await self.close(controlCenter, menuExtra: menuExtra) } }

        let button = try await poll("the Sound output button") {
            window(of: controlCenter).flatMap { descendant(of: $0, identifier: Self.outputsButtonID) }
        }
        AXUIElementPerformAction(button, kAXPressAction as CFString)
        let list = try await poll("the Sound output list") {
            window(of: controlCenter).flatMap { descendant(of: $0, identifierPrefix: Self.devicePrefix) }
        }

        // Less-used speakers hide behind a "More devices" disclosure; its state persists between opens.
        if let window = window(of: controlCenter),
           let disclosure = descendants(of: window).first(where: { role($0) == kAXDisclosureTriangleRole }),
           (value(disclosure) as? Int) == 0 {
            let before = entries(window).count
            AXUIElementPerformAction(disclosure, kAXPressAction as CFString)
            _ = try? await poll("the expanded list", timeout: .milliseconds(600)) {
                self.window(of: controlCenter).flatMap { self.entries($0).count > before ? $0 : nil }
            }
        }

        return try body(window(of: controlCenter) ?? list)
    }

    /// Pressing the menu extra steps back from the Sound list to the main view, then closes it.
    private func close(_ controlCenter: AXUIElement, menuExtra: AXUIElement) async {
        for _ in 0..<3 where window(of: controlCenter) != nil {
            AXUIElementPerformAction(menuExtra, kAXPressAction as CFString)
            _ = try? await poll("", timeout: .milliseconds(400)) {
                self.window(of: controlCenter) == nil ? true : nil
            }
        }
    }

    private func entries(_ window: AXUIElement) -> [Entry] {
        descendants(of: window).compactMap { element in
            guard let id = identifier(element), id.hasPrefix(Self.devicePrefix) else { return nil }
            return Entry(name: String(id.dropFirst(Self.devicePrefix.count)), isSelected: (value(element) as? Int) == 1)
        }
    }

    private func poll<T>(_ what: String, timeout: Duration = .seconds(2), _ check: () -> T?) async throws -> T {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let result = check() { return result }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw BridgeError.missing(what)
    }

    // MARK: Accessibility helpers

    private static func application(_ bundleID: String) -> AXUIElement? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
            .map { AXUIElementCreateApplication($0.processIdentifier) }
    }

    private static func menuExtra(in bundleID: String) -> AXUIElement? {
        guard let app = application(bundleID),
              let bar = attribute(app, "AXExtrasMenuBar").map({ $0 as! AXUIElement })
        else { return nil }
        return descendant(of: bar, where: { identifier($0) == menuExtraID })
    }

    private func window(of app: AXUIElement) -> AXUIElement? {
        (Self.attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.first
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func identifier(_ element: AXUIElement) -> String? {
        attribute(element, kAXIdentifierAttribute) as? String
    }

    private static func descendant(of root: AXUIElement, where match: (AXUIElement) -> Bool) -> AXUIElement? {
        if match(root) { return root }
        for child in attribute(root, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            if let found = descendant(of: child, where: match) { return found }
        }
        return nil
    }

    private func identifier(_ element: AXUIElement) -> String? { Self.identifier(element) }
    private func role(_ element: AXUIElement) -> String? { Self.attribute(element, kAXRoleAttribute) as? String }
    private func value(_ element: AXUIElement) -> AnyObject? { Self.attribute(element, kAXValueAttribute) }

    private func descendant(of root: AXUIElement, identifier id: String) -> AXUIElement? {
        Self.descendant(of: root) { Self.identifier($0) == id }
    }

    private func descendant(of root: AXUIElement, identifierPrefix prefix: String) -> AXUIElement? {
        Self.descendant(of: root) { Self.identifier($0)?.hasPrefix(prefix) == true }
    }

    private func descendants(of root: AXUIElement) -> [AXUIElement] {
        var result = [root]
        for child in Self.attribute(root, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            result += descendants(of: child)
        }
        return result
    }
}
