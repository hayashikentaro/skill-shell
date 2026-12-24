import XCTest
@testable import SkillShell
@testable import SkillShellCore

final class SkillTests: TemporaryFolderTestCase {
    func testBundledSkillsLoad() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Skills")
        let library = SkillLibrary(bundled: root, user: nil)
        XCTAssertEqual(library.problems, [])
        XCTAssertEqual(Set(library.skills.map(\.id)), ["polite-mail", "summarize-document"])
        for skill in library.skills {
            XCTAssertNotNil(NSImage(systemSymbolName: skill.symbol, accessibilityDescription: nil), skill.symbol)
        }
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
        XCTAssertTrue(message(#"{"uses":["everything"]}"#).contains("uses"))
    }

    func testBrokenSkillIsReportedNotHidden() throws {
        _ = try skill("good")
        try write("skills/bad/readme.txt", "x")
        let library = SkillLibrary(bundled: nil, user: folder.appendingPathComponent("skills"))
        XCTAssertEqual(library.skills.map(\.id), ["good"])
        XCTAssertEqual(library.problems.count, 1)
    }

    func testAddRefusesToOverwrite() throws {
        let source = try skill().folder
        let root = folder.appendingPathComponent("installed")
        XCTAssertEqual(try SkillLibrary.add(from: source, to: root).id, "demo")
        XCTAssertThrowsError(try SkillLibrary.add(from: source, to: root))
    }

    func testResultBlocks() {
        XCTAssertEqual(ResultText.blocks("# 題\n- a\n  - b\n\n#タグ"),
                       [.heading("題"), .bullet("a", depth: 0), .bullet("b", depth: 1), .space, .paragraph("#タグ")])
    }
}
