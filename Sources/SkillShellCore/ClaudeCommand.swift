import Foundation

/// このMacに入っている公式の `claude` コマンドを探し、使える状態かを確かめる。
public enum ClaudeCommand {
    public enum Status: Equatable, Sendable {
        case ready(URL)
        case missing
        case signedOut
        case broken(String)
    }

    /// アプリが自分で `claude` を入れる場所。設定とログインもここに分け、本人がふだん使う `claude` には触らない。
    /// 大きいので、このひな形から作ったアプリどうしでは共有する。
    public static func place(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/SkillShell/claude")
    }

    static func own(home: URL) -> URL { place(home: home).appendingPathComponent(".local/bin/claude") }

    /// 自分で入れたものがあれば、それを使う。画面から起動したアプリにはシェルのPATHが渡らないため、入る場所を直接見る。
    public static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        [own(home: home).path, home.appendingPathComponent(".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first(where: FileManager.default.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    /// 必要なものだけを渡す。APIキーなどを渡さず、必ず本人のログインで動かすため。
    public static func environment(_ current: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let kept = ["HOME", "USER", "LOGNAME", "TMPDIR", "SHELL", "CLAUDE_CONFIG_DIR",
                    "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY"]
        var result = current.filter { kept.contains($0.key) }
        let home = current["HOME"] ?? NSHomeDirectory()
        result["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        result["LANG"] = "ja_JP.UTF-8"
        result["CLAUDE_CODE_DISABLE_AUTO_MEMORY"] = "1"
        result["CLAUDE_CODE_DISABLE_CLAUDE_MDS"] = "1"
        let folder = URL(fileURLWithPath: home)
        if FileManager.default.isExecutableFile(atPath: own(home: folder).path) {
            result["CLAUDE_CONFIG_DIR"] = place(home: folder).appendingPathComponent(".claude").path
            result["DISABLE_AUTOUPDATER"] = "1" // 自動更新は、本人の `claude` のほうを入れ替えてしまう。
        }
        return result
    }

    public static func check(_ claude: URL? = locate(), environment: [String: String] = environment(), timeout: TimeInterval = 20) async -> Status {
        guard let claude else { return .missing }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: run(claude, environment, timeout)) }
        }
    }

    private static func run(_ claude: URL, _ environment: [String: String], _ timeout: TimeInterval) -> Status {
        let process = Process()
        let output = Pipe()
        process.executableURL = claude
        process.arguments = ["auth", "status", "--json"]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .broken(error.localizedDescription) }
        let limit = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        limit.cancel()
        // メールアドレスなども返ってくるが、ログインの有無だけを見る。
        guard let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let loggedIn = info["loggedIn"] as? Bool else {
            return .broken("Claudeの状態を確かめられませんでした。")
        }
        return loggedIn ? .ready(claude) : .signedOut
    }
}
