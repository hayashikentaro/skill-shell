import SkillShellCore
import SwiftUI

struct ResultView: View {
    @ObservedObject var run: RunModel
    @State private var request = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let notice = run.notice {
                        Label(notice, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).textSelection(.enabled)
                    }
                    if !run.files.isEmpty {
                        HStack(alignment: .firstTextBaseline) {
                            Text("できたファイル").font(.headline)
                            Text(run.delivered ? "「ダウンロード」に入っています" : "「ダウンロード」に入れられませんでした。「保存…」を押してください")
                                .foregroundStyle(run.delivered ? Color.secondary : Color.orange)
                            Spacer()
                            if run.delivered {
                                Button("フォルダを開く") { NSWorkspace.shared.activateFileViewerSelecting(run.files) }
                            }
                        }
                        ForEach(run.files, id: \.self) { FileRow(url: $0, delivered: run.delivered) }
                    }
                    if !run.result.isEmpty {
                        ResultText(text: run.result)
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1)))
                        CopyButton(text: run.result).controlSize(.large)
                    }
                }
                .padding(24)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if run.canFollowUp {
                    HStack(spacing: 8) {
                        Text("直す").font(.headline)
                        ForEach(run.skill.followUps, id: \.self) { text in Button(text) { run.followUp(text) } }
                    }
                }
                HStack {
                    if run.canFollowUp {
                        TextField("ほかに直したいところを書く", text: $request)
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                            .onSubmit { run.followUp(request) }
                        Button("直す") { run.followUp(request) }.controlSize(.large)
                            .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        Text("続けて直すことは、もうできません。").foregroundStyle(.secondary)
                        Spacer()
                        Button("入力に戻る") { run.back() }.controlSize(.large)
                    }
                    Button("新しく始める") { run.reset() }.controlSize(.large)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
    }
}

private struct FileRow: View {
    let url: URL
    let delivered: Bool
    @State private var problem: String?

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 32, height: 32)
            Text(url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let problem { Text(problem).foregroundStyle(.orange) }
            Button("開く") { NSWorkspace.shared.open(url) }
            if !delivered { Button("保存…", action: save).buttonStyle(.borderedProminent) }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            // 置き換えるかどうかは、保存画面で確認済み。
            try Data(contentsOf: url).write(to: target, options: .atomic)
            problem = nil
        } catch {
            problem = "保存できませんでした"
        }
    }
}

/// 見出し・箇条書き・太字だけを整える、軽い表示。
struct ResultText: View {
    let text: String

    enum Block: Equatable {
        case heading(String), bullet(String, depth: Int), paragraph(String), space
    }

    static func blocks(_ text: String) -> [Block] {
        text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return .space }
            let marks = line.prefix { $0 == "#" }.count
            if (1...6).contains(marks), line.dropFirst(marks).first == " " {
                return .heading(line.dropFirst(marks).trimmingCharacters(in: .whitespaces))
            }
            if ["- ", "* ", "+ "].contains(where: line.hasPrefix) {
                return .bullet(String(line.dropFirst(2)), depth: raw.prefix { $0 == " " }.count / 2)
            }
            return .paragraph(line)
        }
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let line): inline(line).font(.title3.bold()).padding(.top, 6)
                case .bullet(let line, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•")
                        inline(line)
                    }
                    .padding(.leading, CGFloat(min(depth, 4)) * 16)
                case .paragraph(let line): inline(line)
                case .space: Spacer().frame(height: 6)
                }
            }
        }
        .lineSpacing(3)
        .textSelection(.enabled)
    }
}
