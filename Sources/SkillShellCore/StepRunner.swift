import Foundation

/// AIの前後に、アプリ自身が動かす決まった処理。何を動かすかは、アプリを作る人が `app.json` に書く。
public struct Step: Decodable, Equatable, Sendable {
    public let label: String
    public let run: [String]

    public init(label: String, run: [String]) {
        self.label = label
        self.run = run
    }

    /// `{work}` は作業フォルダ、`{欄のid}` は選ばれたファイル、`{欄のid.name}` は拡張子を除いた名前。
    static func placeholders(for fields: [Field]) -> [String] {
        ["{work}"] + fields.filter { $0.type == .files && $0.required && !$0.multiple }
            .flatMap { ["{\($0.id)}", "{\($0.id).name}"] }
    }

    func arguments(work: URL, fields: [Field], values: [String: FieldValue]) -> [String] {
        var table = ["{work}": work.path]
        for field in fields {
            guard case .files(let files)? = values[field.id], let file = files.first else { continue }
            table["{\(field.id)}"] = file.path
            table["{\(field.id).name}"] = file.deletingPathExtension().lastPathComponent
        }
        // 置き換えた後の文字を、もう一度置き換えないように、前から1回だけ見ていく。
        return run.dropFirst().map { argument in
            var result = "", rest = Substring(argument)
            while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
                let key = String(rest[open...close])
                result += rest[..<open] + (table[key] ?? key)
                rest = rest[rest.index(after: close)...]
            }
            return result + rest
        }
    }
}

/// 処理を順に動かす。メインスレッドから使い、通知もメインスレッドで届く。
public final class StepRunner {
    public var onLabel: ((String) -> Void)?
    public var onLine: ((String) -> Void)?

    private let folders: [URL]
    private let environment: [String: String]
    private var process: Process?
    private var log: [String] = []
    private var lastPlain = ""
    private var buffer = Data()
    private var cancelled = false

    /// 画面から起動したアプリにはシェルのPATHが渡らないため、道具の入る場所を直接見る。
    public static var standardFolders: [URL] { folders(home: FileManager.default.homeDirectoryForCurrentUser) }

    static func folders(home: URL) -> [URL] {
        [home.appendingPathComponent(".local/bin"),
         URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin")]
    }

    public init(folders: [URL] = StepRunner.standardFolders, environment: [String: String] = ClaudeCommand.environment()) {
        self.folders = folders
        self.environment = environment
    }

    public func run(_ steps: [Step], work: URL, fields: [Field], values: [String: FieldValue],
                    completion: @escaping (Result<String, SkillError>) -> Void) {
        guard let step = steps.first else {
            completion(.success(log.joined(separator: "\n")))
            return
        }
        let name = step.run[0]
        guard let tool = folders.map({ $0.appendingPathComponent(name) })
            .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            completion(.failure(SkillError("このアプリに必要な「\(name)」が、このMacに入っていません。")))
            return
        }
        onLabel?(step.label)
        start(tool, step.arguments(work: work, fields: fields, values: values), work: work) { [weak self] failure in
            guard let self, !self.cancelled else { return }
            if let failure { completion(.failure(failure)) } else {
                self.run(Array(steps.dropFirst()), work: work, fields: fields, values: values, completion: completion)
            }
        }
    }

    /// 止める。以後、通知は届かない。
    public func cancel() {
        cancelled = true
        onLabel = nil
        onLine = nil
        if let process, process.isRunning { ProcessTree.terminate(process.processIdentifier) }
    }

    private func start(_ tool: URL, _ arguments: [String], work: URL, done: @escaping (SkillError?) -> Void) {
        let process = Process(), output = Pipe(), group = DispatchGroup()
        self.process = process
        let first = log.count
        process.executableURL = tool
        process.arguments = arguments
        process.currentDirectoryURL = work
        process.environment = environment.merging(["PYTHONUNBUFFERED": "1"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        group.enter()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                self?.receive(data)
                if data.isEmpty { group.leave() }
            }
        }
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        do { try process.run() } catch {
            output.fileHandleForReading.readabilityHandler = nil
            process.terminationHandler = nil
            done(SkillError("「\(tool.lastPathComponent)」を動かせませんでした。\(error.localizedDescription)"))
            return
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            guard process.terminationStatus != 0 else { return done(nil) }
            let detail = self.log.dropFirst(first).suffix(6).joined(separator: "\n")
            done(SkillError(detail.isEmpty ? "「\(tool.lastPathComponent)」が途中で終わりました。" : detail))
        }
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        // 進み具合の表示は、改行せずに同じ行を書き直すことがある。
        while let end = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            line(String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self))
            buffer = Data(buffer[buffer.index(after: end)...])
        }
        if data.isEmpty, !buffer.isEmpty {
            line(String(decoding: buffer, as: UTF8.self))
            buffer = Data()
        }
    }

    private func line(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if let bar = text.range(of: #"\d+%\|"#, options: .regularExpression) {
            onLine?("\(lastPlain) \(text[bar].dropLast())")
            return
        }
        lastPlain = text
        log.append(text)
        // 道具の案内文は使う人には難しいことがあるので、「…」で終わる途中経過だけを見せる。
        if text.hasSuffix("…") { onLine?(text) }
    }
}
