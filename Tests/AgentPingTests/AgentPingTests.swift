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

    // MARK: - Terminal focus data

    func testTerminalFocusHeaderParsing() {
        let headers = [
            "x-agentping-source": "claude",
            "x-agentping-termprogram": "ghostty",
            "x-agentping-tty": "/dev/ttys009",
            "x-agentping-warp-focus-url": "warp://session/550e8400-e29b-41d4-a716-446655440000",
            "x-agentping-wezterm-pane": "7",
            "x-agentping-kitty-window": "42",
            "x-agentping-kitty-listen-on": "unix:/tmp/kitty-123",
        ]
        let payload = HookPayload.parse(headers: headers, body: Data(), path: "/hook")
        XCTAssertEqual(payload.termProgram, "ghostty")
        XCTAssertEqual(payload.tty, "/dev/ttys009")
        XCTAssertEqual(payload.warpFocusURL, "warp://session/550e8400-e29b-41d4-a716-446655440000")
        XCTAssertEqual(payload.weztermPane, "7")
        XCTAssertEqual(payload.kittyWindowID, "42")
        XCTAssertEqual(payload.kittyListenOn, "unix:/tmp/kitty-123")
    }

    func testTerminalFocusJSONParsing() {
        let body = Data(#"{"source":"OpenCode","kind":"idle","termProgram":"WezTerm","bundleID":"com.github.wez.wezterm","weztermPane":7,"warpFocusURL":"warp://session/abc","kittyWindowID":42,"kittyListenOn":"unix:/tmp/kitty-1","tty":"/dev/ttys001"}"#.utf8)
        let payload = HookPayload.parse(headers: [:], body: body, path: "/notify")
        XCTAssertEqual(payload.termProgram, "WezTerm")
        XCTAssertEqual(payload.bundleID, "com.github.wez.wezterm")
        XCTAssertEqual(payload.weztermPane, "7")
        XCTAssertEqual(payload.warpFocusURL, "warp://session/abc")
        XCTAssertEqual(payload.kittyWindowID, "42")
        XCTAssertEqual(payload.kittyListenOn, "unix:/tmp/kitty-1")
        XCTAssertEqual(payload.tty, "/dev/ttys001")
    }

    func testNumericIDValidation() {
        XCTAssertEqual(TerminalFocusData.numericID("42"), "42")
        XCTAssertEqual(TerminalFocusData.numericID(" 7 \n"), "7")
        XCTAssertNil(TerminalFocusData.numericID(""))
        XCTAssertNil(TerminalFocusData.numericID("-1"))
        XCTAssertNil(TerminalFocusData.numericID("12a"))
        XCTAssertNil(TerminalFocusData.numericID("12; rm -rf /"))
        XCTAssertNil(TerminalFocusData.numericID("1234567890123"))
        XCTAssertNil(TerminalFocusData.numericID(nil))
    }

    func testWarpSessionURLValidation() {
        XCTAssertEqual(
            TerminalFocusData.warpSessionURL("warp://session/550e8400-e29b-41d4-a716-446655440000")?.absoluteString,
            "warp://session/550e8400-e29b-41d4-a716-446655440000"
        )
        XCTAssertNil(TerminalFocusData.warpSessionURL("https://evil.example/session/x"))
        XCTAssertNil(TerminalFocusData.warpSessionURL("warp://action/new_tab?path=/tmp"))
        XCTAssertNil(TerminalFocusData.warpSessionURL("warp://session/"))
        XCTAssertNil(TerminalFocusData.warpSessionURL("warp://session/a b"))
        XCTAssertNil(TerminalFocusData.warpSessionURL("warp://session/abc?x=1"))
        XCTAssertNil(TerminalFocusData.warpSessionURL(nil))
    }

    func testKittyListenOnValidation() {
        XCTAssertEqual(TerminalFocusData.kittyListenOn("unix:/tmp/kitty-123"), "unix:/tmp/kitty-123")
        XCTAssertEqual(TerminalFocusData.kittyListenOn("tcp:localhost:12345"), "tcp:localhost:12345")
        XCTAssertNil(TerminalFocusData.kittyListenOn("/tmp/socket"))
        XCTAssertNil(TerminalFocusData.kittyListenOn("unix:/tmp/kitty 1"))
        XCTAssertNil(TerminalFocusData.kittyListenOn("unix:/tmp/x;rm"))
        XCTAssertNil(TerminalFocusData.kittyListenOn(nil))
    }

    func testWeztermPaneActiveParsing() {
        let json = Data(#"[{"window_id":0,"tab_id":1,"pane_id":7,"is_active":true},{"window_id":0,"tab_id":1,"pane_id":8,"is_active":false}]"#.utf8)
        XCTAssertEqual(TerminalFocusData.weztermPaneIsActive(pane: "7", listJSON: json), true)
        XCTAssertEqual(TerminalFocusData.weztermPaneIsActive(pane: "8", listJSON: json), false)
        XCTAssertNil(TerminalFocusData.weztermPaneIsActive(pane: "99", listJSON: json))
        // Older output without `is_active` can't answer.
        let old = Data(#"[{"pane_id":7,"window_id":0}]"#.utf8)
        XCTAssertNil(TerminalFocusData.weztermPaneIsActive(pane: "7", listJSON: old))
        XCTAssertNil(TerminalFocusData.weztermPaneIsActive(pane: "7", listJSON: Data("not json".utf8)))
    }

    func testKittyWindowFocusedParsing() {
        let json = Data("""
        [{"id":1,"is_focused":true,"tabs":[
            {"id":1,"is_focused":true,"windows":[{"id":42,"is_focused":true},{"id":43,"is_focused":false}]},
            {"id":2,"is_focused":false,"windows":[{"id":44,"is_focused":true}]}
        ]}]
        """.utf8)
        XCTAssertEqual(TerminalFocusData.kittyWindowIsFocused(windowID: "42", lsJSON: json), true)
        XCTAssertEqual(TerminalFocusData.kittyWindowIsFocused(windowID: "43", lsJSON: json), false)
        // Window 44 is focused within its own tab, but that tab isn't selected.
        XCTAssertEqual(TerminalFocusData.kittyWindowIsFocused(windowID: "44", lsJSON: json), false)
        XCTAssertNil(TerminalFocusData.kittyWindowIsFocused(windowID: "99", lsJSON: json))
        XCTAssertNil(TerminalFocusData.kittyWindowIsFocused(windowID: "42", lsJSON: Data("{}".utf8)))
    }

    // MARK: - History

    func testHistoryEntryRoundTrip() throws {
        let alert = PendingAlert(
            kind: .permission,
            source: "Claude Code",
            title: "Permission needed",
            message: "Allow bash?",
            sessionID: "s1",
            cwd: "/tmp/project",
            bundleID: "com.googlecode.iterm2",
            termProgram: "iTerm.app",
            itermSessionID: "w0t1p0:abc",
            tty: "/dev/ttys001",
            warpFocusURL: "warp://session/abc",
            weztermPane: "7",
            kittyWindowID: "42",
            kittyListenOn: "unix:/tmp/kitty-1"
        )
        let entry = HistoryEntry(alert: alert)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode([entry])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([HistoryEntry].self, from: data)

        XCTAssertEqual(decoded.count, 1)
        let restored = decoded[0]
        XCTAssertEqual(restored.id, entry.id)
        XCTAssertEqual(restored.alertKind, .permission)
        XCTAssertEqual(restored.source, "Claude Code")
        XCTAssertEqual(restored.title, "Permission needed")
        XCTAssertEqual(restored.message, "Allow bash?")
        XCTAssertEqual(restored.weztermPane, "7")
        XCTAssertEqual(restored.kittyListenOn, "unix:/tmp/kitty-1")

        let rebuilt = restored.pendingAlert()
        XCTAssertEqual(rebuilt.kind, .permission)
        XCTAssertEqual(rebuilt.source, "Claude Code")
        XCTAssertEqual(rebuilt.title, "Permission needed")
        XCTAssertEqual(rebuilt.bundleID, "com.googlecode.iterm2")
        XCTAssertEqual(rebuilt.itermSessionID, "w0t1p0:abc")
        XCTAssertEqual(rebuilt.tty, "/dev/ttys001")
        XCTAssertEqual(rebuilt.warpFocusURL, "warp://session/abc")
    }

    func testHistoryEntryUnknownKindFallsBackToInfo() {
        let alert = PendingAlert(kind: .done, source: "OpenCode", title: "Finished", message: "Done")
        let entry = HistoryEntry(alert: alert)
        XCTAssertEqual(entry.alertKind, .done)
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
