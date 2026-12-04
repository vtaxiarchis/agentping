import AppKit
import SwiftUI

enum BannerAction {
    case focus
    case dismiss
}

struct BannerView: View {
    @ObservedObject var state: BannerState
    let onFocus: () -> Void
    let onDismiss: () -> Void
    let onHover: (Bool) -> Void

    private var accent: Color { Color(nsColor: BrandIcon.accentColor(for: state.alert.source)) }
    private var kindTint: Color { Color(nsColor: state.alert.kind.tint) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                SourceBadge(source: state.alert.source, kind: state.alert.kind)

                VStack(alignment: .leading, spacing: 3) {
                    header

                    Text(state.alert.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    Text(state.alert.message)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    if let cwd = state.alert.cwd, !cwd.isEmpty {
                        Text(abbreviate(cwd))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary.opacity(0.65))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .contentShape(Rectangle())
            .onTapGesture(perform: onFocus)

            footer

            countdownBar
        }
        .frame(width: 420)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(kindTint.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onHover(perform: onHover)
        .help("Click to bring the terminal forward")
    }

    private var header: some View {
        HStack(spacing: 5) {
            Text(state.alert.source.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundColor(.secondary)
            Text("·")
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.5))
            Text(relativeTime)
                .font(.system(size: 10))
                .foregroundColor(.secondary.opacity(0.8))
            Spacer(minLength: 0)
            if state.extraCount > 0 {
                Text("+\(state.extraCount)")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.16)))
                    .foregroundColor(accent)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer()

            Button(action: onDismiss) {
                Text("Dismiss")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )
            }
            .buttonStyle(.plain)
            .help("Dismiss this banner")

            Button(action: onFocus) {
                Text("Open")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(accent)
                    )
            }
            .buttonStyle(.plain)
            .help("Bring the terminal forward")
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var countdownBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.08))
                Rectangle()
                    .fill(kindTint.opacity(0.75))
                    .frame(width: geo.size.width * CGFloat(state.progress))
            }
        }
        .frame(height: 2)
        .animation(.linear(duration: 0.05), value: state.progress)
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

/// The CLI logo in a rounded tile, with a small badge for the alert kind.
private struct SourceBadge: View {
    let source: String
    let kind: AlertKind

    private var accent: NSColor { BrandIcon.accentColor(for: source) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: accent).opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color(nsColor: accent).opacity(0.18), lineWidth: 1)
                )

            if let image = BrandIcon.tintedLogo(
                for: source,
                size: 26,
                color: BrandIcon.logoTintColor(for: source)
            ) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 25, height: 25)
                    .frame(width: 42, height: 42)
            } else {
                Image(systemName: BrandIcon.fallbackSymbol(for: source, kind: kind))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Color(nsColor: accent))
                    .frame(width: 42, height: 42)
            }

            ZStack {
                Circle().fill(Color(nsColor: .windowBackgroundColor))
                Circle().fill(Color(nsColor: kind.tint)).padding(1.5)
                Image(systemName: kind.badgeSymbol)
                    .font(.system(size: 6, weight: .black))
                    .foregroundColor(.white)
            }
            .frame(width: 15, height: 15)
            .offset(x: 2, y: 2)
        }
        .frame(width: 44, height: 44)
    }
}
