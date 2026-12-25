import AppKit

/// スキルが追加で必要とする力。書かれていないものは、AIに道具そのものを渡さない。
public enum Capability: String, Codable, CaseIterable, Sendable {
    case web
    case commands
}

/// 入力欄ひとつ分の定義。
public struct Field: Decodable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case text, line, choice, toggle, files
    }

    public var id: String
    public var type: Kind
    public var label: String
    public var help: String?
    public var placeholder: String?
    public var required: Bool
    public var options: [String]
    public var initial: String?
    public var extensions: [String]?
    /// ファイルをいくつも入れられるか。
    public var multiple: Bool
    /// AIに複製を渡すか。false なら、AIには名前だけを伝える。
    public var copy: Bool

    public init(
        id: String, type: Kind, label: String, help: String? = nil, placeholder: String? = nil,
        required: Bool = false, options: [String] = [], initial: String? = nil, extensions: [String]? = nil,
        multiple: Bool = true, copy: Bool = true
    ) {
        self.id = id
        self.type = type
        self.label = label
        self.help = help
        self.placeholder = placeholder
        self.required = required
        self.options = options
        self.initial = initial
        self.extensions = extensions
        self.multiple = multiple
        self.copy = copy
    }

    enum CodingKeys: String, CodingKey {
        case id, type, label, help, placeholder, required, options, extensions, multiple, copy
        case initial = "default"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decode(Kind.self, forKey: .type)
        label = try c.decode(String.self, forKey: .label)
        help = try c.decodeIfPresent(String.self, forKey: .help)
        placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder)
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false
        options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
        extensions = try c.decodeIfPresent([String].self, forKey: .extensions)?.map { $0.lowercased() }
        multiple = try c.decodeIfPresent(Bool.self, forKey: .multiple) ?? true
        copy = try c.decodeIfPresent(Bool.self, forKey: .copy) ?? true
        if let flag = try? c.decodeIfPresent(Bool.self, forKey: .initial) {
            initial = flag ? "true" : "false"
        } else {
            initial = try c.decodeIfPresent(String.self, forKey: .initial)
        }
    }
}

/// `app.json` の中身。すべて省略できる。
public struct SkillManifest: Decodable, Equatable, Sendable {
    public var title: String?
    public var summary: String?
    public var symbol: String?
    public var color: String?
    public var button: String?
    public var version: String?
    public var fields: [Field]?
    public var uses: [Capability]?
    public var model: String?
    public var followUps: [String]?
    public var before: [Step]?
    public var after: [Step]?
    public var setup: String?

    public init() {}
}

public struct SkillError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Skill: Identifiable, Equatable, Sendable {
    /// フォルダ名。アプリの識別に使う。
    public let id: String
    public let folder: URL
    public let title: String
    public let summary: String
    public let symbol: String
    public let color: String
    public let button: String
    public let version: String
    public let fields: [Field]
    public let uses: Set<Capability>
    public let model: String?
    public let followUps: [String]
    /// AIの前に1回、AIが終わるたびに1回、アプリが動かす処理。
    public let before: [Step]
    public let after: [Step]
    /// 初回の準備の画面に添える一言。取得する量や、かかる時間など。
    public let setup: String?
    /// `before` と `after` で使う道具の名前。
    public var tools: [String] { Set((before + after).compactMap(\.run.first)).sorted() }

    /// `app.json` がないスキルに使う、文章とファイルだけの画面。
    public static let defaultFields = [
        Field(id: "request", type: .text, label: "お願いしたいこと", placeholder: "ここに書いてください"),
        Field(id: "files", type: .files, label: "ファイル"),
    ]

