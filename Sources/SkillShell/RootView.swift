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
                switch model.gate {
                case .checking: ProgressView("確かめています")
                case .ready: SkillView(run: run)
                case .needed, .preparing, .failed: SetupView(skill: run.skill)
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
