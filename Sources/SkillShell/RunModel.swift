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
    var onSignedOut: (() -> Void)?

    @Published var phase: Phase = .form
    @Published var values: [String: FieldValue]
    @Published var warning: String?
    @Published private(set) var activity = ""
    @Published private(set) var draft = ""
    @Published private(set) var result = ""
    @Published private(set) var files: [URL] = []
    @Published private(set) var startedAt = Date()

    private var session: ClaudeSession?
    private var folder: RunFolder?
    private var steps: StepRunner?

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
            onSignedOut?()
            return
        }
        do {
            let folder = try RunFolder(skill: skill, storage: storage)
            self.folder = folder
            let prompt = try folder.prompt(fields: skill.fields, values: values)
            let session = ClaudeSession(claude: claude, skill: skill, run: folder)
            session.onEvent = { [weak self] event in
                MainActor.assumeIsolated { self?.receive(event) }
            }
            begin("準備しています")
            result = ""
            files = []
            perform(skill.before) { [weak self] log in
                self?.session = session
                try session.start(prompt: prompt + (self?.skill.before.isEmpty == false ? folder.prepared(log: log) : ""))
            }
        } catch {
            end()
            phase = .form
            warning = error.localizedDescription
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
        guard isWorking else { return }
        if let steps {
            steps.cancel()
            self.steps = nil
            return interrupted()
        }
        guard let session else { return }
        activity = "中止しています"
        phase = .running
        session.interrupt()
        // 応答がないときは、待たせずに終わらせる。
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak session] in
            guard let self, let session, self.session === session, self.isWorking,
                  self.activity == "中止しています" else { return }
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
        steps?.cancel()
        steps = nil
        session?.stop()
        session = nil
        folder?.cleanUp()
        folder = nil
    }

    private func begin(_ label: String) {
        activity = label
        draft = ""
        startedAt = Date()
        phase = .running
    }

    private func interrupted() {
        // 続きを頼めるのは、AIとの会話が残っているときだけ。
        if result.isEmpty || session == nil { back() } else { phase = .done }
    }

    private func receive(_ event: SessionEvent) {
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
                guard let self else { return }
                self.result = text
                self.files = self.folder?.outputs() ?? []
                self.folder?.keep(text: text)
                self.phase = .done
                NSApp?.requestUserAttention(.informationalRequest)
            }
        case .interrupted:
            files = folder?.outputs() ?? []
            interrupted()
        case .failed(let failure):
            fail(failure)
        }
    }

    private func fail(_ failure: SessionEvent.Failure) {
        end()
        switch failure {
        case .signedOut:
            phase = .form
            onSignedOut?()
        case .limit(let date):
            let format = DateFormatter()
            format.locale = Locale(identifier: "ja_JP")
            format.setLocalizedDateFormatFromTemplate("MdHmm")
            let when = date.map { "\(format.string(from: $0))ごろに、また使えるようになります。" } ?? "しばらくしてから、もう一度試してください。"
            phase = .failed("いまは、Claudeを使える量の上限に達しています。\n\(when)")
        case .other(let detail):
            phase = .failed("うまくいきませんでした。もう一度試してください。\n\n\(detail)")
        }
    }
}