    public init(folder: URL) throws {
        let skillFile = folder.appendingPathComponent("SKILL.md")
        guard let source = try? String(contentsOf: skillFile, encoding: .utf8) else {
            throw SkillError("SKILL.md が見つからないか、読めません。")
        }
        let header = Self.frontmatter(source)
        let manifestFile = folder.appendingPathComponent("app.json")
        var manifest = SkillManifest()
        if FileManager.default.fileExists(atPath: manifestFile.path) {
            do {
                manifest = try JSONDecoder().decode(SkillManifest.self, from: Data(contentsOf: manifestFile))
            } catch let error as DecodingError {
                throw SkillError("app.json を読めません。\(Self.explain(error))")
            }
        }

        id = folder.lastPathComponent
        self.folder = folder
        title = manifest.title ?? header["name"] ?? folder.lastPathComponent
        summary = manifest.summary ?? header["description"] ?? ""
        symbol = manifest.symbol ?? "sparkles"
        color = manifest.color ?? "indigo"
        button = manifest.button ?? "はじめる"
        version = manifest.version ?? "1.0"
        fields = manifest.fields ?? Self.defaultFields
        uses = Set(manifest.uses ?? [])
        model = manifest.model
        followUps = manifest.followUps ?? ["もう少し短く", "もう少し詳しく"]
        before = manifest.before ?? []
        after = manifest.after ?? []
        setup = manifest.setup

        if version.range(of: #"^\d+(\.\d+){0,2}$"#, options: .regularExpression) == nil {
            throw SkillError("app.json の version は「1.0」のように、数字と点で書いてください。")
        }
        if let color = manifest.color, Palette.colors[color] == nil {
            throw SkillError("app.json の color「\(color)」は使えません。")
        }
        if NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil {
            throw SkillError("app.json の symbol「\(symbol)」が見つかりません。")
        }
        let known = Step.placeholders(for: fields)
        for step in before + after {
            guard let name = step.run.first, !name.isEmpty, !name.contains("/") else {
                throw SkillError("app.json の「\(step.label)」の run は、道具の名前から書いてください（場所は書けません）。")
            }
            for argument in step.run.dropFirst() {
                var rest = Substring(argument)
                while let range = rest.range(of: #"\{[^}]*\}"#, options: .regularExpression) {
                    guard known.contains(String(rest[range])) else {
                        throw SkillError("app.json の「\(step.label)」にある \(rest[range]) は使えません。使えるもの：\(known.joined(separator: " "))")
                    }
                    rest = rest[range.upperBound...]
                }
            }
        }
        var seen = Set<String>()
        for field in fields {
            guard seen.insert(field.id).inserted else {
                throw SkillError("app.json の入力欄「\(field.id)」が重複しています。")
            }
            guard field.id != "work" else {
                throw SkillError("app.json の入力欄の id に「work」は使えません。作業フォルダを指す {work} と重なります。")
            }
            if field.type == .choice, field.options.isEmpty {
                throw SkillError("app.json の入力欄「\(field.label)」に options がありません。")
            }
            if field.type == .choice, let initial = field.initial, !field.options.contains(initial) {
                throw SkillError("app.json の入力欄「\(field.label)」の default が options にありません。")
            }
        }
    }

    /// 先頭の `---` に挟まれた部分から、名前と説明に必要な範囲だけを読む。
    static func frontmatter(_ source: String) -> [String: String] {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return [:] }
        lines.removeFirst()
        var result: [String: String] = [:]
        var blockKey: String?
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces) == "---" { break }
            if line.first == " " || line.first == "\t" {
                if let key = blockKey {
                    let part = line.trimmingCharacters(in: .whitespaces)
                    let current = result[key] ?? ""
                    result[key] = current.isEmpty ? part : current + " " + part
                }
                continue
            }
            blockKey = nil
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if value.isEmpty || value.first == ">" || value.first == "|" {
                blockKey = key
                continue
            }
            if value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
                value = String(value.dropFirst().dropLast())
            }
            result[key] = value
        }
        return result
    }

    private static func explain(_ error: DecodingError) -> String {
        func place(_ path: [CodingKey]) -> String {
            let text = path.map { key in key.intValue.map { "\($0 + 1)番目" } ?? key.stringValue }
            return text.isEmpty ? "" : "場所：" + text.joined(separator: " → ")
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "「\(key.stringValue)」がありません。\(place(context.codingPath))"
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "値の種類が違います。\(place(context.codingPath))"
        case .dataCorrupted(let context):
            return context.codingPath.isEmpty
                ? "JSONの書き方に誤りがあります。" : "使えない値があります。\(place(context.codingPath))"
        @unknown default:
            return ""
        }
    }
}
