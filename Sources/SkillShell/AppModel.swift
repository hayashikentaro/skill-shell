import AppKit
import SkillShellCore

/// アプリ全体の状態。1つのアプリは、1つのスキルだけを持つ。
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel(
        skill: Result { try Skill.bundled(in: Bundle.main.resourceURL) },
        storage: Storage(appID: Bundle.main.bundleIdentifier ?? "local.skillshell"))

    /// 使い始める前の状態。
    enum Gate: Equatable {
        case checking
        case needed([Setup.Need])
        case preparing(Setup.Progress)
        case failed(String)
        case ready
    }

    @Published private(set) var gate: Gate
    let run: Result<RunModel, Error>
    private let storage: Storage
    private let makeSetup: (Skill) -> Setup
    private var setup: Setup?
    private var updating = false
    /// 動かしてみてわかった、足りないもの。調べただけでは「足りている」に見えるので、用意が済むまで覚えておく。
    private var missing: Setup.Need?

    init(skill: Result<Skill, Error>, storage: Storage, gate: Gate = .checking, setup: ((Skill) -> Setup)? = nil) {
        self.storage = storage
        self.gate = gate
        makeSetup = setup ?? { Setup(skill: $0, storage: storage) }
        run = skill.map { RunModel(skill: $0, storage: storage) }
        (try? run.get())?.onMissing = { [weak self] need in Task { await self?.check(missing: need) } }
    }

    /// 足りないものがあるかを確かめる。
    func check(missing found: Setup.Need? = nil) async {
        guard let skill = try? run.get().skill else { return }
        if let found { missing = found }
        gate = .checking
        let setup = makeSetup(skill)
        let (needs, problem) = await self.needs(setup)
        if let problem { gate = .failed(problem) } else if !needs.isEmpty { gate = .needed(needs) }
        else if setup.toolsAreOld { start([.tools], updating: true) } else { gate = .ready }
    }

    private func needs(_ setup: Setup) async -> (needs: [Setup.Need], problem: String?) {
        var (needs, problem) = await setup.needs()
        if let missing, !needs.contains(missing) { needs = missing == .claude ? [.claude] + needs : needs + [missing] }
        return (needs, problem)
    }

    /// 足りないものを確かめ直してから用意する。前に途中で止まっていても、続きから進む。
    func prepare() {
        guard let skill = try? run.get().skill else { return }
        stopSetup()
        gate = .checking
        Task {
            let (needs, problem) = await self.needs(makeSetup(skill))
            guard gate == .checking else { return }
            // 入っているのに答えない `claude` は、入れ直す。
            start(problem == nil || needs.contains(.claude) ? needs : [.claude] + needs)
        }
    }

    /// `updating` は、アプリが新しくなったときの道具の入れ直し。失敗しても、今ある道具で使い始められる。
    private func start(_ needs: [Setup.Need], updating: Bool = false) {
        guard !needs.isEmpty, let skill = try? run.get().skill else { return gate = .ready }
        let setup = makeSetup(skill)
        self.setup = setup
        self.updating = updating
        setup.run(needs) { [weak self] progress in
            MainActor.assumeIsolated { self?.gate = .preparing(progress) }
        } completion: { [weak self] outcome in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.setup = nil
                NSApp?.activate(ignoringOtherApps: true) // ブラウザから、アプリに戻す。
                if case .failure(let error) = outcome, !updating { self.gate = .failed(error.message); return }
                if !updating { self.missing = nil }
                // 入れ直しただけのときは、ログインが要るかがまだわからない。
                if needs.contains(.claude), !needs.contains(.login) { Task { await self.check() } } else { self.gate = .ready }
            }
        }
    }

    func stopPreparing() {
        stopSetup()
        // 入れ直しをやめたときは、今ある道具のまま使い始める。
        if updating { gate = .ready } else { Task { await check() } }
    }

    private func stopSetup() {
        setup?.cancel()
        setup = nil
    }

    /// 実行中なら、やめてよいかを聞く。
    func confirmDiscard() -> Bool {
        guard let run = try? run.get(), run.isWorking else { return true }
        let alert = NSAlert()
        alert.messageText = "まだ途中です。やめますか？"
        alert.informativeText = "やめると、ここまでの作業は残りません。"
        alert.addButton(withTitle: "続ける")
        alert.addButton(withTitle: "やめる")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func startOver() {
        guard confirmDiscard() else { return }
        (try? run.get())?.reset()
    }

    func end() {
        stopSetup()
        (try? run.get())?.end()
    }

    func showRuns() {
        try? FileManager.default.createDirectory(at: storage.runs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(storage.runs)
    }
}
