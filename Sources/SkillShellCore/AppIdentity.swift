import AppKit
import CryptoKit

/// アプリごとの保存場所。ほかのアプリの結果とは混ざらない。
public struct Storage: Sendable {
    public let root: URL
    /// できたファイルを入れる場所。
    public let downloads: URL
    public var runs: URL { root.appendingPathComponent("Runs", isDirectory: true) }

    public init(root: URL) {
        self.root = root
        downloads = root.appendingPathComponent("Downloads", isDirectory: true)
    }

    public init(appID: String) {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(appID, isDirectory: true)
        downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }
}

extension Skill {
    /// アプリの中で、スキルを入れておく場所の名前。
    public static let resourceName = "Skill"

    /// ファイルやフォルダの名前に使える形の題名。
    public var fileTitle: String { title.components(separatedBy: CharacterSet(charactersIn: "/:\0\n")).joined(separator: "-") }

    /// 日本語のフォルダ名でも使えるように、フォルダ名から決まった英数字を作る。
    /// 同じフォルダ名なら同じアプリの更新として扱われ、保存場所も引き継ぐ。
    public var appID: String {
        "local.skillshell." + SHA256.hash(data: Data(id.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// アプリに入っている、ただ1つのスキルを読む。
    public static func bundled(in resources: URL?) throws -> Skill {
        let root = resources?.appendingPathComponent(resourceName, isDirectory: true)
        let folders = root.flatMap {
            try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        } ?? []
        guard folders.count == 1 else { throw SkillError("アプリの中身が壊れています。もう一度受け取ってください。") }
        return try Skill(folder: folders[0])
    }
}

public enum Palette {
    public static let colors: [String: NSColor] = [
        "red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow, "green": .systemGreen,
        "mint": .systemMint, "teal": .systemTeal, "blue": .systemBlue, "indigo": .systemIndigo,
        "purple": .systemPurple, "pink": .systemPink, "brown": .systemBrown, "gray": .systemGray,
    ]

    public static func color(_ name: String) -> NSColor { colors[name] ?? .systemIndigo }
}
