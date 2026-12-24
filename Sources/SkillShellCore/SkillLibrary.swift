import Foundation

/// アプリが使う保存場所。
public struct Storage: Sendable {
    public let root: URL
    public var skills: URL { root.appendingPathComponent("Skills", isDirectory: true) }
    public var runs: URL { root.appendingPathComponent("Runs", isDirectory: true) }

    public init(root: URL) { self.root = root }

    public static let standard = Storage(
        root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkillShell", isDirectory: true))
}

/// 読み込めなかったスキル。黙って消さずに、理由を画面に出す。
public struct SkillProblem: Identifiable, Equatable, Sendable {
    public var id: String { folder.path }
    public let folder: URL
    public let message: String
}

public struct SkillLibrary: Sendable {
    public var skills: [Skill] = []
    public var problems: [SkillProblem] = []

    public init() {}

    /// 同じ名前のスキルがあるときは、使う人が追加したほうを優先する。
    public init(bundled: URL?, user: URL?) {
        var byID: [String: Skill] = [:]
        for (root, isBundled) in [(bundled, true), (user, false)] {
            guard let root else { continue }
            let folders = (try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            for folder in folders {
                guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
                do {
                    var skill = try Skill(folder: folder)
                    skill.isBundled = isBundled
                    byID[skill.id] = skill
                } catch {
                    problems.append(SkillProblem(folder: folder, message: error.localizedDescription))
                }
            }
        }
        skills = byID.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// 選ばれたフォルダを確かめてから複製する。同じ名前があれば上書きせずに止める。
    @discardableResult
    public static func add(from source: URL, to root: URL) throws -> Skill {
        _ = try Skill(folder: source)
        let target = root.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: target.path) else {
            throw SkillError("「\(source.lastPathComponent)」はすでに追加されています。入れ替えるときは、先に今あるものを外してください。")
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: target)
        return try Skill(folder: target)
    }
}
