import SwiftUI
import XCTest
@testable import SkillShell
@testable import SkillShellCore

/// 各画面を画像に書き出す。SKILLSHELL_SHOTS に保存先を指定したときだけ動かす。
@MainActor
final class ScreenTests: TemporaryFolderTestCase {
    private var target: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["SKILLSHELL_SHOTS"] ?? "") }

    override func setUpWithError() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["SKILLSHELL_SHOTS"] == nil)
        try super.setUpWithError()
    }

    private func shoot<V: View>(_ name: String, _ view: V, dark: Bool = false) async throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.frame(width: 760, height: 640).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 400_000_000)
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: target.appendingPathComponent(name + ".png"))
    }

    private var bundled: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Skills")
    }

    private func run(_ id: String, _ script: String) throws -> RunModel {
        let claude = try fakeClaude(script)
        return RunModel(skill: try Skill(folder: bundled.appendingPathComponent(id)), storage: storage, locate: { claude })
    }

    func testFirstScreens() async throws {
        let skill = Result { try Skill(folder: bundled.appendingPathComponent("polite-mail")) }
        for (name, status) in [("1-open", ClaudeCommand.Status.ready(folder)), ("2-setup", .signedOut)] {
            let model = AppModel(skill: skill, storage: storage, status: status)
            try await shoot(name, RootView().environmentObject(model))
            try await shoot(name + "-dark", RootView().environmentObject(model), dark: true)
        }
        let broken = AppModel(skill: Result { try Skill.bundled(in: nil) }, storage: storage, status: .ready(folder))
        try await shoot("0-broken", RootView().environmentObject(broken))
    }

    func testForms() async throws {
        let mail = try run("polite-mail", "")
        try await shoot("3-form-text", SkillView(run: mail))
        let summary = try run("summarize-document", "")
        let field = summary.skill.fields[0]
        summary.addFiles([try write("町内会のお知らせ.txt", "x"), try write("表.xlsx", "x")], to: field)
        try await shoot("4-form-files", SkillView(run: summary))
    }

    func testWorkingAndQuestion() async throws {
        let working = try run("polite-mail", "ready\nnext")
        working.values["points"] = .text("x")
        working.start()
        await wait(working) { _ in working.activity == "考えています" }
        try await shoot("5-working", SkillView(run: working))
        working.end()

        let asking = try run("polite-mail", """
            ready
            say '{"type":"control_request","request_id":"q","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"新しい納品日はいつですか？","header":"日付","options":[{"label":"12月28日","description":"2日遅れ"},{"label":"未定","description":"決まりしだい連絡すると書きます"}],"multiSelect":false}]}}}'
            next
            """)
        asking.values["points"] = .text("x")
        asking.start()
        await wait(asking) { if case .question = $0 { return true } else { return false } }
        try await shoot("6-question", SkillView(run: asking))
        asking.end()
    }

    func testPermissionResultAndFailure() async throws {
        let run = try run("summarize-document", """
            ready
            printf 'x' > まとめ.txt
            say '{"type":"result","is_error":false,"result":"## ひとことで言うと\\n大掃除は**12月30日**の午前9時からです。\\n\\n## 大事なこと\\n- 軍手を持っていく\\n- 参加できない人は、12月27日までに班長へ連絡する"}'
            next
            """)
        run.values["files"] = .files([try write("お知らせ.txt", "x")])
        run.start()
        await wait(run) { $0 == .done }
        try await shoot("7-result", SkillView(run: run))
        run.phase = .permission(id: "x", title: "「example.com」のページを読んでもよいですか？", detail: "https://example.com/", remember: "example.com")
        try await shoot("8-permission", SkillView(run: run))
        run.phase = .failed("いまは、Claudeを使える量の上限に達しています。\n12/25 13:00ごろに、また使えるようになります。")
        try await shoot("9-failed", SkillView(run: run))
        run.end()
    }
}
