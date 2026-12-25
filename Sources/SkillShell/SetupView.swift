import SkillShellCore
import SwiftUI

/// 初回だけの準備。中で何を入れているかは見せず、押すボタンを1つにする。
struct SetupView: View {
    @EnvironmentObject private var model: AppModel
    let skill: Skill

    var body: some View {
        VStack(spacing: 18) {
            SkillIcon(skill: skill, size: 72)
            switch model.gate {
            case .checking, .ready:
                ProgressView("確かめています")
            case .needed(let needs):
                let first = needs != [.login]
                Text(first ? "はじめに、1回だけ準備をします" : "Claudeへのログインが必要です").font(.title.bold())
                VStack(spacing: 8) {
                    if first { Text("このアプリは、AIの「Claude」で動きます。必要なものは、自動で入ります。") }
                    if first, needs.contains(.tools), let note = skill.setup { Text(note) }
                    if needs.contains(.login) {
                        Text("\(first ? "途中で" : "")ブラウザが開いたら、ご自分のClaudeでログインして「承認」を押してください。")
                    }
                }
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                Button(first ? "準備をはじめる" : "ログインする") { model.prepare() }
                    .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            case .preparing(let progress):
                let login = progress.need == .login
                Text(login ? "ブラウザで「承認」を押してください" : "準備しています").font(.title.bold())
                ProgressView()
                Text(login ? "承認すると、自動で次に進みます。" : progress.detail.isEmpty ? "そのままお待ちください。" : progress.detail)
                    .foregroundStyle(.secondary).monospacedDigit()
                HStack {
                    if login { Button("ブラウザをもう一度開く") { model.prepare() } }
                    Button("やめる") { model.stopPreparing() }
                }
            case .failed(let message):
                Text("準備が終わりませんでした").font(.title.bold())
                Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary).textSelection(.enabled)
                Button("もう一度試す") { model.prepare() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .frame(maxWidth: 520)
        .padding(32)
    }
}
