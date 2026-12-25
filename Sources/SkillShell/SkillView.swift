import SkillShellCore
import SwiftUI

struct SkillView: View {
    @ObservedObject var run: RunModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                SkillIcon(skill: run.skill, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(run.skill.title).font(.title2.bold())
                    Text(run.skill.summary).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            Divider()
            switch run.phase {
            case .form: FormView(run: run)
            case .running: WorkingView(run: run)
            case .question(let id, let questions): QuestionView(run: run, id: id, questions: questions).id(id)
            case .permission(let id, let title, let detail, let remember):
                PermissionView(run: run, id: id, title: title, detail: detail, remember: remember).id(id)
            case .done: ResultView(run: run)
            case .failed(let message): FailedView(run: run, message: message)
            }
        }
        .tint(Color(nsColor: Palette.color(run.skill.color)))
    }
}

private struct FormView: View {
    @ObservedObject var run: RunModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(run.skill.fields) { field in
                        VStack(alignment: .leading, spacing: 7) {
                            if field.type != .toggle {
                                HStack(spacing: 6) {
                                    Text(field.label).font(.headline)
                                    if field.required { Text("必須").font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                            FieldInput(run: run, field: field)
                            if let help = field.help { Text(help).font(.callout).foregroundStyle(.secondary) }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                if let warning = run.warning {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if let missing = run.missing {
                    Text(missing).foregroundStyle(.secondary)
                }
                Spacer()
                Button { run.start() } label: { Text(run.skill.button).font(.headline).padding(.horizontal, 18) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(run.missing != nil)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
    }
}

private struct FieldInput: View {
    @ObservedObject var run: RunModel
    let field: Field

    private var text: Binding<String> {
        Binding {
            if case .text(let value)? = run.values[field.id] { return value }
            return ""
        } set: { run.values[field.id] = .text($0) }
    }

    private var toggle: Binding<Bool> {
        Binding { run.values[field.id] == .toggle(true) } set: { run.values[field.id] = .toggle($0) }
    }

    var body: some View {
        switch field.type {
        case .line:
            TextField(field.placeholder ?? "", text: text)
                .textFieldStyle(.roundedBorder).controlSize(.large).accessibilityLabel(field.label)
        case .text:
            TextEditor(text: text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 130, maxHeight: 260)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.15)))
                .overlay(alignment: .topLeading) {
                    if text.wrappedValue.isEmpty, let hint = field.placeholder {
                        Text(hint).foregroundStyle(.tertiary).padding(.horizontal, 13).padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(field.label)
        case .choice:
            Picker(field.label, selection: text) {
                ForEach(field.options, id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .modifier(ChoiceStyle(few: field.options.count <= 4))
        case .toggle:
            Toggle(field.label, isOn: toggle).toggleStyle(.checkbox)
        case .files:
            FilesInput(run: run, field: field)
        }
    }
}

private struct ChoiceStyle: ViewModifier {
    let few: Bool

    func body(content: Content) -> some View {
        if few {
            content.pickerStyle(.segmented).fixedSize()
        } else {
            content.pickerStyle(.menu).fixedSize()
        }
    }
}

private struct FilesInput: View {
    @ObservedObject var run: RunModel
    let field: Field
    @State private var targeted = false

    private var files: [URL] {
        if case .files(let files)? = run.values[field.id] { return files }
        return []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: choose) {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc").font(.system(size: 26))
                    Text("ここにファイルを入れる").font(.headline)
                    Text("ドラッグするか、クリックして選びます").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 104)
                .background(targeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03),
                            in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(targeted ? Color.accentColor : Color.primary.opacity(0.2),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [6])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dropDestination(for: URL.self) { urls, _ in
                run.addFiles(urls, to: field)
                return true
            } isTargeted: { targeted = $0 }
            ForEach(files, id: \.self) { url in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 20, height: 20)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { run.values[field.id] = .files(files.filter { $0 != url }) } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(url.lastPathComponent)を外す")
                }
            }
            Text("元のファイルは変わりません。").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = field.multiple
        panel.canChooseDirectories = false
        panel.prompt = "選ぶ"
        if panel.runModal() == .OK { run.addFiles(panel.urls, to: field) }
    }
}

private struct WorkingView: View {
    @ObservedObject var run: RunModel

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView().controlSize(.large)
            Text(run.activity).font(.title3.bold())
            TimelineView(.periodic(from: run.startedAt, by: 1)) { context in
                let seconds = Int(context.date.timeIntervalSince(run.startedAt))
                Text(seconds < 10 ? " " : seconds < 60 ? "\(seconds)秒たちました" : "\(seconds / 60)分\(seconds % 60)秒たちました")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            if !run.draft.isEmpty {
                Text(run.draft.suffix(400)).foregroundStyle(.secondary).lineLimit(6)
                    .frame(maxWidth: 520, alignment: .leading)
            }
            Spacer()
            Button("中止") { run.cancel() }.controlSize(.large).keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}

private struct QuestionView: View {
    @ObservedObject var run: RunModel
    let id: String
    let questions: [Question]
    @State private var chosen: [String: Set<String>] = [:]
    @State private var other: [String: String] = [:]

    private func answer(_ question: Question) -> String {
        let picked = question.options.map(\.label).filter { chosen[question.id]?.contains($0) == true }
        let typed = (other[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (picked + (typed.isEmpty ? [] : [typed])).joined(separator: ", ")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(questions) { question in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(question.text).font(.title3.bold())
                            if question.multiSelect { Text("いくつでも選べます").foregroundStyle(.secondary) }
                            ForEach(question.options, id: \.label) { option in row(question, option) }
                            TextField("ほかの答えを書く", text: Binding {
                                other[question.id] ?? ""
                            } set: { typed in
                                other[question.id] = typed
                                if !question.multiSelect, !typed.isEmpty { chosen[question.id] = [] }
                            })
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("中止") { run.cancel() }.controlSize(.large)
                Spacer()
                Button {
                    run.answer(id, Dictionary(questions.map { ($0.text, answer($0)) }) { first, _ in first })
                } label: { Text("これで続ける").font(.headline).padding(.horizontal, 18) }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(questions.contains { answer($0).isEmpty })
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
    }

    private func row(_ question: Question, _ option: Question.Option) -> some View {
        let isOn = chosen[question.id]?.contains(option.label) == true
        return Button {
            if question.multiSelect {
                chosen[question.id, default: []].formSymmetricDifference([option.label])
            } else {
                chosen[question.id] = [option.label]
                other[question.id] = ""
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label).font(.headline)
                    if !option.description.isEmpty { Text(option.description).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isOn ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: isOn ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct PermissionView: View {
    @ObservedObject var run: RunModel
    let id: String
    let title: String
    let detail: String
    let remember: String?

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "hand.raised.fill").font(.system(size: 44)).foregroundStyle(.orange)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            ScrollView {
                Text(detail).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .frame(maxWidth: 540, maxHeight: 180)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            Text("よくわからないときは「許可しない」を選んでください。").foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("許可しない") { run.refuse(id) }.controlSize(.large).keyboardShortcut(.cancelAction)
                Button(remember == nil ? "今回だけ許可" : "許可") { run.permit(id, remember: remember) }.controlSize(.large)
            }
            Spacer()
        }
        .padding(24)
    }
}

private struct FailedView: View {
    @ObservedObject var run: RunModel
    let message: String

    private var text: some View {
        Text(message).multilineTextAlignment(.center).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 520)
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundStyle(.orange)
            // 長い理由でも、下のボタンが押し出されないようにする。
            ViewThatFits(in: .vertical) {
                text
                ScrollView { text }
            }
            .frame(maxHeight: 280)
            Button("入力に戻る") { run.back() }.buttonStyle(.borderedProminent).controlSize(.large)
            Spacer()
        }
        .padding(24)
    }
}
