import SkillShellCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            switch model.status {
            case nil:
                ProgressView("準備しています")
            case .ready:
                if let run = model.current {
                    SkillView(run: run, onBack: model.single == nil ? { model.close() } : nil)
                        .id(ObjectIdentifier(run))
                } else if model.single != nil {
                    Text("このアプリのスキルを読み込めませんでした。").foregroundStyle(.secondary)
                } else {
                    HomeView()
                }
            case .missing, .signedOut, .broken:
                SetupView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .alert(item: $model.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .default(Text("OK")))
        }
    }
}

struct SkillIcon: View {
    let skill: Skill
    var size: CGFloat = 48

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(Palette.color(skill.color).gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: NSImage(systemSymbolName: skill.symbol, accessibilityDescription: nil) == nil
                    ? "sparkles" : skill.symbol)
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

struct HomeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("何をしますか？").font(.largeTitle.bold())
                    Spacer()
                    Button { model.chooseSkill() } label: { Label("スキルを追加", systemImage: "plus") }
                }
                if model.library.skills.isEmpty {
                    Text("スキルがまだありません。「スキルを追加」から、SKILL.md が入ったフォルダを選んでください。")
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 14)], spacing: 14) {
                    ForEach(model.library.skills) { skill in SkillCard(skill: skill) }
                }
                ForEach(model.library.problems) { problem in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("「\(problem.folder.lastPathComponent)」を読み込めません").bold()
                            Text(problem.message).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            .padding(28)
        }
        .dropDestination(for: URL.self) { urls, _ in
            urls.forEach(model.add)
            return !urls.isEmpty
        }
    }
}

private struct SkillCard: View {
    @EnvironmentObject private var model: AppModel
    let skill: Skill
    @State private var hovering = false

    var body: some View {
        Button { model.open(skill) } label: {
            HStack(alignment: .top, spacing: 14) {
                SkillIcon(skill: skill)
                VStack(alignment: .leading, spacing: 4) {
                    Text(skill.title).font(.title3.bold()).multilineTextAlignment(.leading)
                    Text(skill.summary).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(hovering ? Palette.color(skill.color) : Color.primary.opacity(0.1)))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("専用のアプリを作る…") { model.export(skill) }
            Button("フォルダを表示") { NSWorkspace.shared.activateFileViewerSelecting([skill.folder]) }
            if !skill.isBundled { Button("外す…", role: .destructive) { model.remove(skill) } }
        }
    }
}

/// 導入とログインは公式の手順に任せ、ここでは案内だけをする。
struct SetupView: View {
    @EnvironmentObject private var model: AppModel

    private var content: (title: String, message: String, command: String?) {
        switch model.status {
        case .missing:
            return ("Claudeの準備が必要です",
                    "このアプリは、Claudeの公式コマンドを使って動きます。次の1行をターミナルに貼り付けて、Returnキーを押してください。",
                    ClaudeCommand.installCommand)
        case .signedOut:
            return ("Claudeへのログインが必要です",
                    "次の1行をターミナルに貼り付けて、Returnキーを押してください。ログインの画面が開きます。",
                    ClaudeCommand.loginCommand())
        case .broken(let reason):
            return ("Claudeの状態を確かめられません", reason, nil)
        case .ready, nil:
            return ("", "", nil)
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "person.crop.circle.badge.checkmark").font(.system(size: 52)).foregroundStyle(.indigo)
            Text(content.title).font(.title.bold())
            Text(content.message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            if let command = content.command {
                HStack {
                    Text(command).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    CopyButton(text: command)
                }
                .padding(12)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                Button("ターミナルを開く") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
                }
            }
            Button("もう一度確かめる") { Task { await model.check() } }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: 520)
        .padding(32)
    }
}

struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                copied = false
            }
        } label: {
            Label(copied ? "コピーしました" : "コピー", systemImage: copied ? "checkmark" : "doc.on.doc")
        }
    }
}
