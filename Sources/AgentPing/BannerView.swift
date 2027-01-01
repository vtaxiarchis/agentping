import AppKit
import AgentPingCore
import SwiftUI

enum BannerAction {
    case focus
    case dismiss
    case snooze
}

struct BannerView: View {
    @ObservedObject var state: BannerState
    let onFocus: () -> Void
    let onDismiss: () -> Void
    let onSnooze: () -> Void
    let onReply: (String) -> Void
    let onEditingChanged: (Bool) -> Void
    let onHover: (Bool) -> Void

    private let cardWidth: CGFloat = 440
    private let cornerRadius: CGFloat = 18

    private var accent: Color { Color(nsColor: BrandIcon.accentColor(for: state.alert.source)) }
    private var kindTint: Color { Color(nsColor: state.alert.kind.tint) }
    private var openFill: Color { Color(nsColor: BrandIcon.buttonFillColor(for: state.alert.source)) }

    var body: some View {
        VStack(spacing: 0) {
            mainContent
            divider
            if showsReplyField {
                replyField
            }
            footer
            countdownBar
        }
        .frame(width: cardWidth)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(cardBorder)
        .overlay(hoverGlow)
        .onHover(perform: onHover)
        .onChange(of: state.alert.id) { _ in
            resetReplyField()
        }
        .onChange(of: showsReplyField) { shows in
            if !shows { resetReplyField() }
        }
        .help("Click to bring the terminal forward")
    }

    // MARK: - Reply

    private var showsReplyField: Bool {
        Settings.shared.replyEnabled && state.alert.kind.supportsBannerReply
    }

    private var trimmedReply: String {
        state.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var replyField: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(accent)

            ReplyTextField(
                text: $state.replyText,
                placeholder: "Reply to \(state.alert.source)…",
                accessibilityLabel: "Reply to \(state.alert.source)",
                onSubmit: submitReply,
                onFocusChange: { focused in
                    state.replyFocused = focused
                    onEditingChanged(focused)
                }
            )
            .frame(height: 20)
            .id(state.alert.id)

            if !trimmedReply.isEmpty {
                Button(action: submitReply) {
                    HStack(spacing: 3) {
                        Text("Send")
                            .font(.system(size: 10.5, weight: .semibold))
                        Image(systemName: "return")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(openFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                    )
                }
                .buttonStyle(BannerButtonStyle())
                .help("Focus the tab, paste your reply and press Return")
                .accessibilityLabel("Send reply")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(state.replyFocused ? 0.075 : 0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    state.replyFocused ? accent.opacity(0.55) : Color.primary.opacity(0.10),
                    lineWidth: 1
                )
        )
        .padding(.horizontal, 16)
        .padding(.top, 9)
        .animation(.easeInOut(duration: 0.14), value: state.replyFocused)
    }

    private func submitReply() {
        guard let text = BannerReply.normalize(state.replyText) else { return }
        state.replyFocused = false
        onEditingChanged(false)
        onReply(text)
    }

    private func resetReplyField() {
        state.replyText = ""
        if state.replyFocused {
            state.replyFocused = false
            onEditingChanged(false)
        }
    }

    // MARK: - Content

    private var mainContent: some View {
        HStack(alignment: .top, spacing: 13) {
            SourceBadge(source: state.alert.source, kind: state.alert.kind)

            VStack(alignment: .leading, spacing: 2) {
                header

                Text(state.alert.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Text(state.alert.message)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineSpacing(2)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let cwd = state.alert.cwd, !cwd.isEmpty {
                    cwdChip(cwd)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .contentShape(Rectangle())
        .onTapGesture(perform: onFocus)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Text(state.alert.source.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.7)
                .foregroundColor(.secondary)

            Circle()
                .fill(Color.secondary.opacity(0.45))
                .frame(width: 2.5, height: 2.5)

            Text(relativeTime)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.secondary.opacity(0.8))

            Spacer(minLength: 6)

            if state.extraCount > 0 {
                Text("+\(state.extraCount)")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.18)))
                    .overlay(Capsule().strokeBorder(accent.opacity(0.35), lineWidth: 1))
            }

            kindPill
        }
    }

