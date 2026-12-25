import SwiftUI
import XCTest
@testable import SkillShell
@testable import SkillShellCore

class TemporaryFolderTestCase: XCTestCase {
    var folder: URL!
    var storage: Storage { Storage(root: folder.appendingPathComponent("storage")) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SkillShellTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { folder.map { try? FileManager.default.removeItem(at: $0) } }

    @discardableResult
    func write(_ path: String, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func skill(_ id: String = "demo", body: String = "本文", app: String? = nil) throws -> Skill {
        try write("skills/\(id)/SKILL.md", "---\nname: \(id)\ndescription: 説明\n---\n\(body)\n")
        if let app { try write("skills/\(id)/app.json", app) }
        return try Skill(folder: folder.appendingPathComponent("skills/\(id)"))
    }

    /// 受け取った行を log に残し、決めた順に返事をする偽の `claude`。
    func fakeClaude(_ script: String) throws -> URL {
        let url = try write("claude", """
            #!/bin/bash
            log="\(folder.path)/log"
            env > "\(folder.path)/env"
            next() { IFS= read -r line || exit 0; printf '%s\\n' "$line" >> "$log"; }
            say() { printf '%s\\n' "$1"; }
            ready() { next; say '{"type":"control_response","response":{"subtype":"success","request_id":"init","response":{"commands":[{"name":"compact"},{"name":"skillapp:real-name"}]}}}'; next; }
            \(script)
            """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func log() throws -> [[String: Any]] {
        try String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8).split(separator: "\n")
            .compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    @MainActor
    func wait(_ run: RunModel, seconds: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line,
              until done: (RunModel.Phase) -> Bool) async {
        let limit = Date().addingTimeInterval(seconds)
        while !done(run.phase) {
            guard Date() < limit else { return XCTFail("時間切れ：\(run.phase)", file: file, line: line) }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// 画面を画像に書き出す。
    @MainActor
    func shoot<V: View>(_ view: V, to file: URL, height: CGFloat = 640, dark: Bool = false) async throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.frame(width: 760, height: height).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 400_000_000)
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: file)
    }

    /// 本物の `claude` を呼ぶときは、実際と同じく、ホームの下で動かす。
    func useHomeFolder() throws {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkillShellTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
}
