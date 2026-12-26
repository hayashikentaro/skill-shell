import Foundation

/// 初回の準備。足りないものだけを、公式の方法で順にそろえる。使う人には、手順もコマンドも見せない。
/// メインスレッドから使い、通知もメインスレッドで届く。
public final class Setup {
    public enum Need: Equatable, Sendable {
        /// 公式の `claude` を、アプリ専用の場所に入れる。
        case claude
        /// スキルが使う道具を、スキルに付いている install.sh で入れる。
        case tools
        /// 本人のアカウントでログインする。画面は公式のものだけを使い、結果は受け取らない。
        case login
    }

    public struct Progress: Equatable, Sendable {
        public var need: Need
        public var detail: String
    }

    public static let installerName = "install.sh"

    private let skill: Skill
    private let storage: Storage
    private let home: URL
    private let folders: [URL]
    private let installer: [String]
    /// 専用の `claude` を入れ直したとき、前のログインが残っていた。
    private var loggedIn = false
    private var runner: StepRunner?
    private var login: Process?
    private var stopped = false

    public init(skill: Skill, storage: Storage, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                folders: [URL]? = nil, installer: [String] = Setup.officialInstaller) {
        self.skill = skill
        self.storage = storage
        self.home = home
        self.folders = folders ?? StepRunner.folders(home: home)
        self.installer = installer
    }

    private var environment: [String: String] { environment(["HOME": home.path]) }

    private func environment(_ changes: [String: String]) -> [String: String] {
        ClaudeCommand.environment(ProcessInfo.processInfo.environment.merging(changes) { $1 })
    }

    /// 公式の導入スクリプトを、最後まで受け取ってから動かす。途中で切れたものを動かさないため。
    public static let officialInstaller = ["-c", """
        file="$(mktemp)" && trap 'rm -f "$file"' EXIT
        curl -fsSL --retry 3 -o "$file" https://claude.ai/install.sh && /bin/bash "$file"
        """]

    /// 足りないもの。順番どおりに用意する。`outdated` は、今ある `claude` が古くて使えないとわかっているとき。
    public func needs(outdated: Bool = false) async -> [Need] {
        let tools: [Need] = toolsAreMissing ? [.tools] : []
        switch await ClaudeCommand.check(ClaudeCommand.locate(home: home), environment: environment) {
        case .ready where !outdated: return tools
        case .signedOut where !outdated: return tools + [.login]
        default: return [.claude] + tools + [.login]
        }
    }

    // MARK: 道具

    private var script: URL? {
        let url = skill.folder.appendingPathComponent(Self.installerName)
        return skill.tools.isEmpty || !FileManager.default.fileExists(atPath: url.path) ? nil : url
    }

    private var toolsAreMissing: Bool {
        script != nil && !skill.tools.allSatisfy { name in
            folders.contains { FileManager.default.isExecutableFile(atPath: $0.appendingPathComponent(name).path) }
        }
    }

    /// 道具を入れたときのアプリの版を書いておく場所。
    private var mark: URL { storage.root.appendingPathComponent("道具の版.txt") }

    /// 道具はあるが、アプリのほうが新しい。
    public var toolsAreOld: Bool {
        script != nil && !toolsAreMissing && (try? String(contentsOf: mark, encoding: .utf8)) != skill.version
    }

    // MARK: 用意する

    public func run(_ needs: [Need], onProgress: @escaping (Progress) -> Void,
                    completion: @escaping (Result<Void, SkillError>) -> Void) {
        guard !stopped else { return }
        guard let need = needs.first else { return completion(.success(())) }
        onProgress(Progress(need: need, detail: ""))
        let next: (SkillError?) -> Void = { [weak self] failure in
            guard let self, !self.stopped else { return }
            if let failure { return completion(.failure(failure)) }
            self.run(Array(needs.dropFirst()), onProgress: onProgress, completion: completion)
        }
        switch need {
        case .claude:
            let place = ClaudeCommand.place(home: home)
            // 公式のスクリプトは、同じ版があると、壊れていても入れ直さない。設定とログインは残す。
            try? FileManager.default.removeItem(at: place.appendingPathComponent(".local"))
            try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            // 公式のスクリプトは、ホームの下に入れる。ホームを専用の場所に見せて、本人の `claude` を入れ替えさせない。
            let inside = environment(["HOME": place.path, "CLAUDE_CONFIG_DIR": place.appendingPathComponent(".claude").path])
            bash(installer, environment: inside, onLine: { _ in }) { [weak self] failure in
                guard let self else { return }
                let failed = SkillError("必要なものを取得できませんでした。インターネットの接続を確かめて、もう一度試してください。")
                guard failure == nil else { return next(failed) }
                // 「入った」と言われても、動くとは限らない。
                Task { @MainActor in
                    switch await ClaudeCommand.check(ClaudeCommand.own(home: self.home), environment: self.environment) {
                    case .ready: self.loggedIn = true; next(nil)
                    case .signedOut: next(nil)
                    case .missing, .broken: next(failed)
                    }
                }
            }
        case .tools:
            guard let script else { return next(nil) }
            bash([script.path], environment: environment, onLine: { onProgress(Progress(need: need, detail: $0)) }) { [weak self] failure in
                guard let self else { return }
                if failure == nil {
                    try? FileManager.default.createDirectory(at: self.storage.root, withIntermediateDirectories: true)
                    try? self.skill.version.write(to: self.mark, atomically: true, encoding: .utf8)
                }
                // 理由は、最後の行に書かれている。
                next(failure.map { SkillError($0.message.split(separator: "\n").last.map(String.init) ?? $0.message) })
            }
        case .login:
            if loggedIn { next(nil) } else { signIn(next) }
        }
    }

    private func bash(_ arguments: [String], environment: [String: String], onLine: @escaping (String) -> Void, done: @escaping (SkillError?) -> Void) {
        let runner = StepRunner(folders: [URL(fileURLWithPath: "/bin")], environment: environment)
        self.runner = runner
        runner.onLine = onLine
        runner.run([Step(label: "", run: ["bash"] + arguments)], work: home, fields: [], values: [:]) { [weak self] outcome in
            self?.runner = nil
            if case .failure(let error) = outcome { done(error) } else { done(nil) }
        }
    }

    /// 公式のログインを動かし、終わるのを待つ。表示や確認コードは読まない。
    private func signIn(_ done: @escaping (SkillError?) -> Void) {
        let failed = SkillError("ログインを確かめられませんでした。もう一度試して、開いたページで「承認」を押してください。")
        guard let claude = ClaudeCommand.locate(home: home) else { return done(failed) }
        let process = Process()
        process.executableURL = claude
        process.arguments = ["auth", "login"]
        process.environment = environment
        process.currentDirectoryURL = home
        process.standardInput = Pipe() // 閉じると、待たずに終わってしまうことがある。
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [environment] _ in
            Task { @MainActor in
                if case .ready = await ClaudeCommand.check(claude, environment: environment) { done(nil) } else { done(failed) }
            }
        }
        login = process
        do { try process.run() } catch { done(failed) }
    }

    /// 止める。以後、通知は届かない。
    public func cancel() {
        stopped = true
        runner?.cancel()
        runner = nil
        if let login, login.isRunning { ProcessTree.terminate(login.processIdentifier) }
        login = nil
    }
}
