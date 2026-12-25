import AppKit
import SkillShellCore

/// スキル1つの、入力から結果までの状態。
@MainActor
final class RunModel: ObservableObject {
    enum Phase: Equatable {
        case form
        case running
        case question(id: String, [Question])
        case permission(id: String, title: String, detail: String, remember: String?)
        case done
        case failed(String)
    }

    let skill: Skill
    private let storage: Storage
    private let locate: () -> URL?
    private let tools: [URL]
    /// 動かしてみて、足りないものがわかったとき（ログインが切れている、`claude` がない、など）。
    var onMissing: ((Setup.Need) -> Void)?

    @Published var phase: Phase = .form
    @Published var values: [String: FieldValue]
    @Published var warning: String?
    /// 直しがうまくいかなかったときに、前の結果に添える説明。
    @Published private(set) var notice: String?
    /// 続きを頼めるか。AIとの会話が終わっていると、頼めない。
    @Published private(set) var canFollowUp = false
    @Published private(set) var activity = ""
    @Published private(set) var draft = ""
    @Published private(set) var result = ""
    @Published private(set) var files: [URL] = []
    /// できたファイルを「ダウンロード」に入れられたか。
    @Published private(set) var delivered = false
    @Published private(set) var startedAt = Date()

    private var session: ClaudeSession? { didSet { canFollowUp = session != nil } }
    private var folder: RunFolder?
    /// ファイルを写している途中の作業フォルダ。やめたときは、写し終わってから片づける。
    private var preparing: RunFolder?
    private var steps: StepRunner?
    private var delivering = false
    private var cancelling = false

    init(skill: Skill, storage: Storage, locate: @escaping () -> URL? = { ClaudeCommand.locate() },
         tools: [URL] = StepRunner.standardFolders) {
        self.skill = skill
        self.storage = storage
        self.locate = locate
        self.tools = tools
        values = Self.initialValues(skill.fields)
    }

    static func initialValues(_ fields: [Field]) -> [String: FieldValue] {
        Dictionary(uniqueKeysWithValues: fields.map { field in
            switch field.type {
            case .text, .line: return (field.id, .text(field.initial ?? ""))
            case .choice: return (field.id, .text(field.initial ?? field.options.first ?? ""))
            case .toggle: return (field.id, .toggle(field.initial == "true"))
            case .files: return (field.id, .files([]))
            }
        })
    }

    var isWorking: Bool {
        switch phase {
        case .running, .question, .permission: return true
        case .form, .done, .failed: return false
        }
    }

    /// 足りない入力。なければ nil。
    var missing: String? {
        if let field = skill.fields.first(where: { $0.required && values[$0.id]?.isEmpty != false }) {
            return "「\(field.label)」を入れてください"
        }
        let written = skill.fields.contains { $0.type != .choice && $0.type != .toggle }
        let empty = skill.fields.allSatisfy {
            $0.type == .choice || $0.type == .toggle || values[$0.id]?.isEmpty != false
        }
        return written && empty ? "入力してください" : nil
    }

    func addFiles(_ urls: [URL], to field: Field) {
        var current: [URL] = []
        if case .files(let files)? = values[field.id] { current = files }
        var problems: [String] = []
        // 別名（エイリアス）やリンクを渡されたら、元のファイルを使う。
        let urls = urls.map { (try? URL(resolvingAliasFileAt: $0, options: .withoutUI)) ?? $0 }
        for url in urls where !current.contains(url) {
            if let problem = RunFolder.reject(url, field: field, uses: skill.uses) {
                problems.append(problem)
            } else {
                if !field.multiple { current = [] }
                current.append(url)
            }
        }
        values[field.id] = .files(current)
        warning = problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    func start() {
        guard missing == nil, !isWorking else { return }
        end()
        warning = nil
        guard let claude = locate() else {
            onMissing?(.claude)
            return
        }
        guard let folder = try? RunFolder(skill: skill, storage: storage) else {
            warning = "作業の準備ができませんでした。空き容量を確かめてください。"
            return
        }
        result = ""
        files = []
        begin("準備しています")
        preparing = folder
        // ファイルがネットの上（iCloudなど）にあると、写すのに時間がかかる。画面が固まらないよう、裏で行う。
        DispatchQueue.global(qos: .userInitiated).async { [skill, values] in
            let made = Result { try folder.prompt(fields: skill.fields, values: values) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.preparing === folder else { return folder.cleanUp() }
                self.preparing = nil
                switch made {
                case .success(let prompt): self.launch(claude, folder, prompt)
                case .failure(let error):
                    folder.cleanUp()
                    self.phase = .form
                    self.warning = error.localizedDescription
                }
            }
        }
    }

    private func launch(_ claude: URL, _ folder: RunFolder, _ prompt: String) {
        self.folder = folder
        let session = ClaudeSession(claude: claude, skill: skill, run: folder)
        session.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
        }
        perform(skill.before) { [weak self] log in
            self?.session = session
            try session.start(prompt: prompt + (self?.skill.before.isEmpty == false ? folder.prepared(log: log) : ""))
        }
    }

