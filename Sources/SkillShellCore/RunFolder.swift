import Foundation

public enum FieldValue: Equatable, Sendable {
    case text(String)
    case toggle(Bool)
    case files([URL])

    public var isEmpty: Bool {
        switch self {
        case .text(let text): return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .toggle: return false
        case .files(let files): return files.isEmpty
        }
    }
}

/// 1回の実行に使う専用フォルダ。元のファイルには触らせず、複製だけを渡す。
///
///     <日時 スキル名>/
///       作業/        AIが読み書きできる場所
///         入力/      渡されたファイルの複製
///       plugin/      スキルの複製（読み取り用）
///       結果.txt     最後に表示した文章
public final class RunFolder {
    public static let pluginName = "skillapp"
    static let inputName = "入力"

    public let root: URL
    public let work: URL
    public let plugin: URL
    public var skills: URL { plugin.appendingPathComponent("skills", isDirectory: true) }
    private var input: URL { work.appendingPathComponent(Self.inputName, isDirectory: true) }
    private var copies: [URL: Stamp] = [:]
    private let downloads: URL
    private var delivered: [String: (target: URL, stamp: Stamp)] = [:]

    private struct Stamp: Equatable {
        let size: Int?
        let modified: Date?
        init(_ url: URL) {
            var url = url
            url.removeAllCachedResourceValues()
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            size = values?.fileSize
            modified = values?.contentModificationDate
        }
    }

    public init(skill: Skill, storage: Storage, now: Date = Date()) throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HHmmss"
        downloads = storage.downloads
        let title = skill.title.components(separatedBy: CharacterSet(charactersIn: "/:\0\n")).joined(separator: "-")
        let base = "\(format.string(from: now)) \(title.prefix(60))"
        try FileManager.default.createDirectory(
            at: storage.runs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        root = Self.unused(base, in: storage.runs)
        work = root.appendingPathComponent("作業", isDirectory: true)
        plugin = root.appendingPathComponent("plugin", isDirectory: true)

        let files = FileManager.default
        let meta = plugin.appendingPathComponent(".claude-plugin", isDirectory: true)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        try files.createDirectory(at: meta, withIntermediateDirectories: true)
        try files.createDirectory(at: skills, withIntermediateDirectories: true)
        let info = ["name": Self.pluginName, "version": "1.0.0", "description": "Skill Shell"]
        try JSONSerialization.data(withJSONObject: info).write(to: meta.appendingPathComponent("plugin.json"))
        try files.copyItem(at: skill.folder, to: skills.appendingPathComponent(skill.folder.lastPathComponent))
    }

