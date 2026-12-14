import AppKit
import AgentPingCore

/// Per-CLI branding: logo, accent colour and status-item rendering.
enum BrandIcon {
    private static var cache: [String: NSImage] = [:]

    // MARK: - Source mapping

    static func slug(for source: String) -> String? {
        let name = source.lowercased()
        if name.contains("claude") { return "claude" }
        if name.contains("copilot") { return "copilot" }
        if name.contains("opencode") || name.contains("open code") { return "opencode" }
        if name.contains("agentping") || name == "agent ping" { return "agentping" }
        return nil
    }

    static func accentColor(for source: String) -> NSColor {
        switch slug(for: source) {
        case "claude": return NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1) // #D97757
        case "copilot": return .systemBlue
        case "opencode": return .systemIndigo
        default: return .systemGray
        }
    }

    static func logoTintColor(for source: String) -> NSColor {
        slug(for: source) == "claude" ? accentColor(for: source) : .labelColor
    }

    /// The accent, darkened just enough that white text placed on it meets
    /// WCAG AA (4.5:1). Used for the banner's primary button so the white
    /// "Open" label stays legible — Claude's orange on its own is only ~3.1:1.
    static func buttonFillColor(for source: String) -> NSColor {
        let base = accentColor(for: source)
        guard let srgb = base.usingColorSpace(.sRGB) else { return base }
        let color = Contrast.RGB(
            r: Double(srgb.redComponent),
            g: Double(srgb.greenComponent),
            b: Double(srgb.blueComponent)
        )
        let fixed = Contrast.darkened(color, minRatio: 4.5)
        return NSColor(
            srgbRed: CGFloat(fixed.r),
            green: CGFloat(fixed.g),
            blue: CGFloat(fixed.b),
            alpha: srgb.alphaComponent
        )
    }

    static func fallbackSymbol(for source: String, kind: AlertKind) -> String {
        let name = source.lowercased()
        if name.contains("terminal") || name == "cli" { return "terminal.fill" }
        if name.contains("codex") { return "chevron.left.forwardslash.chevron.right" }
        return kind.symbolName
    }

    // MARK: - Loading

    static func logo(for source: String) -> NSImage? {
        guard let slug = slug(for: source) else { return nil }
        if let cached = cache[slug] { return cached }

        for url in candidateURLs(slug: slug) {
            if let image = NSImage(contentsOf: url) {
                cache[slug] = image
                Log.write("logo loaded: \(slug) from \(url.path)")
                return image
            }
        }
        return nil
    }

    private static func candidateURLs(slug: String) -> [URL] {
        var urls: [URL] = [
            Log.directory.appendingPathComponent("icons/\(slug).png"),
        ]

        if let bundled = Bundle.main.url(forResource: slug, withExtension: "png", subdirectory: "logos") {
            urls.append(bundled)
        }
        if let flat = Bundle.main.url(forResource: slug, withExtension: "png") {
            urls.append(flat)
        }

        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        urls.append(executable.appendingPathComponent("logos/\(slug).png"))
        urls.append(executable.appendingPathComponent("Resources/logos/\(slug).png"))
        return urls
    }

    // MARK: - Rendering

    /// Template image sized for NSStatusItem / NSMenuItem.
    static func menuBarImage(for source: String, size: CGFloat = 18) -> NSImage? {
        guard let copy = logo(for: source)?.copy() as? NSImage else { return nil }
        copy.size = NSSize(width: size, height: size)
        copy.isTemplate = true
        return copy
    }

    /// The idle icon for a chosen `IdleIcon`, template-flagged so it adapts to
    /// light/dark and menu-bar tint. Shared by the status item, the Settings
    /// preview, and the Idle Icon submenu so all three always match.
    static func idleImage(for icon: IdleIcon, size: CGFloat = 18) -> NSImage? {
        if icon == .agentping {
            return menuBarImage(for: "AgentPing", size: size)
        }
        let config = NSImage.SymbolConfiguration(pointSize: icon.pointSize, weight: .regular)
        let image = NSImage(systemSymbolName: icon.symbolName, accessibilityDescription: "AgentPing")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }

    /// Logo drawn in a single colour for the banner badge.
    static func tintedLogo(for source: String, size: CGFloat, color: NSColor) -> NSImage? {
        guard let base = logo(for: source) else { return nil }

        let target = NSSize(width: size, height: size)
        let image = NSImage(size: target)
        image.lockFocus()
        color.setFill()
        NSRect(origin: .zero, size: target).fill()
        base.draw(in: NSRect(origin: .zero, size: target),
                  from: .zero,
                  operation: .destinationIn,
                  fraction: 1.0)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}
