import Foundation
import AgentPingCore

/// Manual "Check for Updates…": queries the GitHub Releases API for the latest
/// release and compares it against the running version. A full auto-update
/// framework (Sparkle) is deliberately avoided — it needs a notarized build and
/// an appcast, and would fight with Homebrew-managed installs.
enum UpdateChecker {
    struct Release: Decodable {
        let tagName: String
        let htmlUrl: String
        let body: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlUrl = "html_url"
            case body
        }
    }

    static let repo = "vtaxiarchis/AgentPing"

    /// The newest release that is newer than the running version, once known.
    static private(set) var availableRelease: Release?

    static func currentVersion() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static func check(completion: @escaping (Result<Release, Error>) -> Void) {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            completion(.failure(URLError(.badURL)))
            return
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AgentPing", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error {
                completion(.failure(error))
                return
            }
            guard let data,
                  let release = try? JSONDecoder().decode(Release.self, from: data) else {
                completion(.failure(URLError(.cannotParseResponse)))
                return
            }
            completion(.success(release))
        }.resume()
    }

    /// Records whether `release` is newer than the running version.
    static func applyLatest(_ release: Release) -> Bool {
        let newer = Version.isNewer(release.tagName, than: currentVersion())
        availableRelease = newer ? release : nil
        return newer
    }
}