    /// 重ならない名前を選ぶ。「報告書.pdf」があれば「報告書 2.pdf」にする。
    static func unused(_ name: String, in folder: URL) -> URL {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    /// 入力をまとめて、スキルに渡す文章にする。ファイルはここで複製する。
    public func prompt(fields: [Field], values: [String: FieldValue]) throws -> String {
        var parts: [String] = []
        for field in fields {
            guard let value = values[field.id], !value.isEmpty else { continue }
            switch value {
            case .text(let text):
                parts.append("■ \(field.label)\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))")
            case .toggle(let flag):
                parts.append("■ \(field.label)\n\(flag ? "はい" : "いいえ")")
            case .files(let urls) where !field.copy:
                let names = urls.map { "- \($0.lastPathComponent)（名前だけ。中身は渡していません）" }
                parts.append("■ \(field.label)\n\(names.joined(separator: "\n"))")
            case .files(let urls):
                let names = try urls.flatMap(copyIn).map { "- \(Self.inputName)/\($0.lastPathComponent)" }
                parts.append("■ \(field.label)\n\(names.joined(separator: "\n"))")
            }
        }
        return parts.isEmpty ? "入力はありません。" : "以下は、使う人が画面で入力した内容です。\n\n" + parts.joined(separator: "\n\n")
    }

    /// AIの前に動かした処理の結果を、スキルに渡す文章にする。
    public func prepared(log: String) -> String {
        let names = outputs().map { "- \($0.lastPathComponent)" }
        // 場所は使う人に見せないので、AIにも伝えない。
        let log = log.replacingOccurrences(of: work.path, with: "作業フォルダ")
        return (names.isEmpty ? "" : "\n\n■ 用意されたファイル\n\(names.joined(separator: "\n"))")
            + (log.isEmpty ? "" : "\n\n■ 用意したときのお知らせ\n\(log.suffix(4000))")
    }

    private func copyIn(_ source: URL) throws -> [URL] {
        let files = FileManager.default
        try files.createDirectory(at: input, withIntermediateDirectories: true)
        let target = Self.unused(source.lastPathComponent, in: input)
        do {
            try files.copyItem(at: source, to: target)
        } catch {
            throw SkillError("「\(source.lastPathComponent)」を読み込めませんでした。ファイルがまだ同じ場所にあるか確かめてください。")
        }
        let type = source.pathExtension.lowercased()
        if OldText.types.contains(type), let data = try? Data(contentsOf: target), let text = OldText.utf8(data) {
            // 書き込めない印が付いたファイルの複製でも置き換えられるよう、別に書いてから入れ替える。
            try text.write(to: target, options: .atomic)
        }
        copies[target] = Stamp(target)
        guard Self.wordTypes.contains(type) else { return [target] }

        // Word形式はAIがそのままでは読めないため、文章だけを取り出して渡す。
        let text = Self.unused(target.lastPathComponent + ".txt", in: input)
        let convert = Process()
        convert.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        convert.arguments = ["-convert", "txt", "-encoding", "UTF-8", "-output", text.path, target.path]
        convert.standardOutput = FileHandle.nullDevice
        convert.standardError = FileHandle.nullDevice
        try convert.run()
        convert.waitUntilExit()
        guard convert.terminationStatus == 0, files.fileExists(atPath: text.path) else {
            throw SkillError("「\(source.lastPathComponent)」から文章を取り出せませんでした。PDFに書き出してから入れてみてください。")
        }
        copies[text] = Stamp(text)
        return [text]
    }

    static let wordTypes: Set<String> = ["docx", "doc", "rtf", "odt"]
    static let unreadable: [String: String] = [
        "xlsx": "Excel", "xls": "Excel", "pptx": "PowerPoint", "ppt": "PowerPoint",
        "numbers": "Numbers", "key": "Keynote", "pages": "Pages",
    ]

    /// 渡しても読めないファイルを、実行前に断る。使えるときは nil。
    public static func reject(_ url: URL, field: Field, uses: Set<Capability>) -> String? {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        if let allowed = field.extensions, !allowed.contains(ext) {
            return "「\(name)」は使えません。使える種類：\(allowed.joined(separator: "、"))"
        }
        if field.extensions == nil, !uses.contains(.commands), let app = unreadable[ext] {
            return "「\(name)」は読めません。\(app)でPDFに書き出してから入れてください。"
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else {
            return "「\(name)」が見つかりません。"
        }
        return isFolder.boolValue ? "「\(name)」はフォルダです。中のファイルを選んでください。" : nil
    }

    /// できあがったファイル。入力の複製は、中身が変わったものだけを含める。
    public func outputs() -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: work, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return [] }
        let originals = Dictionary(uniqueKeysWithValues: copies.map { ($0.key.resolvingSymlinksInPath().path, $0.value) })
        return walker.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: Set(keys)).isRegularFile) == true }
            .filter { url in originals[url.resolvingSymlinksInPath().path].map { $0 != Stamp(url) } ?? true }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// できたファイルを「ダウンロード」に入れ、入れた先を返す。
    /// 直しでできた新しい版は、前に入れたものと置き換える。使う人のファイルや、使う人が変えたものは上書きしない。
    public func deliver() throws -> [URL] {
        let files = FileManager.default
        try files.createDirectory(at: downloads, withIntermediateDirectories: true)
        return try outputs().map { source in
            let previous = delivered[source.path]
            let reusable = previous.map { !files.fileExists(atPath: $0.target.path) || Stamp($0.target) == $0.stamp } ?? false
            var target = downloads.appendingPathComponent(source.lastPathComponent)
            if let previous, reusable { target = previous.target } else {
                let name = target.deletingPathExtension().lastPathComponent, ext = target.pathExtension
                var number = 2
                while (try? files.attributesOfItem(atPath: target.path)) != nil {
                    target = downloads.appendingPathComponent(ext.isEmpty ? "\(name) \(number)" : "\(name) \(number).\(ext)")
                    number += 1
                }
            }
            // 写し終えてから名前を付ける。途中で止まっても、壊れたファイルを見せない。
            let temporary = downloads.appendingPathComponent(".\(UUID().uuidString)")
            defer { try? files.removeItem(at: temporary) }
            try files.copyItem(at: source, to: temporary)
            if reusable, files.fileExists(atPath: target.path) {
                _ = try files.replaceItemAt(target, withItemAt: temporary)
            } else {
                try files.moveItem(at: temporary, to: target)
            }
            delivered[source.path] = (target, Stamp(target))
            return target
        }
    }

    public func keep(text: String) {
        try? text.write(to: root.appendingPathComponent("結果.txt"), atomically: true, encoding: .utf8)
    }

    /// 自分で作った複製だけを片づける。結果と、変更されたファイルは残す。
    public func cleanUp() {
        let files = FileManager.default
        for (url, stamp) in copies where Stamp(url) == stamp { try? files.removeItem(at: url) }
        copies = [:]
        try? files.removeItem(at: plugin)
        for folder in [input, work, root] where (try? files.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? files.removeItem(at: folder)
        }
    }
}
