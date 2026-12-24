import Foundation

/// このMacに入っている公式の `claude` コマンドを探し、使える状態かを確かめる。
public enum ClaudeCommand {
    public enum Status: Equatable, Sendable {
        case ready(URL)
        case missing
        case signedOut
        case broken(String)
    }

    public static let installCommand = "curl -fsSL https://claude.ai/install.sh | bash"

    /// ターミナルに貼る1行。入っている場所が人によって違うため、見つけた場所をそのまま使う。
    public static func loginCommand(_ claude: URL? = locate()) -> String {
        let path = claude?.path ?? "claude"
        return (path.contains(" ") ? "'\(path)'" : path) + " auth login"
    }

    /// 画面から起動したアプリにはシェルのPATHが渡らないため、入る場所を直接見る。
    public static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        [home.appendingPathComponent(".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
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
        return result
    }

    public static func check(_ claude: URL? = locate(), timeout: TimeInterval = 20) async -> Status {
        guard let claude else { return .missing }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: run(claude, timeout: timeout)) }
        }
    }

    private static func run(_ claude: URL, timeout: TimeInterval) -> Status {
        let process = Process()
        let output = Pipe()
        process.executableURL = claude
        process.arguments = ["auth", "status", "--json"]
        process.environment = environment()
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
