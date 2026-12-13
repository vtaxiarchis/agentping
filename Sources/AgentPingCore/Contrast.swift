import Foundation

/// Small colour-math helpers for accessible text on coloured fills.
/// Lives in `AgentPingCore` so the WCAG calculations are unit-tested.
public enum Contrast {
    /// An sRGB colour with components in `0...1`.
    public struct RGB: Equatable {
        public var r: Double
        public var g: Double
        public var b: Double

        public init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }

        public static let white = RGB(r: 1, g: 1, b: 1)
        public static let black = RGB(r: 0, g: 0, b: 0)
    }

    /// WCAG 2.x relative luminance for sRGB components in `0...1`.
    public static func relativeLuminance(_ color: RGB) -> Double {
        func linearize(_ value: Double) -> Double {
            let v = min(max(value, 0), 1)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(color.r)
            + 0.7152 * linearize(color.g)
            + 0.0722 * linearize(color.b)
    }

    /// WCAG contrast ratio between two colours, in `1...21`.
    public static func ratio(_ a: RGB, _ b: RGB) -> Double {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Darkens `color` by scaling all channels equally (preserving hue and
    /// saturation) until it reaches at least `minRatio` contrast against
    /// `against`. Returns the lightest such shade, so the colour stays as
    /// close to the original as the ratio allows.
    ///
    /// Because scaling toward black only lowers luminance, a bisection finds
    /// the largest factor that still satisfies the target.
    public static func darkened(_ color: RGB,
                                untilContrastWith against: RGB = .white,
                                minRatio: Double = 4.5) -> RGB {
        if ratio(color, against) >= minRatio { return color }

        var low = 0.0          // always meets the ratio (black)
        var high = 1.0         // original, does not meet it
        var best = RGB.black
        for _ in 0..<32 {
            let mid = (low + high) / 2
            let candidate = RGB(r: color.r * mid, g: color.g * mid, b: color.b * mid)
            if ratio(candidate, against) >= minRatio {
                best = candidate
                low = mid
            } else {
                high = mid
            }
        }
        return best
    }
}
