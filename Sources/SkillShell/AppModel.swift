import AppKit
import SkillShellCore

/// アプリ全体の状態。1つのアプリは、1つのスキルだけを持つ。
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel(
        skill: Result { try Skill.bundled(in: Bundle.main.resourceURL) },
        storage: Storage(appID: Bundle.main.bundleIdentifier ?? "local.skillshell"))

    /// nil の間は確認中。
    @Published private(set) var status: ClaudeCommand.Status?
    let run: Result<RunModel, Error>
    private let storage: Storage

    init(skill: Result<Skill, Error>, storage: Storage, status: ClaudeCommand.Status? = nil) {
        self.storage = storage
        self.status = status
        run = skill.map { RunModel(skill: $0, storage: storage) }
        (try? run.get())?.onSignedOut = { [weak self] in self?.status = .signedOut }
    }

    func check() async {
        status = nil
        status = await ClaudeCommand.check()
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

    func end() { (try? run.get())?.end() }

    func showRuns() {
        try? FileManager.default.createDirectory(at: storage.runs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(storage.runs)
    }
}
