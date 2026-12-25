import Foundation
import SkillShellCore

/// 配るアプリに入れる、スキルの写し。
enum SkillCopy {
    /// 隠しファイルには、鍵（`.env`）や履歴（`.git`）など、人に渡せないものが多いので、入れない。道具の版を決めるだけのものは除く。
    /// `__pycache__` には、作った人のフォルダの場所が入っている。
    private static func isPrivate(_ name: String) -> Bool {
        name == "__pycache__" || (name.hasPrefix(".") && name != ".python-version")
    }

    static func make(of skill: Skill, at target: URL) throws {
        let left = try copy(skill.folder, to: target).filter { !$0.hasSuffix(".DS_Store") }
        if !left.isEmpty { complain("「\(skill.title)」のアプリに入れなかったもの：\(left.joined(separator: "、"))") }
    }

    /// 写さなかったものを返す。リンクは、相手のパソコンではたどれないので、中身を写す。
    private static func copy(_ source: URL, to target: URL, name: String = "") throws -> [String] {
        let files = FileManager.default
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        var left: [String] = []
        for item in try files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) {
            let path = name + item.lastPathComponent, copy = target.appendingPathComponent(item.lastPathComponent)
            if isPrivate(item.lastPathComponent) { left.append(path); continue }
            let real = item.resolvingSymlinksInPath()
            let values = try real.resourceValues(forKeys: [.isDirectoryKey])
            if values.isDirectory == true { left += try self.copy(real, to: copy, name: path + "/"); continue }
            // 中身だけを写す。受け取った場所の記録など、ファイルに付いた情報は持ち込まない。
            try Data(contentsOf: real).write(to: copy)
            try files.setAttributes([.posixPermissions: files.isExecutableFile(atPath: real.path) ? 0o755 : 0o644], ofItemAtPath: copy.path)
        }
        return left
    }
}