    /// アプリ自身の処理を動かす。失敗したら、その理由を出して終わる。
    private func perform(_ list: [Step], then next: @escaping (String) throws -> Void) {
        guard let folder, !list.isEmpty else { return attempt { try next("") } }
        let runner = StepRunner(folders: tools)
        steps = runner
        runner.onLabel = { [weak self] label in MainActor.assumeIsolated { self?.activity = label; self?.draft = "" } }
        runner.onLine = { [weak self] line in MainActor.assumeIsolated { self?.draft = line } }
        runner.run(list, work: folder.work, fields: skill.fields, values: values) { [weak self] outcome in
            MainActor.assumeIsolated {
                guard let self, self.steps === runner else { return }
                self.steps = nil
                switch outcome {
                case .success(let log): self.attempt { try next(log) }
                case .failure(let error): self.fail(.other(error.message))
                }
            }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { fail(.other(error.localizedDescription)) }
    }

    func followUp(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard phase == .done, let session, !text.isEmpty else { return }
        begin("直しています")
        session.send("\(text)\n\n直したあとの成果の全文を、返答に書いてください。")
    }

    func answer(_ id: String, _ answers: [String: String]) {
        begin("続けています")
        session?.answer(id, answers)
    }

    func permit(_ id: String, remember host: String?) {
        begin("続けています")
        session?.allow(id, remember: host)
    }

    func refuse(_ id: String) {
        begin("続けています")
        session?.deny(id)
    }

    func cancel() {
        guard isWorking, !delivering else { return }
        if preparing != nil { return back() }
        if let steps {
            steps.cancel()
            self.steps = nil
            return interrupted()
        }
        guard let session else { return }
        begin("中止しています")
        cancelling = true
        session.interrupt()
        // 応答がないときは、待たせずに終わらせる。
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak session] in
            guard let self, let session, self.session === session, self.isWorking, self.cancelling else { return }
            self.end()
            self.interrupted()
        }
    }

    /// 入力を残したまま、最初の画面に戻る。
    func back() {
        end()
        phase = .form
    }

    /// 入力も消して、最初からやり直す。
    func reset() {
        back()
        values = Self.initialValues(skill.fields)
        warning = nil
    }

    /// 裏で動いているものを終わらせ、複製を片づける。結果は残る。
    func end() {
        preparing = nil
        steps?.cancel()
        steps = nil
        session?.stop()
        session = nil
        // 写している途中なら、終わってから片づける。
        if !delivering { folder?.cleanUp() }
        delivering = false
        folder = nil
    }

    private func begin(_ label: String) {
        activity = label
        draft = ""
        notice = nil
        cancelling = false
        startedAt = Date()
        phase = .running
    }

    /// 前の結果があれば、そこに戻る。
    private func interrupted() {
        if result.isEmpty { back() } else { phase = .done }
    }

    private func receive(_ event: SessionEvent) {
        switch event {
        // 中止を押したあとに届いた途中経過は、出さない。
        case .activity, .text, .question, .permission:
            if cancelling { return }
        case .finished, .interrupted, .failed, .closed: cancelling = false
        }
        switch event {
        case .activity(let label):
            activity = label
            draft = ""
        case .text(let text):
            draft += text
        case .question(let id, let questions):
            phase = .question(id: id, questions)
            NSApp?.requestUserAttention(.informationalRequest)
        case .permission(let id, let title, let detail, let remember):
            phase = .permission(id: id, title: title, detail: detail, remember: remember)
            NSApp?.requestUserAttention(.informationalRequest)
        case .finished(let text):
            perform(skill.after) { [weak self] _ in
                self?.deliver { self?.finish(text) }
            }
        case .interrupted:
            interrupted()
        case .failed(let failure):
            fail(failure)
        case .closed:
            session = nil
        }
    }

    /// できたファイルを「ダウンロード」に入れる。初回は macOS の確認が出て待つことがあるので、裏で行う。
    private func deliver(then next: @escaping () -> Void) {
        guard let folder else { return }
        activity = "「ダウンロード」に入れています"
        draft = ""
        delivering = true
        DispatchQueue.global(qos: .userInitiated).async {
            let made = Result { try folder.deliver() }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.folder === folder else { return folder.cleanUp() }
                self.delivering = false
                self.delivered = (try? made.get()) != nil
                self.files = (try? made.get()) ?? folder.outputs()
                next()
            }
        }
    }

    private func finish(_ text: String) {
        result = text
        folder?.keep(text: text)
        phase = .done
        NSApp?.requestUserAttention(.informationalRequest)
    }

    private func fail(_ failure: SessionEvent.Failure) {
        let reason: String
        var advice = ""
        switch failure {
        case .signedOut, .outdated:
            end()
            interrupted()
            onMissing?(failure == .signedOut ? .login : .claude)
            return
        case .limit(let date):
            let format = DateFormatter()
            format.locale = Locale(identifier: "ja_JP")
            format.setLocalizedDateFormatFromTemplate("MdHmm")
            let when = date.map { "\(format.string(from: $0))ごろに、また使えるようになります。" } ?? "しばらくしてから、もう一度試してください。"
            reason = "いまは、Claudeを使える量の上限に達しています。\n\(when)"
        case .other(let detail):
            reason = detail
            advice = "うまくいきませんでした。もう一度試してください。\n\n"
        }
        // できていた結果は、直しに失敗しても残す。
        if !result.isEmpty {
            notice = "直せませんでした。下は、直す前の結果です。\n\(reason)"
            phase = .done
            return
        }
        end()
        phase = .failed(advice + reason)
    }
}
