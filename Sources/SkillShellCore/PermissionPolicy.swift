import Foundation

/// AIが道具を使う許可を求めてきたときの判断。
///
/// 使う人に聞くのは、その人が見て判断できることだけにする。
/// フォルダの外への保存のように答えが決まっているものは、聞かずに断る。
public struct PermissionPolicy: Sendable {
    public enum Decision: Equatable, Sendable {
        case allow
        case deny(String)
        case ask(title: String, detail: String, remember: String?)
    }

    public let work: URL
    public let readable: [URL]
    public let uses: Set<Capability>
    /// この実行中に許可されたサイト。
    public var allowedHosts: Set<String> = []

    public init(work: URL, readable: [URL], uses: Set<Capability>) {
        self.work = work
        self.readable = readable
        self.uses = uses
    }

    public func decide(tool: String, input: [String: Any]) -> Decision {
        switch tool {
        case "Write", "Edit":
            guard let path = input["file_path"] as? String, Self.contains(work, path) else {
                return .deny("作業フォルダの外には保存できません。作業フォルダに保存してください。")
            }
            return .allow
        case "Read", "Glob", "Grep":
            guard let path = (input["file_path"] ?? input["path"]) as? String else { return .allow }
            return ([work] + readable).contains { Self.contains($0, path) }
                ? .allow : .deny("渡されたファイル以外は読めません。")
        case "WebSearch" where uses.contains(.web):
            return .allow
        case "WebFetch" where uses.contains(.web):
            guard let text = input["url"] as? String, let url = URL(string: text), let host = url.host,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                return .deny("このアドレスは開けません。")
            }
            if allowedHosts.contains(host) { return .allow }
            return .ask(title: "「\(host)」のページを読んでもよいですか？", detail: text, remember: host)
        case "Bash" where uses.contains(.commands):
            let command = input["command"] as? String ?? ""
            let purpose = input["description"] as? String ?? ""
            return .ask(
                title: "このMacで処理を実行してもよいですか？",
                detail: purpose.isEmpty ? command : "\(purpose)\n\n\(command)", remember: nil)
        default:
            return .deny("この操作は、このアプリでは使えません。")
        }
    }

    /// シンボリックリンクや `..` をたどった実際の場所で比べる。まだないファイルは、ある所までさかのぼる。
    static func contains(_ folder: URL, _ path: String) -> Bool {
        guard !path.hasPrefix("~") else { return false } // ホームの下のこと。
        let base = real(folder.path)
        let target = real(path.hasPrefix("/") ? path : folder.appendingPathComponent(path).path)
        return target == base || target.hasPrefix(base + "/")
    }

    private static func real(_ path: String) -> String {
        var existing = URL(fileURLWithPath: path).standardized
        var rest: [String] = []
        while existing.path != "/" {
            if let resolved = realpath(existing.path, nil) {
                defer { free(resolved) }
                return ([String(cString: resolved)] + rest.reversed()).joined(separator: "/")
            }
            rest.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
        return "/" + rest.reversed().joined(separator: "/")
    }
}
