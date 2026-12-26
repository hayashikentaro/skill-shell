import XCTest
@testable import SkillShell
@testable import SkillShellCore

@MainActor
final class SetupTests: TemporaryFolderTestCase {
    private var home: URL { folder.appendingPathComponent("山田 太郎") }
    private let app = #"{"before":[{"label":"x","run":["demo-tool"]}],"version":"1.2"}"#

    private var place: URL { ClaudeCommand.place(home: home) }

    /// ログインすると、次からログイン済みになる。ログインは、本物と同じく設定の場所に残る。
    private let fake = """
        #!/bin/bash
        signed="${CLAUDE_CONFIG_DIR:-$HOME}/signed"
        [ "$2" = status ] && { [ -e "$signed" ] && echo '{"loggedIn":true}' || echo '{"loggedIn":false}'; exit; }
        [ "$2" = login ] && { echo login >> "$HOME/order"; [ -e "$HOME/refuse" ] || touch "$signed"; exit; }
        """

    /// 公式の代わりに、偽の `claude` を置く。本物と同じく、同じ版があると入れ直さない。
    private var installer: [String] {
        ["-c", """
            mkdir -p "$HOME/.local/bin" "$HOME/.claude" && echo claude >> '\(home.path)/order'
            [ -e "$HOME/.local/bin/claude" ] && exit
            cat > "$HOME/.local/bin/claude" <<'EOF'
            \(fake)
            EOF
            chmod +x "$HOME/.local/bin/claude"
            """]
    }

    private func place(_ text: String, at path: String) throws -> URL {
        let file = try write(path, text)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file
    }