    private var kindPill: some View {
        HStack(spacing: 3) {
            Image(systemName: state.alert.kind.badgeSymbol)
                .font(.system(size: 6.5, weight: .black))
            Text(kindLabel)
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.4)
        }
        .foregroundColor(kindTint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(kindTint.opacity(0.15)))
        .overlay(Capsule().strokeBorder(kindTint.opacity(0.28), lineWidth: 1))
    }

    private var kindLabel: String {
        switch state.alert.kind {
        case .permission: return "PERMISSION"
        case .question: return "QUESTION"
        case .idle: return "WAITING"
        case .done: return "DONE"
        case .info: return "INFO"
        }
    }

    private func cwdChip(_ cwd: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "folder.fill")
                .font(.system(size: 8, weight: .semibold))
            Text(abbreviate(cwd))
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .lineLimit(1)
        }
        .foregroundColor(.secondary.opacity(0.9))
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .padding(.top, 1)
    }

    private var divider: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [Color.primary.opacity(0.0), Color.primary.opacity(0.10), Color.primary.opacity(0.0)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if state.isPaused {
                HStack(spacing: 4) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text("Paused")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundColor(.secondary.opacity(0.9))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }

            Spacer(minLength: 0)

            Button(action: onSnooze) {
                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Snooze 1h")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                )
            }
            .buttonStyle(BannerButtonStyle())
            .help("Snooze this agent for 1 hour without silencing other agents")
            .accessibilityLabel("Snooze this agent for 1 hour")

            Button(action: onDismiss) {
                Text("Dismiss")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    )
            }
            .buttonStyle(BannerButtonStyle())
            .help("Dismiss this banner")

            Button(action: onFocus) {
                HStack(spacing: 4) {
                    Text("Open")
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [openFill, openFill.opacity(0.82)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                )
                .shadow(color: openFill.opacity(0.35), radius: 5, x: 0, y: 1.5)
            }
            .buttonStyle(BannerButtonStyle())
            .help("Bring the terminal forward")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 9)
        .animation(.easeInOut(duration: 0.16), value: state.isPaused)
    }

    // MARK: - Countdown

    private var countdownBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [kindTint.opacity(0.95), accent.opacity(0.90)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: geo.size.width * CGFloat(max(0, min(1, state.progress))))
                    .shadow(color: kindTint.opacity(0.5), radius: 4, x: 0, y: 0)
                    .animation(.linear(duration: 0.05), value: state.progress)
            }
        }
        .frame(height: 3.5)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .opacity(state.isPaused ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.18), value: state.isPaused)
    }

    // MARK: - Card chrome

    private var cardBackground: some View {
        ZStack {
            LinearGradient(
                colors: [Color.white.opacity(0.07), Color.white.opacity(0.015), Color.black.opacity(0.04)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [accent.opacity(0.16), accent.opacity(0.0)],
                center: .topLeading,
                startRadius: 6,
                endRadius: 260
            )
        }
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.38),
                        Color.white.opacity(0.10),
                        Color.primary.opacity(0.10),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
    }

    private var hoverGlow: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(accent.opacity(state.isPaused ? 0.45 : 0.0), lineWidth: 1.2)
            .animation(.easeInOut(duration: 0.18), value: state.isPaused)
    }

    private var relativeTime: String {
        let seconds = max(0, Int(Date().timeIntervalSince(state.alert.receivedAt)))
        if seconds < 10 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        return "\(seconds / 3600)h ago"
    }

    private func abbreviate(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

/// Subtle press feedback for the banner's pill buttons.
private struct BannerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.955 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The CLI logo in a glowing rounded tile, with a small badge for the alert kind.
private struct SourceBadge: View {
    let source: String
    let kind: AlertKind

    private var accent: NSColor { BrandIcon.accentColor(for: source) }
    private var accentColor: Color { Color(nsColor: accent) }
    private var kindColor: Color { Color(nsColor: kind.tint) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(0.30), accentColor.opacity(0.09)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.35), accentColor.opacity(0.20)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .frame(width: 46, height: 46)
                .shadow(color: accentColor.opacity(0.25), radius: 9, x: 0, y: 4)

            if let image = BrandIcon.tintedLogo(
                for: source,
                size: 27,
                color: BrandIcon.logoTintColor(for: source)
            ) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 26, height: 26)
                    .frame(width: 46, height: 46)
            } else {
                Image(systemName: BrandIcon.fallbackSymbol(for: source, kind: kind))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(accentColor)
                    .frame(width: 46, height: 46)
            }

            ZStack {
                Circle().fill(Color(nsColor: .windowBackgroundColor))
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [kindColor, kindColor.opacity(0.78)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .padding(1.5)
                Image(systemName: kind.badgeSymbol)
                    .font(.system(size: 6.5, weight: .black))
                    .foregroundColor(.white)
            }
            .frame(width: 17, height: 17)
            .shadow(color: Color.black.opacity(0.28), radius: 2, x: 0, y: 1)
            .offset(x: 3, y: 3)
        }
        .frame(width: 46, height: 46)
    }
}


/// AppKit-backed text field for the banner reply. NSTextField gives us exact
/// control over Return-to-send, focus tracking for pausing the countdown, and
/// first-responder behavior inside a non-activating panel.
private struct ReplyTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let accessibilityLabel: String
    let onSubmit: () -> Void
    let onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12)
        field.placeholderString = placeholder
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel(accessibilityLabel)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text {
            field.stringValue = text
        }
        field.placeholderString = placeholder
        field.setAccessibilityLabel(accessibilityLabel)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ReplyTextField

        init(_ parent: ReplyTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            parent.onFocusChange(true)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.onFocusChange(false)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl,
                     textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                control.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}
