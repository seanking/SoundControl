import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let audio = AudioDeviceManager()
    private let settings = AppSettings()
    private lazy var switcher = SwitcherController(audio: audio)
    private var hotKey: GlobalHotKey?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        audio.startDiscovery()
        audio.onError = { error in
            let alert = NSAlert(error: error)
            let needsAccess = if case .notTrusted = error as? ControlCenterBridge.BridgeError { true } else { false }
            if needsAccess {
                alert.addButton(withTitle: "Open System Settings")
                alert.addButton(withTitle: "Cancel")
            }
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn && needsAccess {
                ControlCenterBridge.openAccessibilitySettings()
            }
        }

        let hotKey = GlobalHotKey { [weak self] in self?.switcher.toggle() }
        self.hotKey = hotKey
        if !hotKey.register(settings.shortcut) {
            showSettings()
        }
        settings.onShortcutChanged = { [weak self] shortcut in
            if self?.settings.isRecording == false { self?.hotKey?.register(shortcut) }
        }
        // Suspend the hotkey while recording so pressing the current one can be captured.
        settings.onRecordingChanged = { [weak self] recording in
            guard let self else { return }
            if recording { self.hotKey?.unregister() } else { self.hotKey?.register(self.settings.shortcut) }
        }

        switcher.onOpenSettings = { [weak self] in self?.showSettings() }

        setStatusItemVisible(settings.showMenuBarIcon)
        settings.onShowMenuBarIconChanged = { [weak self] visible in self?.setStatusItemVisible(visible) }
    }

    /// Opening the app again (Finder, Spotlight, Dock) shows Settings, so it's reachable without the menu bar icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    // MARK: Status menu

    private func setStatusItemVisible(_ visible: Bool) {
        if visible, statusItem == nil {
            let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            statusItem.button?.image = NSImage(systemSymbolName: "hifispeaker.2.fill", accessibilityDescription: AppInfo.name)
            let menu = NSMenu()
            menu.delegate = self
            statusItem.menu = menu
            self.statusItem = statusItem
        } else if !visible, let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        audio.refresh()
        menu.removeAllItems()

        let show = NSMenuItem(title: "Show Switcher  \(settings.shortcut.displayString)", action: #selector(showSwitcher), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())

        for output in audio.outputs {
            let item = NSMenuItem(title: output.name, action: #selector(selectOutput(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = output.id
            item.image = NSImage(systemSymbolName: output.symbolName, accessibilityDescription: nil)
            item.state = output.id == audio.currentID ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let rescan = NSMenuItem(title: "Refresh AirPlay Speakers", action: #selector(rescanAirPlay), keyEquivalent: "")
        rescan.target = self
        menu.addItem(rescan)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title: "Quit \(AppInfo.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func showSwitcher() {
        // Let the menu finish closing first, otherwise it steals key focus back.
        DispatchQueue.main.async { self.switcher.show() }
    }

    @objc private func selectOutput(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let output = audio.outputs.first(where: { $0.id == id })
        else { return }
        Task { await audio.select(output) }
    }

    @objc private func rescanAirPlay() {
        Task { await audio.rescanAirPlay() }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: settings)))
            window.title = "\(AppInfo.name) Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