    private let toolScript = """
        #!/bin/bash
        echo "1/1 部品を入れています…"
        [ -e "$HOME/offline" ] && { echo "1/1 案内…"; echo "入れられませんでした：つながりません。" >&2; exit 1; }
        echo tools >> "$HOME/order"
        mkdir -p "$HOME/.local/bin"; printf '#!/bin/bash\\n' > "$HOME/.local/bin/demo-tool"; chmod +x "$HOME/.local/bin/demo-tool"
        """

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("山田 太郎"), withIntermediateDirectories: true)
    }

    private func model(app: String? = nil, installer: [String]? = nil) throws -> AppModel {
        try write("skills/s/install.sh", toolScript)
        return AppModel(skill: .success(try skill("s", app: app ?? self.app)), storage: storage) { [self] in
            Setup(skill: $0, storage: storage, home: home, folders: [home.appendingPathComponent(".local/bin")],
                  installer: installer ?? self.installer)
        }
    }

    private func wait(_ model: AppModel, _ done: (AppModel.Gate) -> Bool) async {
        let limit = Date().addingTimeInterval(8)
        while !done(model.gate) {
            guard Date() < limit else { return XCTFail("時間切れ：\(model.gate)") }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private var order: [String] {
        ((try? String(contentsOf: home.appendingPathComponent("order"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func testOneButtonPreparesEverythingInOrder() async throws {
        let model = try model()
        await model.check()
        XCTAssertEqual(model.gate, .needed([.claude, .tools, .login]))
        model.prepare()
        await wait(model) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "tools", "login"])

        // 次からは、何も聞かずに開く。
        let again = try self.model()
        await again.check()
        XCTAssertEqual(again.gate, .ready)
        XCTAssertEqual(order.count, 3)
    }

    func testNewVersionRefreshesToolsAndSurvivesFailure() async throws {
        let first = try model()
        first.prepare()
        await wait(first) { $0 == .ready }
        let newer = app.replacingOccurrences(of: "1.2", with: "1.3")
        try write("山田 太郎/offline", "")
        let offline = try model(app: newer)
        await offline.check()
        await wait(offline) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "tools", "login"], "つながらなければ、今ある道具で使える")
        try FileManager.default.removeItem(at: home.appendingPathComponent("offline"))
        let online = try model(app: newer)
        await online.check()
        await wait(online) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "tools", "login", "tools"])
    }

    func testFailureIsExplainedAndContinues() async throws {
        try write("山田 太郎/offline", "")
        let model = try model()
        model.prepare()
        await wait(model) { if case .failed = $0 { return true } else { return false } }
        XCTAssertEqual(model.gate, .failed("入れられませんでした：つながりません。"))
        try FileManager.default.removeItem(at: home.appendingPathComponent("offline"))
        try write("山田 太郎/refuse", "")
        model.prepare()
        await wait(model) { if case .failed(let text) = $0 { return text.contains("承認") } else { return false } }
        try FileManager.default.removeItem(at: home.appendingPathComponent("refuse"))
        model.prepare()
        await wait(model) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "tools", "login", "login"], "終わったところは、くり返さない")

        let broken = try self.model(app: "{}", installer: ["-c", "echo 'curl: (6) Could not resolve host' >&2; exit 6"])
        try FileManager.default.removeItem(at: place)
        broken.prepare()
        await wait(broken) { if case .failed(let text) = $0 { return text.contains("インターネット") && !text.contains("curl") } else { return false } }

        let useless = try self.model(app: "{}", installer: ["-c", "mkdir -p \"$HOME/.local/bin\"; echo MZ > \"$HOME/.local/bin/claude\"; chmod +x \"$HOME/.local/bin/claude\""])
        useless.prepare()
        await wait(useless) { if case .failed(let text) = $0 { return text.contains("インターネット") } else { return false } }
    }

    /// ふだん使っている人の `claude` は、壊れていても古くても、入れ替えない。
    func testUnusableClaudeIsLeftAloneAndOwnOneIsAdded() async throws {
        let broken = "#!/bin/bash\necho \"error: unknown option '--json'\" >&2; exit 1\n"
        let usual = try place(broken, at: "山田 太郎/.local/bin/claude")
        try write("山田 太郎/signed", "")
        let model = try model(app: "{}")
        await model.check()
        XCTAssertEqual(model.gate, .needed([.claude, .login]))
        model.prepare()
        await wait(model) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "login"], "ログインも、本人のものとは分ける")
        XCTAssertEqual(try String(contentsOf: usual, encoding: .utf8), broken)
        XCTAssertEqual(ClaudeCommand.locate(home: home)?.path, place.path + "/.local/bin/claude")
        let environment = ClaudeCommand.environment(["HOME": home.path])
        XCTAssertEqual(environment["CLAUDE_CONFIG_DIR"], place.path + "/.claude")
        XCTAssertEqual(environment["DISABLE_AUTOUPDATER"], "1")

        // 専用のほうが壊れたら、そちらだけを入れ直す。ログインはやり直さない。
        _ = try place("壊れた", at: "山田 太郎/Library/Application Support/SkillShell/claude/.local/bin/claude")
        await model.check()
        XCTAssertEqual(model.gate, .needed([.claude, .login]))
        model.prepare()
        await wait(model) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "login", "claude"])
    }

    /// 状態は答えるのに、動かすと古すぎるとわかることがある。
    func testOutdatedClaudeIsLeftAloneAndOwnOneIsAdded() async throws {
        let usual = try place(fake, at: "山田 太郎/.local/bin/claude")
        try write("山田 太郎/signed", "")
        let model = try model(app: "{}")
        await model.check()
        XCTAssertEqual(model.gate, .ready)
        XCTAssertEqual(ClaudeCommand.locate(home: home)?.path, usual.path, "使えるなら、ふだんのものを使う")
        XCTAssertNil(ClaudeCommand.environment(["HOME": home.path])["CLAUDE_CONFIG_DIR"])
        await model.check(missing: .claude)
        XCTAssertEqual(model.gate, .needed([.claude, .login]))
        model.prepare()
        await wait(model) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "login"])
        XCTAssertEqual(try String(contentsOf: usual, encoding: .utf8), fake)
        await model.check()
        XCTAssertEqual(model.gate, .ready)
    }

    /// 「ログイン済み」と答えるのに、動かすと切れていることがある。
    func testExpiredLoginIsRememberedUntilDone() async throws {
        let first = try model(app: "{}")
        first.prepare()
        await wait(first) { $0 == .ready }
        await first.check(missing: .login)
        XCTAssertEqual(first.gate, .needed([.login]))
        await first.check()
        XCTAssertEqual(first.gate, .needed([.login]), "やめても、忘れない")
        first.prepare()
        await wait(first) { $0 == .ready }
        XCTAssertEqual(order, ["claude", "login", "login"])
        await first.check()
        XCTAssertEqual(first.gate, .ready)
    }

    func testStoppingEndsTheWholeInstall() async throws {
        let model = try model(app: "{}", installer: ["-c", "sleep 30 & echo $! > '\(home.path)/pid'; wait"])
        model.prepare()
        let file = home.appendingPathComponent("pid")
        await wait(model) { _ in ((try? String(contentsOf: file, encoding: .utf8)) ?? "").hasSuffix("\n") }
        let pid = Int32(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
        model.stopPreparing()
        await wait(model) { $0 == .needed([.claude, .login]) }
        for _ in 0..<100 where kill(pid, 0) == 0 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotEqual(kill(pid, 0), 0, "中で動いているものも止まる")
    }
}
