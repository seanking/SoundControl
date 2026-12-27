import SwiftUI

struct SwitcherView: View {
    let model: SwitcherModel
    let onChoose: (Int) -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if model.query.isEmpty {
                    Text("Sound Output")
                        .foregroundStyle(.secondary)
                } else {
                    Label(model.query, systemImage: "magnifyingglass")
                        .foregroundStyle(.primary)
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.top, 4)

            if model.outputs.isEmpty {
                Text("No output devices found")
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else {
                VStack(spacing: 2) {
                    ForEach(Array(model.outputs.enumerated()), id: \.element.id) { index, output in
                        OutputRow(
                            output: output,
                            shortcut: index < 10 ? "\((index + 1) % 10)" : nil,
                            isCurrent: output.id == model.currentID,
                            isHighlighted: index == model.highlighted)
                        .opacity(model.matches(output) ? 1 : 0.35)
                        .contentShape(Rectangle())
                        .onTapGesture { onChoose(index) }
                        .onContinuousHover { phase in
                            if case .active = phase { model.highlighted = index }
                        }
                    }
                }
            }

            Divider().padding(.horizontal, 6)

            HStack(spacing: 12) {
                if model.query.isEmpty {
                    KeyHint(key: "↑↓", label: "Move")
                    KeyHint(key: "↩", label: "Select")
                    KeyHint(key: "1–9", label: "Jump")
                    KeyHint(key: "A–Z", label: "Find")
                    KeyHint(key: "esc", label: "Close")
                } else {
                    KeyHint(key: "↑↓", label: "Move")
                    KeyHint(key: "↩", label: "Select")
                    KeyHint(key: "⌫", label: "Delete")
                    KeyHint(key: "esc", label: "Clear")
                }
                Spacer(minLength: 0)
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
        }
        .padding(8)
        .frame(width: 380)
        .background(VisualEffectBackground())
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
    }
}

private struct OutputRow: View {
    let output: AudioOutput
    let shortcut: String?
    let isCurrent: Bool
    let isHighlighted: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(isCurrent ? Color.accentColor : Color.primary.opacity(0.1))
                Image(systemName: output.symbolName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isCurrent ? Color.white : Color.primary)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(output.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if !output.subtitle.isEmpty {
                    Text(output.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            if isCurrent {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            if let shortcut {
                Text(shortcut)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.08)))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHighlighted ? Color.primary.opacity(0.12) : .clear))
    }
}

private struct KeyHint: View {
    let key: String
    let label: String

    var body: some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
            Text(label)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .fixedSize()
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        // The app is never active, so force the vibrant look instead of the inactive grey.
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
