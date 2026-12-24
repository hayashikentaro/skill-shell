import AppKit
import SkillShellCore

struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    nonisolated static let skillKey = "SkillShellSkillID"

    /// nil の間は確認中。
    @Published private(set) var status: ClaudeCommand.Status?
    @Published private(set) var library = SkillLibrary()
    @Published private(set) var current: RunModel?
    @Published var notice: Notice?

    let storage: Storage
    /// 1つのスキル専用に書き出したアプリなら、そのスキルのフォルダ名。
    let single: String?
    private let bundled: URL?

    init(
        storage: Storage = .standard,
        single: String? = Bundle.main.object(forInfoDictionaryKey: AppModel.skillKey) as? String,
        bundled: URL? = Bundle.main.resourceURL?.appendingPathComponent("Skills", isDirectory: true),
        status: ClaudeCommand.Status? = nil
    ) {
        self.storage = storage
        self.single = single
        self.bundled = bundled
        self.status = status
        reload()
    }

    func reload() {
        library = SkillLibrary(bundled: bundled, user: single == nil ? storage.skills : nil)
        if let single, current == nil, let skill = library.skills.first(where: { $0.id == single }) { open(skill) }
    }

    func check() async {
        status = nil
        status = await ClaudeCommand.check()
    }

    func open(_ skill: Skill) {
        let run = RunModel(skill: skill, storage: storage)
        run.onSignedOut = { [weak self] in self?.status = .signedOut }
        current = run
    }

    func close() {
        guard single == nil, confirmDiscard() else { return }
        current?.end()
        current = nil
    }

    /// 実行中なら、やめてよいかを聞く。
    func confirmDiscard() -> Bool {
        guard let current, current.isWorking else { return true }
        let alert = NSAlert()
        alert.messageText = "まだ途中です。やめますか？"
        alert.informativeText = "やめると、ここまでの作業は残りません。"
        alert.addButton(withTitle: "続ける")
        alert.addButton(withTitle: "やめる")
        return alert.runModal() == .alertSecondButtonReturn
    }

    func chooseSkill() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "SKILL.md が入っているフォルダを選んでください"
        panel.prompt = "追加"
        if panel.runModal() == .OK, let url = panel.url { add(url) }
    }

    func add(_ folder: URL) {
        do {
            let skill = try SkillLibrary.add(from: folder, to: storage.skills)
            reload()
            let extra = skill.hasManifest ? "" : "\n画面の定義（app.json）がないため、文章とファイルだけの画面で動かします。"
            notice = Notice(title: "「\(skill.title)」を追加しました", message: skill.abilities + extra)
        } catch {
            notice = Notice(title: "追加できませんでした", message: error.localizedDescription)
        }
    }

    func remove(_ skill: Skill) {
        let alert = NSAlert()
        alert.messageText = "「\(skill.title)」を外しますか？"
        alert.informativeText = "スキルのフォルダはゴミ箱に移ります。"
        alert.addButton(withTitle: "外す")
        alert.addButton(withTitle: "キャンセル")
        guard !skill.isBundled, alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try FileManager.default.trashItem(at: skill.folder, resultingItemURL: nil)
        } catch {
            notice = Notice(title: "外せませんでした", message: error.localizedDescription)
        }
        reload()
    }

    func export(_ skill: Skill) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = skill.title.replacingOccurrences(of: "/", with: "-") + ".app"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "「\(skill.title)」だけを開く、専用のアプリを作ります"
        panel.prompt = "作る"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AppExporter.export(skill: skill, from: Bundle.main.bundleURL, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            notice = Notice(title: "アプリを作れませんでした", message: error.localizedDescription)
        }
    }

    func showRuns() {
        try? FileManager.default.createDirectory(at: storage.runs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(storage.runs)
    }
}

extension Skill {
    /// 追加する前後に見せる、このスキルができることの説明。
    var abilities: String {
        var lines = ["渡したファイルの複製を読み、新しいファイルを作ります。"]
        if uses.contains(.web) { lines.append("インターネットで調べます。") }
        if uses.contains(.commands) { lines.append("このMacで処理を実行します。実行の前に、毎回確認します。") }
        return lines.joined(separator: "\n")
    }
}
