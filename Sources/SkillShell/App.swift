import SkillShellCore
import SwiftUI

@main
enum Main {
    static func main() {
        // 相手のコマンドが先に終了していても、書き込みでアプリごと落ちないようにする。
        signal(SIGPIPE, SIG_IGN)
        // ビルド時に、アプリ自身のアイコンを作るために使う。
        let arguments = CommandLine.arguments
        if arguments.count == 3, arguments[1] == "--write-icon" {
            do {
                try AppExporter.icon(symbol: "square.grid.2x2.fill", color: "indigo", to: URL(fileURLWithPath: arguments[2]))
            } catch {
                FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
                exit(1)
            }
            return
        }
        SkillShellApp.main()
    }
}

struct SkillShellApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        Window(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "スキルアプリ", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 560, minHeight: 520)
                .task { await model.check() }
        }
        .defaultSize(width: 760, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                if model.single == nil { Button("スキルを追加…") { model.chooseSkill() } }
                Button("これまでの結果を開く") { model.showRuns() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard AppModel.shared.confirmDiscard() else { return .terminateCancel }
            AppModel.shared.current?.end()
            return .terminateNow
        }
    }
}

enum Palette {
    private static let colors: [String: NSColor] = [
        "red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow, "green": .systemGreen,
        "mint": .systemMint, "teal": .systemTeal, "blue": .systemBlue, "indigo": .systemIndigo,
        "purple": .systemPurple, "pink": .systemPink, "brown": .systemBrown, "gray": .systemGray,
    ]

    static func nsColor(_ name: String) -> NSColor {
        (colors[name] ?? .systemIndigo).usingColorSpace(.deviceRGB) ?? .systemIndigo
    }

    static func color(_ name: String) -> Color { Color(nsColor: colors[name] ?? .systemIndigo) }
}
