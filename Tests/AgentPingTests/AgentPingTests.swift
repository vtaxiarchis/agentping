import XCTest
@testable import AgentPingCore

final class AgentPingTests: XCTestCase {

    // MARK: - AlertKind mapping

    func testAlertKindMapping() {
        XCTAssertEqual(AlertKind.fromToken("permission_prompt"), .permission)
        XCTAssertEqual(AlertKind.fromToken("permission.asked"), .permission)
        XCTAssertEqual(AlertKind.fromToken("idle_prompt"), .idle)
        XCTAssertEqual(AlertKind.fromToken("session.idle"), .idle)
        XCTAssertEqual(AlertKind.fromToken("agent_completed"), .done)
        XCTAssertEqual(AlertKind.fromToken("session.execution.succeeded"), .idle)
        XCTAssertEqual(AlertKind.fromToken("elicitation_dialog"), .question)
        XCTAssertEqual(AlertKind.fromToken("agent_needs_input"), .question)
        XCTAssertEqual(AlertKind.fromToken("totally-unknown"), .info)
    }

    // MARK: - Hook payload parsing

    func testClaudeNotificationParsing() {
        let body = Data(#"{"session_id":"abc","cwd":"/tmp","hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs permission"}"#.utf8)
        let payload = HookPayload.parse(headers: ["x-agentping-source": "claude"], body: body, path: "/hook")
        XCTAssertEqual(payload.source, "Claude Code")
        XCTAssertEqual(payload.kind, .permission)
        XCTAssertEqual(payload.sessionID, "abc")
        XCTAssertEqual(payload.cwd, "/tmp")
        XCTAssertEqual(payload.message, "Claude needs permission")
    }

    func testClaudeStopParsing() {
        let body = Data(#"{"session_id":"abc","hook_event_name":"Stop","transcript_path":"/tmp/foo.jsonl"}"#.utf8)
        let payload = HookPayload.parse(headers: ["x-agentping-source": "claude"], body: body, path: "/hook")
        XCTAssertEqual(payload.kind, .done)
        XCTAssertEqual(payload.transcriptPath, "/tmp/foo.jsonl")
    }

    func testCopilotAgentStopParsing() {
        let body = Data(#"{"sessionId":"abc","stopReason":"end_turn","transcriptPath":"/tmp/events.jsonl"}"#.utf8)
        let payload = HookPayload.parse(headers: ["x-agentping-source": "copilot"], body: body, path: "/hook")
        XCTAssertEqual(payload.source, "Copilot CLI")
        XCTAssertEqual(payload.kind, .done)
        XCTAssertEqual(payload.sessionID, "abc")
        XCTAssertEqual(payload.transcriptPath, "/tmp/events.jsonl")
    }

    func testFlatSchemaParsing() {
        let body = Data(#"{"source":"OpenCode","kind":"idle","message":"Finished","sessionID":"s1"}"#.utf8)
        let payload = HookPayload.parse(headers: [:], body: body, path: "/notify")
        XCTAssertEqual(payload.source, "OpenCode")
        XCTAssertEqual(payload.kind, .idle)
        XCTAssertEqual(payload.sessionID, "s1")
    }

    // MARK: - First-line formatting

    func testFirstLineStripsMarkdown() {
        XCTAssertEqual(TranscriptExtractor.firstLine(of: "# Result\n\nBody"), "Result")
        XCTAssertEqual(TranscriptExtractor.firstLine(of: "```\ncode\n```"), "code")
        XCTAssertEqual(TranscriptExtractor.firstLine(of: "  \n\n  hello  \nworld"), "hello")
    }

    func testFirstLineTruncates() {
        let long = String(repeating: "a", count: 300)
        XCTAssertEqual(TranscriptExtractor.firstLine(of: long), String(repeating: "a", count: 140) + "…")
    }

    // MARK: - Transcript extraction

    func testTranscriptExtraction() throws {
        let dir = NSTemporaryDirectory() + ".claude/"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let path = dir + "session.jsonl"
        let jsonl = """
        {"type":"user","message":{"content":[{"type":"text","text":"hi"}]},"sessionId":"s1"}
        {"type":"assistant","message":{"content":[{"type":"text","text":"Hello there"}]},"sessionId":"s1"}
        """
        try jsonl.write(toFile: path, atomically: true, encoding: .utf8)

        XCTAssertEqual(TranscriptExtractor.lastAnswerText(from: path), "Hello there")
    }

    func testCopilotTranscriptExtraction() throws {
        let dir = NSTemporaryDirectory() + ".copilot/"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }

        let path = dir + "events.jsonl"
        let jsonl = """
        {"type":"user.message","data":{"content":"hi"},"sessionId":"s1"}
        {"type":"assistant.message","data":{"content":"Copilot says hi"},"sessionId":"s1"}
        """
        try jsonl.write(toFile: path, atomically: true, encoding: .utf8)

        XCTAssertEqual(TranscriptExtractor.lastAnswerText(from: path), "Copilot says hi")
    }

    func testTranscriptPathIsRestricted() {
        // Arbitrary paths must not be readable.
        XCTAssertNil(TranscriptExtractor.lastAnswerText(from: "/etc/passwd"))
        XCTAssertNil(TranscriptExtractor.lastAnswerText(from: "/Users/nobody/.ssh/id_rsa"))
    }

    // MARK: - Version comparison

    func testVersionIsNewer() {
        // Simple bumps.
        XCTAssertTrue(Version.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(Version.isNewer("1.1.0", than: "1.0.0"))
        XCTAssertTrue(Version.isNewer("2.0.0", than: "1.9.9"))
        // Leading "v"/"V" tags.
        XCTAssertTrue(Version.isNewer("v1.1.0", than: "1.0.0"))
        XCTAssertTrue(Version.isNewer("V1.1.0", than: "v1.0.0"))
        // Multi-digit segments.
        XCTAssertTrue(Version.isNewer("1.0.10", than: "1.0.9"))
    }

    func testVersionNotNewer() {
        XCTAssertFalse(Version.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(Version.isNewer("v1.0.0", than: "1.0.0"))
        XCTAssertFalse(Version.isNewer("0.9.9", than: "1.0.0"))
        XCTAssertFalse(Version.isNewer("1.0.0", than: "1.0.1"))
    }

    func testVersionSegmentPadding() {
        // Missing trailing segments are treated as zero.
        XCTAssertFalse(Version.isNewer("1.0", than: "1.0.0"))
        XCTAssertTrue(Version.isNewer("1.0.0.1", than: "1.0.0"))
        // Whitespace and junk are tolerated.
        XCTAssertFalse(Version.isNewer("  v1.0.0 ", than: "1.0.0"))
    }

    // MARK: - Contrast

    func testContrastRatioKnownValues() {
        // Black on white is the maximum 21:1; identical colours are 1:1.
        XCTAssertEqual(Contrast.ratio(.black, .white), 21, accuracy: 0.01)
        XCTAssertEqual(Contrast.ratio(.white, .white), 1, accuracy: 0.001)
        // The better of black/white is always at least ~4.58:1 for any colour.
        let mid = Contrast.RGB(r: 0.42, g: 0.42, b: 0.42)
        let best = max(Contrast.ratio(mid, .white), Contrast.ratio(mid, .black))
        XCTAssertGreaterThanOrEqual(best, 4.58)
    }

    func testRandomColorsReachTarget() {
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(UInt64(1) << 53)
        }
        for _ in 0..<200 {
            let color = Contrast.RGB(r: next(), g: next(), b: next())
            let fixed = Contrast.darkened(color, minRatio: 4.5)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(fixed, .white), 4.5 - 1e-6)
            // Darkening preserves hue: channels keep their ordering.
            if color.r >= color.g && color.g >= color.b {
                XCTAssertTrue(fixed.r >= fixed.g && fixed.g >= fixed.b)
            }
        }
    }

    func testAlreadyContrastingColorIsUnchanged() {
        // Pure black already has ample contrast with white and stays put.
        XCTAssertEqual(Contrast.darkened(.black, minRatio: 4.5), .black)
        XCTAssertEqual(Contrast.darkened(Contrast.RGB(r: 0, g: 0, b: 0.3), minRatio: 4.5),
                       Contrast.RGB(r: 0, g: 0, b: 0.3))
    }
}
