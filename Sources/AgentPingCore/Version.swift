import Foundation

/// Semantic-version comparison helpers. Lives in AgentPingCore so it can be
/// unit-tested independently of the app.
public enum Version {
    /// True when `candidate` is a strictly higher semantic version than
    /// `current`. Accepts an optional leading "v"/"V" on either operand and
    /// treats missing trailing segments as zero (so 1.2 == 1.2.0).
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = components(of: candidate)
        let b = components(of: current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    private static func components(of version: String) -> [Int] {
        var raw = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("v") || raw.hasPrefix("V") { raw.removeFirst() }
        return raw.split(separator: ".").map { Int($0) ?? 0 }
    }
}
