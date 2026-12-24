import XCTest
@testable import SkillShell
@testable import SkillShellCore

@MainActor
final class SessionTests: TemporaryFolderTestCase {
    private func model(_ script: String) throws -> RunModel {
        let claude = try fakeClaude(script)
        let run = RunModel(skill: try skill(), storage: storage, locate: { claude })
        run.values["request"] = .text("お願い")
        return run
    }

    func testQuestionThenResultThenFollowUp() async throws {
        let run = try model("""
            ready
            say '{"type":"control_request","request_id":"q1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"誰に？","header":"h","options":[{"label":"家族","description":"d"}],"multiSelect":false}]}}}'
            next
            printf '成果' > できたもの.txt
            say '{"type":"result","subtype":"success","is_error":false,"result":"一回目"}'
            next
            say '{"type":"result","subtype":"success","is_error":false,"result":"二回目"}'
            next
            """)
        run.start()
        await wait(run) { if case .question = $0 { return true } else { return false } }
        guard case .question(let id, let questions) = run.phase else { return }
        XCTAssertEqual(questions.first?.options.map(\.label), ["家族"])
        run.answer(id, ["誰に？": "家族"])
        await wait(run) { $0 == .done }
        XCTAssertEqual(run.result, "一回目")
        XCTAssertEqual(run.files.map(\.lastPathComponent), ["できたもの.txt"])
        run.followUp("短く")
        await wait(run) { $0 == .done }
        XCTAssertEqual(run.result, "二回目")

        let sent = try log()
        let first = (sent[1]["message"] as? [String: Any])?["content"] as? String
        XCTAssertTrue(first?.hasPrefix("/skillapp:real-name ") == true)
        let reply = ((sent[2]["response"] as? [String: Any])?["response"] as? [String: Any])
        XCTAssertEqual(((reply?["updatedInput"] as? [String: Any])?["answers"] as? [String: String]), ["誰に？": "家族"])
        run.end()
        let kept = try FileManager.default.contentsOfDirectory(at: storage.runs, includingPropertiesForKeys: nil)
        XCTAssertEqual(try String(contentsOf: kept[0].appendingPathComponent("結果.txt"), encoding: .utf8), "二回目")
    }

    func testOutsideWriteIsDeniedWithoutAsking() async throws {
        let run = try model("""
            ready
            say '{"type":"control_request","request_id":"w","request":{"subtype":"can_use_tool","tool_name":"Write","input":{"file_path":"/etc/x"}}}'
            next
            say '{"type":"result","is_error":false,"result":"終わり"}'
            next
            """)
        run.start()
        await wait(run) { $0 == .done }
        let reply = (try log()[2]["response"] as? [String: Any])?["response"] as? [String: Any]
        XCTAssertEqual(reply?["behavior"] as? String, "deny")
    }

    func testCancelReturnsToFormWithInputKept() async throws {
        let run = try model("""
            ready
            next
            say '{"type":"result","subtype":"error_during_execution","is_error":true,"terminal_reason":"aborted_streaming"}'
            next
            """)
        run.start()
        await wait(run) { _ in run.activity == "考えています" }
        run.cancel()
        await wait(run) { $0 == .form }
        XCTAssertEqual(run.values["request"], .text("お願い"))
    }

    func testFailuresAreExplained() async throws {
        let signedOut = try model("ready\nsay '{\"type\":\"result\",\"is_error\":true,\"result\":\"Not logged in · Please run /login\"}'\nnext")
        var asked = false
        signedOut.onSignedOut = { asked = true }
        signedOut.start()
        await wait(signedOut) { _ in asked }

        let limited = try model("ready\nsay '{\"type\":\"rate_limit_event\",\"rate_limit_info\":{\"status\":\"rejected\",\"resetsAt\":1798150800}}'\nsay '{\"type\":\"result\",\"is_error\":true,\"result\":\"limit\"}'\nnext")
        limited.start()
        await wait(limited) { if case .failed(let text) = $0 { return text.contains("上限") && text.contains("ごろ") } else { return false } }

        let crashed = try model("ready\necho '壊れました' >&2\nexit 3")
        crashed.start()
        await wait(crashed) { if case .failed(let text) = $0 { return text.contains("壊れました") } else { return false } }
    }

    func testEnvironmentCarriesNoKeys() throws {
        let result = ClaudeCommand.environment(["HOME": "/h", "ANTHROPIC_API_KEY": "x", "CLAUDE_CODE_OAUTH_TOKEN": "y", "CLAUDECODE": "1"])
        XCTAssertNil(result["ANTHROPIC_API_KEY"])
        XCTAssertNil(result["CLAUDE_CODE_OAUTH_TOKEN"])
        XCTAssertNil(result["CLAUDECODE"])
        XCTAssertTrue(result["PATH"]?.hasPrefix("/h/.local/bin:") == true)
    }

    func testLoginCommandUsesTheFoundPlace() {
        XCTAssertEqual(ClaudeCommand.loginCommand(URL(fileURLWithPath: "/opt/homebrew/bin/claude")), "/opt/homebrew/bin/claude auth login")
        XCTAssertEqual(ClaudeCommand.loginCommand(URL(fileURLWithPath: "/a b/claude")), "'/a b/claude' auth login")
    }

    func testRequiredFieldsBlockStart() throws {
        let run = RunModel(skill: try skill("req", app: #"{"fields":[{"id":"a","type":"line","label":"名前","required":true}]}"#), storage: storage)
        XCTAssertEqual(run.missing, "「名前」を入れてください")
        run.values["a"] = .text("  ")
        XCTAssertNotNil(run.missing)
        run.values["a"] = .text("x")
        XCTAssertNil(run.missing)
    }
}
