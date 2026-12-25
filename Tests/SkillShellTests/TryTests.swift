import XCTest
@testable import SkillShell
@testable import SkillShellCore

/// `scripts/try.sh` の中身。スキル1つを、アプリと同じ流れで最後まで動かす。本物の `claude` を呼ぶ。
/// SKILLSHELL_TRY に、結果を置くフォルダを指定したときだけ動かす。頼む内容は、その中の `.request` に入っている。
@MainActor
final class TryTests: TemporaryFolderTestCase {
    private let place = ProcessInfo.processInfo.environment["SKILLSHELL_TRY"].map { URL(fileURLWithPath: $0, isDirectory: true) }

    override func setUpWithError() throws {
        try XCTSkipIf(place == nil)
        try useHomeFolder()
    }

    /// 見せたい行だけに印を付ける。try.sh が、印のある行を取り出す。
    private func say(_ text: String) {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) { print("TRY|\(line)") }
    }

    private func stop(_ text: String) {
        say("失敗：\(text)")
        XCTFail(text)
    }

    func testOnce() async throws {
        let place = try XCTUnwrap(place)
        // 呼び出した場所、許可するか、スキルのフォルダ、残りは「then=直しの依頼」か「field=欄のid=値」。
        let request = try String(contentsOf: place.appendingPathComponent(".request"), encoding: .utf8)
            .split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
        try FileManager.default.removeItem(at: place.appendingPathComponent(".request"))
        let here = URL(fileURLWithPath: request[0], isDirectory: true), allow = request[1] == "true"
        let skill: Skill
        do { skill = try Skill(folder: URL(fileURLWithPath: request[2], isDirectory: true)) } catch {
            return stop(error.localizedDescription)
        }
        let run = RunModel(skill: skill, storage: storage)
        defer { run.end() }

        var followUps: [String] = []
        for item in request.dropFirst(3) {
            if item.hasPrefix("then=") { followUps.append(String(item.dropFirst(5))); continue }
            let pair = item.dropFirst(6).split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard pair.count == 2, let field = skill.fields.first(where: { $0.id == pair[0] }) else {
                return stop("入力は「欄のid=値」で書いてください。使えるid：\(skill.fields.map(\.id).joined(separator: "、"))")
            }
            let value = pair[1]
            switch field.type {
            case .files:
                run.addFiles([URL(fileURLWithPath: (value as NSString).expandingTildeInPath, relativeTo: here).absoluteURL], to: field)
                if let warning = run.warning { return stop(warning) }
            case .choice where !field.options.contains(value):
                return stop("「\(field.label)」に「\(value)」はありません。選べるもの：\(field.options.joined(separator: "、"))")
            case .toggle: run.values[field.id] = .toggle(value == "true")
            case .choice, .text, .line: run.values[field.id] = .text(value)
            }
        }
        try await shoot(SkillView(run: run), to: place.appendingPathComponent("画面-入力.png"))
        if let missing = run.missing { return stop(missing) }

        run.start()
        if let warning = run.warning { return stop(warning) }
        await finish(run, allow: allow)
        for text in followUps where run.phase == .done {
            say("\n直しの依頼：\(text)")
            run.followUp(text)
            await finish(run, allow: allow)
        }
        try await shoot(SkillView(run: run), to: place.appendingPathComponent("画面-結果.png"), height: 900)
        for file in run.files {
            try FileManager.default.copyItem(at: file, to: place.appendingPathComponent(file.lastPathComponent))
        }
        XCTAssertEqual(run.phase, .done)
    }

    private func finish(_ run: RunModel, allow: Bool) async {
        let start = Date()
        var seen = ""
        while run.isWorking {
            guard Date().timeIntervalSince(start) < 1800 else { return stop("30分たっても終わりません（\(run.activity)）") }
            switch run.phase {
            case .question(let id, let questions):
                let answers = questions.map { ($0.text, $0.options.first?.label ?? "おまかせします") }
                for (question, answer) in answers { say("  質問：\(question) → \(answer)") }
                run.answer(id, Dictionary(answers, uniquingKeysWith: { first, _ in first }))
            case .permission(let id, let title, let detail, let remember):
                say("  確認：\(title)（\(detail)）→ \(allow ? "許可" : "断る")")
                if allow { run.permit(id, remember: remember) } else { run.refuse(id) }
            default:
                if run.activity != seen {
                    seen = run.activity
                    say(String(format: "%6.1f秒  ", Date().timeIntervalSince(start)) + seen)
                }
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        if case .failed(let reason) = run.phase { return say("失敗：\(reason)") }
        if run.phase != .done { return say("失敗：途中で終わりました（\(run.phase)）") }
        let files = run.files.map(\.lastPathComponent).joined(separator: "、")
        say("―― 結果 ――\n\(run.result)\n―― できたファイル：\(files.isEmpty ? "なし" : files)")
    }
}
