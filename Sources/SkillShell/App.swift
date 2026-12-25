import SkillShellCore
import SwiftUI

@main
enum Main {
    static func main() {
        // 相手のコマンドが先に終了していても、書き込みでアプリごと落ちないようにする。
        signal(SIGPIPE, SIG_IGN)
        SkillShellApp.main()
    }
}

struct SkillShellApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 560, minHeight: 520)
                .task { await model.check() }
        }
        .defaultSize(width: 760, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新しく始める") { model.startOver() }.keyboardShortcut("n")
                Button("これまでの結果を開く") { model.showRuns() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard AppModel.shared.confirmDiscard() else {
                // 赤いボタンで閉じようとしたときは、もう窓が消えているので、出し直す。
                DispatchQueue.main.async { NSApp.windows.first { $0.styleMask.contains(.closable) }?.makeKeyAndOrderFront(nil) }
                return .terminateCancel
            }
            AppModel.shared.end()
            return .terminateNow
        }
    }
}
