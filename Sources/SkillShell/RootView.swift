import SkillShellCore
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            switch model.run {
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.secondary).padding(32)
            case .success(let run):
                switch model.status {
                case nil: ProgressView("準備しています")
                case .ready: SkillView(run: run)
                case .missing, .signedOut, .broken: SetupView(skill: run.skill)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct SkillIcon: View {
    let skill: Skill
    var size: CGFloat = 48

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(Color(nsColor: Palette.color(skill.color)).gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: skill.symbol)
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// 導入とログインは公式の手順に任せ、ここでは案内だけをする。
struct SetupView: View {
    @EnvironmentObject private var model: AppModel
    let skill: Skill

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
            SkillIcon(skill: skill, size: 72)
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
