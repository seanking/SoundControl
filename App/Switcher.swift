import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor @Observable
final class SwitcherModel {
    var outputs: [AudioOutput] = []
    var currentID: String?
    var highlighted = 0
    /// What the user has typed to find an output by name.
    var query = ""

    func matches(_ output: AudioOutput) -> Bool {
        Self.rank(output.name, query) != nil
    }

    /// Highlights the best match for `query`: name prefix, then word prefix, then anywhere in the name.
    /// Ties go to the earliest row, so the list order stays meaningful.
    func highlightBestMatch() {
        let ranked = outputs.indices.compactMap { index in
            Self.rank(outputs[index].name, query).map { (rank: $0, index: index) }
        }
        if let best = ranked.min(by: { ($0.rank, $0.index) < ($1.rank, $1.index) }) {
            highlighted = best.index
        }
    }

    private static func rank(_ name: String, _ query: String) -> Int? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let name = name.folding(options: options, locale: nil)
        let query = query.folding(options: options, locale: nil)
        if query.isEmpty || name.hasPrefix(query) { return 0 }
        if name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) {
            return 1
        }
        return name.contains(query) ? 2 : nil
    }
}

/// Borderless floating panel that can take keyboard focus without activating the app,
/// so the app you were using stays frontmost (like Spotlight).
final class SwitcherPanel: NSPanel {
    var onResignKey: (() -> Void)?

    init() {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        onResignKey?()
    }
}

@MainActor
final class SwitcherController {
    private let audio: AudioDeviceManager
    private let model = SwitcherModel()
    private let panel = SwitcherPanel()
    private var hostingView: NSHostingView<SwitcherView>!
    private var keyMonitor: Any?
    var onOpenSettings: (() -> Void)?

    init(audio: AudioDeviceManager) {
        self.audio = audio
        hostingView = NSHostingView(rootView: SwitcherView(
            model: model,
            onChoose: { [weak self] index in self?.choose(index) },
            onOpenSettings: { [weak self] in self?.openSettings() }))
        panel.contentView = hostingView
        panel.onResignKey = { [weak self] in self?.hide() }
        audio.onChange = { [weak self] in self?.sync() }
        sync()
    }

    /// Pressing the hotkey again while open steps to the next output, ⌘-Tab style.
    func toggle() {
        if panel.isVisible { move(by: 1) } else { show() }
    }

    func show() {
        audio.refresh()
        sync()
        model.query = ""
        model.highlighted = model.outputs.firstIndex { $0.id == model.currentID } ?? 0
        layout()
        panel.makeKeyAndOrderFront(nil)
        keyMonitor = keyMonitor ?? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.handle(event) ? nil : event
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func sync() {
        let highlightedID = model.outputs.indices.contains(model.highlighted) ? model.outputs[model.highlighted].id : nil
        model.outputs = audio.outputs
        model.currentID = audio.currentID
        if let highlightedID, let index = model.outputs.firstIndex(where: { $0.id == highlightedID }) {
            model.highlighted = index
        } else {
            model.highlighted = min(model.highlighted, max(model.outputs.count - 1, 0))
        }
        if panel.isVisible { layout() }
    }

    private func layout() {
        hostingView.layoutSubtreeIfNeeded()
        let size = hostingView.fittingSize
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        // Top edge sits roughly where Spotlight's does.
        let top = visible.maxY - visible.height * 0.2
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
        panel.invalidateShadow()
    }

    private func move(by delta: Int) {
        guard !model.outputs.isEmpty else { return }
        model.highlighted = (model.highlighted + delta + model.outputs.count) % model.outputs.count
    }

    private func choose(_ index: Int) {
        guard model.outputs.indices.contains(index) else { return }
        let output = model.outputs[index]
        // Hide first: AirPlay speakers are switched through Control Center, which needs the screen.
        hide()
        Task { await audio.select(output) }
    }

    private func openSettings() {
        hide()
        onOpenSettings?()
    }

    /// Excludes control characters and the private-use range AppKit uses for function keys (F1, Home…).
    private static func isTypeable(_ scalar: Unicode.Scalar) -> Bool {
        !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
    }

    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers ?? ""

        let typing = !model.query.isEmpty

        switch Int(event.keyCode) {
        case kVK_DownArrow: move(by: 1)
        case kVK_UpArrow: move(by: -1)
        case kVK_Tab: move(by: flags.contains(.shift) ? -1 : 1)
        case kVK_Return, kVK_ANSI_KeypadEnter: choose(model.highlighted)
        case kVK_Space where !typing: choose(model.highlighted)
        case kVK_Escape where typing: model.query = ""
        case kVK_Escape: hide()
        case kVK_Delete where typing:
            model.query.removeLast()
            model.highlightBestMatch()
        default:
            if flags.contains(.control) && chars == "n" {
                move(by: 1)
            } else if flags.contains(.control) && chars == "p" {
                move(by: -1)
            } else if flags.contains(.command) && chars == "w" {
                hide()
            } else if flags.contains(.command) && chars == "," {
                openSettings()
            } else if !typing, let digit = Int(chars), chars.count == 1 {
                choose(digit == 0 ? 9 : digit - 1)
            } else if flags.isDisjoint(with: [.command, .control]), let typed = event.characters,
                      !typed.isEmpty, typed.unicodeScalars.allSatisfy(Self.isTypeable) {
                // Type-to-select: digits and spaces count as part of a name once typing has started.
                model.query += typed
                model.highlightBestMatch()
            } else {
                return false
            }
        }
        return true
    }
}
