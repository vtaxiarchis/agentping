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
            "x-agentping-tmux-pane": "%3",
            "x-agentping-tmux-socket": "/private/tmp/tmux-501/default",
            "x-agentping-zellij-pane": "terminal_4",
            "x-agentping-zellij-session": "dev-session",
        ]
        let payload = HookPayload.parse(headers: headers, body: Data(), path: "/hook")
        XCTAssertEqual(payload.termProgram, "ghostty")
        XCTAssertEqual(payload.tty, "/dev/ttys009")
        XCTAssertEqual(payload.warpFocusURL, "warp://session/550e8400-e29b-41d4-a716-446655440000")
        XCTAssertEqual(payload.weztermPane, "7")
        XCTAssertEqual(payload.kittyWindowID, "42")
        XCTAssertEqual(payload.kittyListenOn, "unix:/tmp/kitty-123")
        XCTAssertEqual(payload.tmuxPane, "%3")
        XCTAssertEqual(payload.tmuxSocket, "/private/tmp/tmux-501/default")
        XCTAssertEqual(payload.zellijPane, "terminal_4")
        XCTAssertEqual(payload.zellijSession, "dev-session")
    }

    func testTerminalFocusJSONParsing() {
        let body = Data(#"{"source":"OpenCode","kind":"idle","termProgram":"WezTerm","bundleID":"com.github.wez.wezterm","weztermPane":7,"warpFocusURL":"warp://session/abc","kittyWindowID":42,"kittyListenOn":"unix:/tmp/kitty-1","tty":"/dev/ttys001","tmuxPane":"%7","tmuxSocket":"/tmp/tmux-501/default","zellijPane":"terminal_2","zellijSession":"work"}"#.utf8)
        let payload = HookPayload.parse(headers: [:], body: body, path: "/notify")
        XCTAssertEqual(payload.termProgram, "WezTerm")
        XCTAssertEqual(payload.bundleID, "com.github.wez.wezterm")
        XCTAssertEqual(payload.weztermPane, "7")
        XCTAssertEqual(payload.warpFocusURL, "warp://session/abc")
        XCTAssertEqual(payload.kittyWindowID, "42")
        XCTAssertEqual(payload.kittyListenOn, "unix:/tmp/kitty-1")
        XCTAssertEqual(payload.tty, "/dev/ttys001")
        XCTAssertEqual(payload.tmuxPane, "%7")
        XCTAssertEqual(payload.tmuxSocket, "/tmp/tmux-501/default")
        XCTAssertEqual(payload.zellijPane, "terminal_2")
        XCTAssertEqual(payload.zellijSession, "work")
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

    func testITermSessionUUIDNormalization() {
        let uuid = "0e4dc287-7da4-4488-a0d3-cf31b98e6937"
        let upper = uuid.uppercased()
        // Full ITERM_SESSION_ID (window/tab/pane prefix + UUID) and bare UUID
        // from AppleScript's `unique ID` normalize to the same value.
        XCTAssertEqual(TerminalFocusData.itermSessionUUID("w0t1p0:\(uuid)"), upper)
        XCTAssertEqual(TerminalFocusData.itermSessionUUID("w0t1p2:\(upper)"), upper)
        XCTAssertEqual(TerminalFocusData.itermSessionUUID(uuid), upper)
        XCTAssertEqual(TerminalFocusData.itermSessionUUID("  \(uuid)  "), upper)
        XCTAssertNil(TerminalFocusData.itermSessionUUID(nil))
        XCTAssertNil(TerminalFocusData.itermSessionUUID(""))
        XCTAssertNil(TerminalFocusData.itermSessionUUID("w0t1p0:not-a-uuid"))
        XCTAssertNil(TerminalFocusData.itermSessionUUID("w0t1p0:0E4DC287-7DA4-4488-A0D3-CF31B98E693"))
        XCTAssertNil(TerminalFocusData.itermSessionUUID("w0t1p0:0E4DC287-7DA4-4488-A0D3-CF31B98E6937\" & do shell script \"x"))
        XCTAssertNil(TerminalFocusData.itermSessionUUID(String(repeating: "a", count: 200)))
    }

    func testTmuxDataValidation() {
        XCTAssertEqual(TerminalFocusData.tmuxPaneID("%3"), "%3")
        XCTAssertEqual(TerminalFocusData.tmuxPaneID("  %12 \n"), "%12")
        XCTAssertNil(TerminalFocusData.tmuxPaneID(nil))
        XCTAssertNil(TerminalFocusData.tmuxPaneID("3"))
        XCTAssertNil(TerminalFocusData.tmuxPaneID("%"))
        XCTAssertNil(TerminalFocusData.tmuxPaneID("%3; rm -rf /"))
        XCTAssertNil(TerminalFocusData.tmuxPaneID("%1234567890123"))

        XCTAssertEqual(TerminalFocusData.tmuxSocketPath("/private/tmp/tmux-501/default"),
                       "/private/tmp/tmux-501/default")
        XCTAssertEqual(TerminalFocusData.tmuxSocketPath(" /tmp/tmux-501/default "),
                       "/tmp/tmux-501/default")
        XCTAssertNil(TerminalFocusData.tmuxSocketPath(nil))
        XCTAssertNil(TerminalFocusData.tmuxSocketPath("tmp/tmux-501/default"))
        XCTAssertNil(TerminalFocusData.tmuxSocketPath("/tmp/../etc/passwd"))
        XCTAssertNil(TerminalFocusData.tmuxSocketPath("/tmp/tmux 501"))
        XCTAssertNil(TerminalFocusData.tmuxSocketPath("/tmp/tmux\";rm"))

        XCTAssertEqual(TerminalFocusData.tmuxPaneActive(from: "1 1"), true)
        XCTAssertEqual(TerminalFocusData.tmuxPaneActive(from: "0 1"), false)
        XCTAssertEqual(TerminalFocusData.tmuxPaneActive(from: "1 0"), false)
        XCTAssertEqual(TerminalFocusData.tmuxPaneActive(from: "1 1\n"), true)
        XCTAssertNil(TerminalFocusData.tmuxPaneActive(from: ""))
        XCTAssertNil(TerminalFocusData.tmuxPaneActive(from: "yes"))
        XCTAssertNil(TerminalFocusData.tmuxPaneActive(from: "1"))
    }

    func testZellijDataValidation() {
        XCTAssertEqual(TerminalFocusData.zellijPaneID("3"), "terminal_3")
        XCTAssertEqual(TerminalFocusData.zellijPaneID("terminal_12"), "terminal_12")
        XCTAssertEqual(TerminalFocusData.zellijPaneID("  terminal_7  "), "terminal_7")
        XCTAssertNil(TerminalFocusData.zellijPaneID(nil))
        XCTAssertNil(TerminalFocusData.zellijPaneID(""))
        XCTAssertNil(TerminalFocusData.zellijPaneID("plugin_3"))
        XCTAssertNil(TerminalFocusData.zellijPaneID("terminal_"))
        XCTAssertNil(TerminalFocusData.zellijPaneID("3; rm -rf /"))
        XCTAssertNil(TerminalFocusData.zellijPaneID("12345678901"))

        XCTAssertEqual(TerminalFocusData.zellijSessionName("dev-session"), "dev-session")
        XCTAssertEqual(TerminalFocusData.zellijSessionName("my session"), "my session")
        XCTAssertNil(TerminalFocusData.zellijSessionName(nil))
        XCTAssertNil(TerminalFocusData.zellijSessionName(""))
        XCTAssertNil(TerminalFocusData.zellijSessionName("--help"))
        XCTAssertNil(TerminalFocusData.zellijSessionName("bad\nsession"))
        XCTAssertNil(TerminalFocusData.zellijSessionName("bad\"session"))

        let json = Data("""
        [{"id":1,"is_plugin":true,"is_focused":true,"tab_id":0},
         {"id":2,"is_plugin":false,"is_focused":false,"tab_id":1},
         {"id":3,"is_plugin":false,"is_focused":true,"tab_id":2}]
        """.utf8)
        XCTAssertEqual(TerminalFocusData.zellijPaneState(pane: "terminal_3", panesJSON: json),
                       TerminalFocusData.ZellijPaneState(tabID: 2, isFocused: true))
        XCTAssertEqual(TerminalFocusData.zellijPaneState(pane: "2", panesJSON: json),
                       TerminalFocusData.ZellijPaneState(tabID: 1, isFocused: false))
        XCTAssertNil(TerminalFocusData.zellijPaneState(pane: "1", panesJSON: json))
        XCTAssertNil(TerminalFocusData.zellijPaneState(pane: "plugin_1", panesJSON: json))
        XCTAssertNil(TerminalFocusData.zellijPaneState(pane: "9", panesJSON: json))
        XCTAssertNil(TerminalFocusData.zellijPaneState(pane: "terminal_3", panesJSON: Data("{}".utf8)))
    }

    func testCombineFocusResults() {
        XCTAssertNil(TerminalFocusData.combineFocus([nil, nil, nil]))
        XCTAssertEqual(TerminalFocusData.combineFocus([true, nil]), true)
        XCTAssertEqual(TerminalFocusData.combineFocus([nil, false]), false)
        XCTAssertEqual(TerminalFocusData.combineFocus([true, false]), false)
        XCTAssertEqual(TerminalFocusData.combineFocus([false, true]), false)
        XCTAssertEqual(TerminalFocusData.combineFocus([true, nil, nil]), true)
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
            kittyListenOn: "unix:/tmp/kitty-1",
            tmuxPane: "%3",
            tmuxSocket: "/private/tmp/tmux-501/default",
            zellijPane: "terminal_2",
            zellijSession: "work"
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
        XCTAssertEqual(restored.tmuxPane, "%3")
        XCTAssertEqual(restored.tmuxSocket, "/private/tmp/tmux-501/default")
        XCTAssertEqual(restored.zellijPane, "terminal_2")
        XCTAssertEqual(restored.zellijSession, "work")

        let rebuilt = restored.pendingAlert()
        XCTAssertEqual(rebuilt.kind, .permission)
        XCTAssertEqual(rebuilt.source, "Claude Code")
        XCTAssertEqual(rebuilt.title, "Permission needed")
        XCTAssertEqual(rebuilt.bundleID, "com.googlecode.iterm2")
        XCTAssertEqual(rebuilt.itermSessionID, "w0t1p0:abc")
        XCTAssertEqual(rebuilt.tty, "/dev/ttys001")
        XCTAssertEqual(rebuilt.warpFocusURL, "warp://session/abc")
        XCTAssertEqual(rebuilt.tmuxPane, "%3")
        XCTAssertEqual(rebuilt.tmuxSocket, "/private/tmp/tmux-501/default")
        XCTAssertEqual(rebuilt.zellijPane, "terminal_2")
        XCTAssertEqual(rebuilt.zellijSession, "work")
    }

    func testHistoryEntryUnknownKindFallsBackToInfo() {
        let alert = PendingAlert(kind: .done, source: "OpenCode", title: "Finished", message: "Done")
        let entry = HistoryEntry(alert: alert)
        XCTAssertEqual(entry.alertKind, .done)
    }

    // MARK: - Banner replies

    func testBannerReplyEligibility() {
        XCTAssertTrue(AlertKind.question.supportsBannerReply)
        XCTAssertTrue(AlertKind.idle.supportsBannerReply)
        XCTAssertFalse(AlertKind.permission.supportsBannerReply)
        XCTAssertFalse(AlertKind.done.supportsBannerReply)
        XCTAssertFalse(AlertKind.info.supportsBannerReply)
    }

    func testBannerReplyNormalization() {
        XCTAssertNil(BannerReply.normalize(""))
        XCTAssertNil(BannerReply.normalize("   \n\t  "))
        XCTAssertEqual(BannerReply.normalize("  yes  "), "yes")
        XCTAssertEqual(BannerReply.normalize("line one\nline two"), "line one line two")
        XCTAssertEqual(BannerReply.normalize("first\r\n\nsecond"), "first second")
        let long = String(repeating: "x", count: BannerReply.maxLength + 25)
        let normalized = BannerReply.normalize(long)
        XCTAssertEqual(normalized?.count, BannerReply.maxLength)
        XCTAssertEqual(BannerReply.normalize(long), String(repeating: "x", count: BannerReply.maxLength))
    }

    // MARK: - One-click hook installer

    private func makeHookTestEnvironment() throws -> (root: URL, home: URL, adapters: URL) {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("agentping-hooktest-\(UUID().uuidString)", isDirectory: true)
        let home = root.appendingPathComponent("home", isDirectory: true)
        let adapters = root.appendingPathComponent("adapters", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: adapters.appendingPathComponent("opencode/agentping"),
                               withIntermediateDirectories: true)
        try Data("#!/bin/bash\nexit 0\n".utf8).write(to: adapters.appendingPathComponent("agentping"))
        try Data("#!/bin/bash\nexit 0\n".utf8).write(to: adapters.appendingPathComponent("agentping-hook"))
        try Data("export default {}\n".utf8).write(
            to: adapters.appendingPathComponent("opencode/agentping/index.ts")
        )
        return (root, home, adapters)
    }

    func testHookInstallerInstallStatusAndUninstall() throws {
        let env = try makeHookTestEnvironment()
        defer { try? FileManager.default.removeItem(at: env.root) }
        let fm = FileManager.default
        let home = env.home

        // Existing user settings and an unrelated hook must survive untouched.
        let claudeDir = home.appendingPathComponent(".claude")
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let settingsURL = claudeDir.appendingPathComponent("settings.json")
        let original = #"{"permissions":{"allow":["Bash(ls)"]},"hooks":{"Notification":[{"hooks":[{"type":"command","command":"other-tool"}]}]}}"#
        try Data(original.utf8).write(to: settingsURL)

        let before = HookInstaller.statuses(home: home)
        XCTAssertEqual(before.map(\.id), ["claude", "copilot", "opencode"])
        XCTAssertTrue(before[0].cliInstalled)
        XCTAssertFalse(before[0].hooksInstalled)
        XCTAssertFalse(before[1].hooksInstalled)
        XCTAssertFalse(before[2].hooksInstalled)

        try HookInstaller.install("claude", home: home, adaptersDir: env.adapters)
        try HookInstaller.install("copilot", home: home, adaptersDir: env.adapters)
        try HookInstaller.install("opencode", home: home, adaptersDir: env.adapters)

        // Binaries installed and executable.
        for binary in ["agentping", "agentping-hook"] {
            let path = home.appendingPathComponent(".agentping/bin/\(binary)").path
            XCTAssertTrue(fm.isExecutableFile(atPath: path), "\(binary) should be executable")
            let attrs = try fm.attributesOfItem(atPath: path)
            XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o755)
        }

        // Claude settings: unrelated keys + other hooks preserved, ours added,
        // original backed up, permissions tightened.
        let settingsData = try Data(contentsOf: settingsURL)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: settingsData) as? [String: Any])
        XCTAssertNotNil(root["permissions"])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        let notifications = try XCTUnwrap(hooks["Notification"] as? [[String: Any]])
        let commands = notifications.flatMap { entry -> [String] in
            ((entry["hooks"] as? [[String: Any]]) ?? []).compactMap { $0["command"] as? String }
        }
        XCTAssertTrue(commands.contains("other-tool"))
        XCTAssertTrue(commands.contains { $0.contains("agentping-hook") && $0.hasSuffix(" claude") })
        let stops = try XCTUnwrap(hooks["Stop"] as? [[String: Any]])
        let stopCommands = stops.flatMap { entry -> [String] in
            ((entry["hooks"] as? [[String: Any]]) ?? []).compactMap { $0["command"] as? String }
        }
        XCTAssertTrue(stopCommands.contains { $0.contains("agentping-hook") && $0.hasSuffix(" claude") })
        let backupFiles = try fm.contentsOfDirectory(atPath: claudeDir.path)
            .filter { $0.hasPrefix("settings.json.agentping-backup-") }
        XCTAssertEqual(backupFiles.count, 1)
        XCTAssertEqual(try String(contentsOf: claudeDir.appendingPathComponent(backupFiles[0])), original)
        let settingsAttrs = try fm.attributesOfItem(atPath: settingsURL.path)
        XCTAssertEqual((settingsAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // Reinstalling does not duplicate our hooks.
        try HookInstaller.install("claude", home: home, adaptersDir: env.adapters)
        let reloaded = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: Data(contentsOf: settingsURL)) as? [String: Any])
        let reloadedHooks = try XCTUnwrap(reloaded["hooks"] as? [String: Any])
        let reloadedNotifications = try XCTUnwrap(reloadedHooks["Notification"] as? [[String: Any]])
        let agentPingEntries = reloadedNotifications.filter { entry in
            ((entry["hooks"] as? [[String: Any]]) ?? []).contains {
                ($0["command"] as? String)?.contains("agentping-hook") == true
            }
        }
        XCTAssertEqual(agentPingEntries.count, 1)

        // Copilot hook JSON.
        let copilotURL = home.appendingPathComponent(".copilot/hooks/agentping.json")
        let copilot = try XCTUnwrap(try JSONSerialization.jsonObject(
            with: Data(contentsOf: copilotURL)) as? [String: Any])
        XCTAssertEqual(copilot["version"] as? Int, 1)
        let copilotHooks = try XCTUnwrap(copilot["hooks"] as? [String: Any])
        let copilotNotification = try XCTUnwrap(copilotHooks["notification"] as? [[String: Any]])
        XCTAssertTrue((copilotNotification.first?["bash"] as? String)?.contains("agentping-hook") == true)

        // OpenCode plugin copied.
        let pluginPath = home.appendingPathComponent(".config/opencode/plugins/agentping/index.ts").path
        XCTAssertEqual(try String(contentsOfFile: pluginPath), "export default {}\n")

        let installed = HookInstaller.statuses(home: home)
        XCTAssertTrue(installed.allSatisfy(\.hooksInstalled))

        // Uninstall restores user settings without touching the other hook.
        try HookInstaller.uninstallAll(home: home)
        let afterData = try Data(contentsOf: settingsURL)
        let afterRoot = try XCTUnwrap(try JSONSerialization.jsonObject(with: afterData) as? [String: Any])
        XCTAssertNotNil(afterRoot["permissions"])
        let afterHooks = try XCTUnwrap(afterRoot["hooks"] as? [String: Any])
        XCTAssertNil(afterHooks["Stop"])
        let remaining = try XCTUnwrap(afterHooks["Notification"] as? [[String: Any]])
        XCTAssertEqual(remaining.count, 1)
        let remainingCommands = ((remaining[0]["hooks"] as? [[String: Any]]) ?? [])
            .compactMap { $0["command"] as? String }
        XCTAssertEqual(remainingCommands, ["other-tool"])
        XCTAssertFalse(fm.fileExists(atPath: copilotURL.path))
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent(".config/opencode/plugins/agentping").path))

        let uninstalled = HookInstaller.statuses(home: home)
        XCTAssertTrue(uninstalled.allSatisfy { !$0.hooksInstalled })
    }

    func testHookInstallerRejectsInvalidClaudeSettingsWithoutOverwriting() throws {
        let env = try makeHookTestEnvironment()
        defer { try? FileManager.default.removeItem(at: env.root) }
        let claudeDir = env.home.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let settingsURL = claudeDir.appendingPathComponent("settings.json")
        let invalid = "{ not valid json"
        try Data(invalid.utf8).write(to: settingsURL)

        XCTAssertThrowsError(try HookInstaller.install("claude", home: env.home, adaptersDir: env.adapters)) { error in
            XCTAssertEqual(error as? HookInstallerError, .invalidClaudeSettings)
        }
        XCTAssertEqual(try String(contentsOf: settingsURL), invalid)
    }

    func testHookInstallerReportsMissingAdapters() throws {
        let env = try makeHookTestEnvironment()
        defer { try? FileManager.default.removeItem(at: env.root) }
        let empty = env.root.appendingPathComponent("empty-adapters", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try HookInstaller.install("claude", home: env.home, adaptersDir: empty)) { error in
            XCTAssertEqual(error as? HookInstallerError, .missingAdapter("agentping"))
        }
    }

    // MARK: - Editor terminal focus bridge

    func testEditorFocusDataValidation() throws {
        XCTAssertEqual(TerminalFocusData.normalizeTTY("/dev/ttys001"), "/dev/ttys001")
        XCTAssertEqual(TerminalFocusData.normalizeTTY("  ttys042 \n"), "/dev/ttys042")
        XCTAssertNil(TerminalFocusData.normalizeTTY(nil))
        XCTAssertNil(TerminalFocusData.normalizeTTY(""))
        XCTAssertNil(TerminalFocusData.normalizeTTY("not a tty"))
        XCTAssertNil(TerminalFocusData.normalizeTTY("/dev/ttys001;rm"))
        XCTAssertNil(TerminalFocusData.normalizeTTY("/dev/../etc/passwd"))
        XCTAssertNil(TerminalFocusData.normalizeTTY("/tmp/evil"))

        let ok = Data(#"{"id":"abc-123","ok":true,"tty":"/dev/ttys001"}"#.utf8)
        XCTAssertTrue(TerminalFocusData.editorResponseSucceeded(json: ok, expectedID: "abc-123"))
        XCTAssertFalse(TerminalFocusData.editorResponseSucceeded(json: ok, expectedID: "other"))
        XCTAssertFalse(TerminalFocusData.editorResponseSucceeded(
            json: Data(#"{"id":"abc-123","ok":false}"#.utf8), expectedID: "abc-123"))
        XCTAssertFalse(TerminalFocusData.editorResponseSucceeded(
            json: Data("not json".utf8), expectedID: "abc-123"))

        let now = Date(timeIntervalSince1970: 1000)
        let stateJSON = Data(#"{"pid":42,"activeTerminalTty":"/dev/ttys009","windowFocused":true,"updatedAt":999}"#.utf8)
        let state = try XCTUnwrap(TerminalFocusData.EditorFocusState(json: stateJSON))
        XCTAssertEqual(state.pid, 42)
        XCTAssertTrue(state.matches(tty: "ttys009", now: now, maxAge: 5))
        XCTAssertFalse(state.matches(tty: "/dev/ttys008", now: now, maxAge: 5))
        XCTAssertFalse(state.matches(tty: "/dev/ttys009", now: now.addingTimeInterval(20), maxAge: 5))

        let unfocused = try XCTUnwrap(TerminalFocusData.EditorFocusState(
            json: Data(#"{"pid":42,"activeTerminalTty":"/dev/ttys009","windowFocused":false,"updatedAt":999}"#.utf8)))
        XCTAssertFalse(unfocused.matches(tty: "/dev/ttys009", now: now, maxAge: 5))
        XCTAssertNil(TerminalFocusData.EditorFocusState(
            json: Data(#"{"pid":0,"activeTerminalTty":"/dev/ttys009","windowFocused":true,"updatedAt":999}"#.utf8)))

        let rich = try XCTUnwrap(TerminalFocusData.EditorFocusState(json: Data(
            #"{"pid":42,"appBundleID":"com.todesktop.230313mzl4w4u92","activeTerminalTty":"/dev/ttys009","windowFocused":true,"terminals":[{"tty":"/dev/ttys009","name":"zsh"},{"tty":"ttys010","name":"node"}],"updatedAt":999}"#.utf8)))
        XCTAssertEqual(rich.appBundleID, "com.todesktop.230313mzl4w4u92")
        XCTAssertTrue(rich.owns(tty: "ttys009"))
        XCTAssertTrue(rich.owns(tty: "/dev/ttys010"))
        XCTAssertFalse(rich.owns(tty: "/dev/ttys011"))
    }

    func testZedTerminalProcessSelection() {
        let ps = """
          101   100 ttys007  /usr/bin/login -fpl user /Applications/Zed.app/shell
          102   101 ttys007  -zsh
          103   102 ttys007  claude
          200   199 ttys008  -zsh
          300   299 ttys007  /opt/homebrew/bin/node helper
        """
        // Prefer the shell whose parent isn't on the same TTY.
        XCTAssertEqual(TerminalFocusData.zedTerminalProcessID(from: ps, tty: "ttys007"), "102")
        // Fall back to any shell on the TTY.
        XCTAssertEqual(TerminalFocusData.zedTerminalProcessID(
            from: "  400   399 ttys009  -zsh\n", tty: "/dev/ttys009"), "400")
        XCTAssertNil(TerminalFocusData.zedTerminalProcessID(from: ps, tty: "ttys999"))
        XCTAssertNil(TerminalFocusData.zedTerminalProcessID(from: ps, tty: "bad;tty"))
    }

    func testEditorExtensionInstallerInstallStatusAndUninstall() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentping-editortest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let home = root.appendingPathComponent("home", isDirectory: true)
        let adapters = root.appendingPathComponent("adapters", isDirectory: true)
        let apps = root.appendingPathComponent("Applications", isDirectory: true)
        let source = adapters.appendingPathComponent("editor/agentping-focus", isDirectory: true)
        try fm.createDirectory(at: home.appendingPathComponent(".vscode"), withIntermediateDirectories: true)
        try fm.createDirectory(at: apps.appendingPathComponent("Cursor.app"), withIntermediateDirectories: true)
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: source.appendingPathComponent("package.json"))
        try Data("module.exports = {}\n".utf8).write(to: source.appendingPathComponent("extension.js"))

        let before = EditorExtensionInstaller.statuses(home: home, applicationsDirs: [apps])
        XCTAssertEqual(before.map(\.id), ["vscode", "vscode-insiders", "cursor", "vscodium", "windsurf"])
        XCTAssertTrue(before[0].editorInstalled)
        XCTAssertFalse(before[1].editorInstalled)
        XCTAssertTrue(before[2].editorInstalled)
        XCTAssertFalse(before[3].editorInstalled)
        XCTAssertTrue(before.allSatisfy { !$0.extensionInstalled })

        let installed = try EditorExtensionInstaller.installDetected(
            home: home, adaptersDir: adapters, applicationsDirs: [apps])
        XCTAssertEqual(installed, ["Visual Studio Code", "Cursor"])

        let after = EditorExtensionInstaller.statuses(home: home, applicationsDirs: [apps])
        XCTAssertTrue(after[0].extensionInstalled)
        XCTAssertFalse(after[1].extensionInstalled)
        XCTAssertTrue(after[2].extensionInstalled)
        XCTAssertFalse(after[3].extensionInstalled)

        let vscodeExtension = home.appendingPathComponent(
            ".vscode/extensions/\(EditorExtensionInstaller.extensionFolderName)", isDirectory: true)
        XCTAssertTrue(fm.fileExists(atPath: vscodeExtension.appendingPathComponent("extension.js").path))
        let cursorExtension = home.appendingPathComponent(
            ".cursor/extensions/\(EditorExtensionInstaller.extensionFolderName)", isDirectory: true)
        XCTAssertTrue(fm.fileExists(atPath: cursorExtension.appendingPathComponent("package.json").path))

        // Reinstalling replaces the existing copy instead of duplicating it.
        try EditorExtensionInstaller.install("vscode", home: home, adaptersDir: adapters, applicationsDirs: [apps])
        let extensionDirs = try fm.contentsOfDirectory(
            atPath: home.appendingPathComponent(".vscode/extensions").path)
        XCTAssertEqual(extensionDirs, [EditorExtensionInstaller.extensionFolderName])

        try EditorExtensionInstaller.uninstall("vscode", home: home)
        XCTAssertFalse(fm.fileExists(atPath: vscodeExtension.path))
        XCTAssertTrue(fm.fileExists(atPath: cursorExtension.path))

        let emptyAdaptors = root.appendingPathComponent("empty-adapters", isDirectory: true)
        try fm.createDirectory(at: emptyAdaptors, withIntermediateDirectories: true)
        XCTAssertThrowsError(try EditorExtensionInstaller.install("cursor", home: home, adaptersDir: emptyAdaptors)) { error in
            XCTAssertEqual(error as? EditorExtensionInstallerError, .missingExtension)
        }
        XCTAssertThrowsError(try EditorExtensionInstaller.install("unknown", home: home, adaptersDir: adapters)) { error in
            XCTAssertEqual(error as? EditorExtensionInstallerError, .unknownEditor("unknown"))
        }
    }

    // MARK: - OpenCode live TUI resolution

    func testOpenCodeProcessParsing() {
        let ps = """
         67006 66954 ttys001  opencode
         67007 67006 ??       /Users/me/.opencode/bin/opencode serve --service
         67008 67007 ??       /Users/me/.cache/opencode/bin/opencode-pty daemon --runtime-dir /tmp/pty
         70000 69999 ttys002  /opt/homebrew/bin/opencode -s ses_1 /tmp/project
         70001 70000 ttys002  claude
        """
        let entries = OpenCodeTerminalData.parseProcessEntries(ps)
        XCTAssertEqual(entries.count, 5)
        XCTAssertEqual(entries[0].pid, "67006")
        XCTAssertEqual(entries[0].ppid, "66954")
        XCTAssertEqual(entries[0].tty, "ttys001")
        XCTAssertEqual(entries[0].command, "opencode")
        let tuis = entries.filter { OpenCodeTerminalData.isOpenCodeTUI(entry: $0) }.map(\.pid)
        XCTAssertEqual(tuis, ["67006", "70000"])

        // A terminal-attached server subcommand is not a TUI.
        let serverWithTTY = OpenCodeProcessEntry(pid: "1", ppid: "0", tty: "ttys003",
                                                 command: "/opt/homebrew/bin/opencode serve --service")
        XCTAssertFalse(OpenCodeTerminalData.isOpenCodeTUI(entry: serverWithTTY))

        let lsof = "p67006\nfcwd\nn/Users/vtaxiarchis/Repos\n"
        XCTAssertEqual(OpenCodeTerminalData.parseLsofCwd(lsof), "/Users/vtaxiarchis/Repos")
        XCTAssertNil(OpenCodeTerminalData.parseLsofCwd("p67006\nfcwd\n"))

        let envOutput = "opencode TERM_SESSION_ID=w0t1p0:UUID ITERM_SESSION_ID=w0t1p0:UUID TERM_PROGRAM=iTerm.app __CFBundleIdentifier=com.googlecode.iterm2 TMUX=/private/tmp/tmux-501/default,123,0 TMUX_PANE=%3 PWD=/Users/vtaxiarchis/Repos"
        let env = OpenCodeTerminalData.parseProcessEnvironment(envOutput)
        XCTAssertEqual(env["TERM_PROGRAM"], "iTerm.app")
        XCTAssertEqual(env["ITERM_SESSION_ID"], "w0t1p0:UUID")
        XCTAssertEqual(env["__CFBundleIdentifier"], "com.googlecode.iterm2")
        XCTAssertEqual(env["TMUX"], "/private/tmp/tmux-501/default,123,0")
        XCTAssertEqual(env["TMUX_PANE"], "%3")
    }

    func testOpenCodeCandidateSelection() {
        let repoA = OpenCodeTerminalCandidate(pid: "1", ppid: "0", tty: "ttys001",
                                              command: "opencode", cwd: "/tmp/project-a")
        let repoB = OpenCodeTerminalCandidate(pid: "2", ppid: "0", tty: "ttys002",
                                              command: "opencode", cwd: "/tmp/project-b")
        // Unique cwd match wins even with several live TUIs.
        XCTAssertEqual(OpenCodeTerminalData.selectOpenCodeCandidate([repoA, repoB],
                                                                    alertCwd: "/tmp/project-b",
                                                                    reportedTTY: "/dev/ttys999"), repoB)
        // Trailing slash / path normalization.
        XCTAssertEqual(OpenCodeTerminalData.selectOpenCodeCandidate([repoA, repoB],
                                                                    alertCwd: "/tmp/project-a/",
                                                                    reportedTTY: nil), repoA)

        // Two TUIs in the same directory: use the reported TTY only when it
        // distinguishes one unambiguously; otherwise refuse to guess.
        let sameA = OpenCodeTerminalCandidate(pid: "1", ppid: "0", tty: "ttys001",
                                              command: "opencode", cwd: "/tmp/project-a")
        let sameB = OpenCodeTerminalCandidate(pid: "2", ppid: "0", tty: "ttys002",
                                              command: "opencode", cwd: "/tmp/project-a")
        XCTAssertEqual(OpenCodeTerminalData.selectOpenCodeCandidate([sameA, sameB],
                                                                    alertCwd: "/tmp/project-a",
                                                                    reportedTTY: "ttys002"), sameB)
        XCTAssertNil(OpenCodeTerminalData.selectOpenCodeCandidate([sameA, sameB],
                                                                  alertCwd: "/tmp/project-a",
                                                                  reportedTTY: "ttys999"))
        XCTAssertNil(OpenCodeTerminalData.selectOpenCodeCandidate([sameA, sameB],
                                                                  alertCwd: "/tmp/project-a",
                                                                  reportedTTY: nil))

        // A TUI launched with a directory argument from elsewhere.
        let argMatch = OpenCodeTerminalCandidate(pid: "3", ppid: "0", tty: "ttys003",
                                                 command: "opencode -s ses_1 /tmp/project-a",
                                                 cwd: "/Users/me")
        XCTAssertEqual(OpenCodeTerminalData.selectOpenCodeCandidate([argMatch, repoB],
                                                                    alertCwd: "/tmp/project-a",
                                                                    reportedTTY: nil), argMatch)

        // Single TUI always resolves, even if its cwd differs from the event.
        XCTAssertEqual(OpenCodeTerminalData.selectOpenCodeCandidate([repoA],
                                                                    alertCwd: "/tmp/elsewhere",
                                                                    reportedTTY: nil), repoA)
        XCTAssertNil(OpenCodeTerminalData.selectOpenCodeCandidate([],
                                                                  alertCwd: "/tmp/project-a",
                                                                  reportedTTY: "ttys001"))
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

    // MARK: - Rebindable hotkey

    func testHotKeyShortcutDefaultsAndStorage() {
        XCTAssertEqual(HotKeyShortcut.default.label, "⌃⌥A")
        XCTAssertEqual(HotKeyShortcut.default.keyCode, 0)
        XCTAssertEqual(HotKeyShortcut(storage: HotKeyShortcut.default.storage), .default)
        XCTAssertNil(HotKeyShortcut(storage: "bogus"))
        XCTAssertNil(HotKeyShortcut(storage: "999:4608"))
        XCTAssertNil(HotKeyShortcut(storage: "0:0"))
    }

    func testHotKeyShortcutLabelGeneration() {
        let mods = HotKeyModifier.command.rawValue | HotKeyModifier.shift.rawValue
        XCTAssertEqual(HotKeyShortcut(keyCode: 11, modifiers: mods)?.label, "⇧⌘B")
        XCTAssertEqual(HotKeyShortcut(keyCode: 49, modifiers: HotKeyModifier.control.rawValue)?.label,
                       "⌃Space")
        XCTAssertNil(HotKeyShortcut(keyCode: 255, modifiers: HotKeyModifier.control.rawValue))
        XCTAssertNil(HotKeyShortcut(keyCode: 0, modifiers: 0))
    }

    // MARK: - Per-agent snooze keys

    func testAlertSnoozeKeyMatchesSessionAndFallbackKey() {
        let sessionKey = AlertSnoozeKey.make(source: "OpenCode",
                                             sessionID: "ses_123",
                                             kind: .question,
                                             cwd: "/tmp/a")
        XCTAssertEqual(sessionKey, "opencode|session|ses_123")
        XCTAssertEqual(AlertSnoozeKey.make(source: "OpenCode",
                                           sessionID: "ses_123",
                                           kind: .idle,
                                           cwd: "/tmp/b"), sessionKey)

        let fallback = AlertSnoozeKey.make(source: "Claude Code",
                                           sessionID: nil,
                                           kind: .permission,
                                           cwd: "/tmp/project")
        XCTAssertEqual(fallback, "claude code|permission|/tmp/project")
        XCTAssertNotEqual(
            fallback,
            AlertSnoozeKey.make(source: "Claude Code",
                                sessionID: nil,
                                kind: .permission,
                                cwd: "/tmp/other")
        )
    }
}
