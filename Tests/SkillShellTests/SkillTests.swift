import XCTest
@testable import SkillShell
@testable import SkillShellCore

final class SkillTests: TemporaryFolderTestCase {
    func testSampleSkillsLoad() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Skills")
        let folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        XCTAssertGreaterThanOrEqual(folders.count, 2)
        for folder in folders { XCTAssertNoThrow(try Skill(folder: folder), folder.lastPathComponent) }
    }

    func testSkillWithoutManifestGetsDefaultScreen() throws {
        let skill = try skill()
        XCTAssertEqual(skill.title, "demo")
        XCTAssertEqual(skill.summary, "説明")
        XCTAssertEqual(skill.fields, Skill.defaultFields)
        XCTAssertTrue(skill.uses.isEmpty)
    }

    func testFrontmatterForms() {
        let header = Skill.frontmatter("---\nname: \"a: b\"\ndescription: >-\n  一行目\n  二行目\nmetadata:\n  name: 無視\n---\nname: 本文")
        XCTAssertEqual(header["name"], "a: b")
        XCTAssertEqual(header["description"], "一行目 二行目")
        XCTAssertEqual(Skill.frontmatter("本文だけ"), [:])
    }

    func testManifestErrorsNameThePlace() throws {
        func message(_ app: String) -> String {
            do { _ = try skill(app: app); return "" } catch { return error.localizedDescription }
        }
        XCTAssertTrue(message("{").contains("JSONの書き方"))
        XCTAssertTrue(message(#"{"fields":[{"id":"a","type":"text"}]}"#).contains("label"))
        XCTAssertTrue(message(#"{"fields":[{"id":"a","type":"slider","label":"x"}]}"#).contains("1番目"))
        XCTAssertTrue(message(#"{"fields":[{"id":"a","type":"choice","label":"x"}]}"#).contains("options"))
        XCTAssertTrue(message(#"{"fields":[{"id":"a","type":"line","label":"x"},{"id":"a","type":"line","label":"y"}]}"#).contains("重複"))
        XCTAssertTrue(message(#"{"fields":[{"id":"work","type":"files","label":"x"}]}"#).contains("work"), "元のファイルを {work} で渡してしまう")
        XCTAssertTrue(message(#"{"uses":["everything"]}"#).contains("uses"))
        XCTAssertTrue(message(#"{"version":"新版"}"#).contains("version"))
        XCTAssertTrue(message(#"{"color":"rainbow"}"#).contains("rainbow"))
        XCTAssertTrue(message(#"{"symbol":"no.such.symbol"}"#).contains("no.such.symbol"))
    }

    func testAppHoldsExactlyOneSkill() throws {
        let resources = folder.appendingPathComponent("Resources")
        XCTAssertThrowsError(try Skill.bundled(in: resources))
        try write("Resources/Skill/one/SKILL.md", "---\nname: one\n---\n")
        XCTAssertEqual(try Skill.bundled(in: resources).id, "one")
        try write("Resources/Skill/two/SKILL.md", "---\nname: two\n---\n")
        XCTAssertThrowsError(try Skill.bundled(in: resources))
    }

    func testAppIDIsStableAndSeparate() throws {
        let first = try skill("道具"), again = try skill("道具", app: #"{"title":"別の名前"}"#), other = try skill("道具2")
        XCTAssertEqual(first.appID, again.appID)
        XCTAssertNotEqual(first.appID, other.appID)
        XCTAssertNotNil(first.appID.range(of: "^[a-z0-9.]+$", options: .regularExpression))
        XCTAssertNotEqual(Storage(appID: first.appID).runs, Storage(appID: other.appID).runs)
    }

    func testResultBlocks() {
        XCTAssertEqual(ResultText.blocks("# 題\n- a\n  - b\n\n#タグ"),
                       [.heading("題"), .bullet("a", depth: 0), .bullet("b", depth: 1), .space, .paragraph("#タグ")])
    }
}
