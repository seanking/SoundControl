import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class AppSettings {
    private static let shortcutKey = "shortcut"
    private static let showMenuBarIconKey = "showMenuBarIcon"

    var shortcut: Shortcut {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(shortcut), forKey: Self.shortcutKey)
            onShortcutChanged?(shortcut)
        }
    }
    var showMenuBarIcon: Bool {
        didSet {
            UserDefaults.standard.set(showMenuBarIcon, forKey: Self.showMenuBarIconKey)
            onShowMenuBarIconChanged?(showMenuBarIcon)
        }
    }
    private(set) var isRecording = false
    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var launchAtLoginError: String?

    @ObservationIgnored var onShortcutChanged: ((Shortcut) -> Void)?
    @ObservationIgnored var onRecordingChanged: ((Bool) -> Void)?
    @ObservationIgnored var onShowMenuBarIconChanged: ((Bool) -> Void)?
    @ObservationIgnored private var recordingMonitor: Any?

    init() {
        let data = UserDefaults.standard.data(forKey: Self.shortcutKey)
        shortcut = data.flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .default
        showMenuBarIcon = UserDefaults.standard.object(forKey: Self.showMenuBarIconKey) as? Bool ?? true
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        onRecordingChanged?(true)
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.stopRecording()
            } else if let shortcut = Shortcut(event: event) {
                self.shortcut = shortcut
                self.stopRecording()
            }
            return nil
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        if let recordingMonitor { NSEvent.removeMonitor(recordingMonitor) }
        recordingMonitor = nil
        isRecording = false
        onRecordingChanged?(false)
    }
}

struct SettingsView: View {
    let settings: AppSettings

    var body: some View {
        Form {
            LabeledContent("Show switcher") {
                Button(settings.isRecording ? "Press shortcut…" : settings.shortcut.displayString) {
                    settings.isRecording ? settings.stopRecording() : settings.startRecording()
                }
                .frame(minWidth: 110, alignment: .trailing)
            }
            Toggle(isOn: Binding(
                get: { settings.showMenuBarIcon },
                set: { settings.showMenuBarIcon = $0 })) {
                Text("Show menu bar icon")
                if !settings.showMenuBarIcon {
                    Text("Open Settings from the switcher with ⌘, or by opening the app again. Quit from here with ⌘Q.")
                }
            }
            Toggle("Launch at login", isOn: Binding(
                get: { settings.launchAtLogin },
                set: { settings.setLaunchAtLogin($0) }))
            if let error = settings.launchAtLoginError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            // The status menu's Quit item is gone when the icon is hidden, so offer it here too.
            LabeledContent {
                Button("Quit \(AppInfo.name)") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                EmptyView()
            }
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .fixedSize()
    }
}
