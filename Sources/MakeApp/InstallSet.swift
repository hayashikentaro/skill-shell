import CryptoKit
import Foundation
import SkillShellCore

/// 人に渡す1組。アプリのzipと、Claudeに貼ると導入が進む文章。
enum InstallSet {
    static let promptName = "Claudeに貼る文章.txt"

    /// 道具を使うスキルに添える、道具の入れ方。貼る文章にそのまま入る。
    static let toolGuideName = "install.md"

    static func make(app: URL, skill: Skill, into output: URL, url: String?) throws -> URL {
        let guide = try? String(contentsOf: skill.folder.appendingPathComponent(toolGuideName), encoding: .utf8)
        let tools = Set((skill.before + skill.after).compactMap(\.run.first)).sorted()
        if !tools.isEmpty, guide == nil {
            throw SkillError("このアプリは「\(tools.joined(separator: "」「"))」を使います。受け取った人のMacへの入れ方を、スキルのフォルダの \(toolGuideName) に書いてください。")
        }

        let name = app.deletingPathExtension().lastPathComponent
        let folder = output.appendingPathComponent("\(name) セット", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("\(name).zip")
        if FileManager.default.fileExists(atPath: zip.path) { try FileManager.default.removeItem(at: zip) }
        // unzip ではなく ditto で作り、ditto で開く。日本語の名前と署名が崩れないため。
        let process = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"),
                                      arguments: ["-c", "-k", "--keepParent", app.path, zip.path])
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SkillError("zipを作れませんでした。") }

        // 実行ファイルには、ほかの全ファイルの指紋も署名として入っている。
        // だから、その指紋と codesign の確認だけで、zipがなくてもアプリ全体が同じだとわかる。
        try prompt(skill: skill, name: name, digest: digest(of: zip),
                   program: digest(of: app.appendingPathComponent("Contents/MacOS/SkillShell")), url: url, tools: guide)
            .write(to: folder.appendingPathComponent(promptName), atomically: true, encoding: .utf8)
        return folder
    }

    static func digest(of file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }

    static func prompt(skill: Skill, name: String, digest: String, program: String, url: String?, tools: String?) -> String {
        let source = url.map {
            "次の場所から「\(name).zip」を、`curl -fL` で一時フォルダに取得してください。\n   \($0)"
        } ?? "「\(name).zip」は、もう受け取っています。「ダウンロード」フォルダとデスクトップを探してください。Safariで受け取ると自動で開かれ、「\(name).app」だけが残っていることがあります。どちらもなければ、どこに保存したかを私に聞いてください。"

        var abilities = ["私が画面に入れた内容を、私のClaudeの契約を使って処理する"]
        if skill.uses.contains(.web) { abilities.append("インターネットで調べる") }
        if skill.uses.contains(.commands) { abilities.append("このMacで処理を実行する（毎回、画面で確認が出る）") }

        var steps = [
            """
            ファイルを用意する
               \(source)
            """,
            """
            本物か確かめる
               zipの SHA-256 が、次と同じことを確かめてください。違ったら、そこで止めて私に伝えてください。
               \(digest)
               zipがなく「\(name).app」だけがあるときは、代わりに、中の Contents/MacOS/SkillShell の SHA-256 が次と同じことと、`codesign --verify --strict` が通ることを確かめ、そのアプリを使ってください。
               \(program)
            """,
            """
            アプリを入れる
               - zipは、必ず `ditto -x -k` で、新しい一時フォルダに開いてください（`unzip` だとアプリが壊れます）。
               - `codesign --verify --strict` で壊れていないことを確かめ、「\(name).app」を /Applications に入れてください。管理者でないなどの理由で書き込めないときは、代わりに ~/Applications（なければ作る）に入れ、そのことを私に伝えてください。管理者のパスワードは使わないでください。
               - 同じ名前のアプリがもうあるときは、識別子（CFBundleIdentifier）が \(skill.appID) の場合だけ入れ替えてください。違えば、触らずに私に聞いてください。起動中なら、閉じるよう私に頼んでください。
            """,
            """
            開けるようにする
               このアプリは個人が作ったもので、Appleの審査（公証）を受けていません。「ダウンロードした印」（com.apple.quarantine）が付いていると、開くときに止められます。
               - 印が付いていたら、そのことを私にやさしく説明し、外してよいか聞いてください。
               - 私が「いい」と答えたときだけ、入れたアプリの印を外してください。対象は「\(name).app」だけです。Macの設定は変えないでください。
               - 断ったときは外さず、「システム設定 → プライバシーとセキュリティ → このまま開く」で開く方法を案内してください。
            """,
            """
            `claude` コマンドを用意する
               アプリは、このMacの `claude` コマンドを使って動きます（Claudeのアプリに入っているものとは別です）。
               - ~/.local/bin/claude、/opt/homebrew/bin/claude、/usr/local/bin/claude のどれかがあるか確かめてください。
               - なければ、公式の方法で入れてください： `curl -fsSL https://claude.ai/install.sh | bash`
               - 見つけた `claude` で `auth status --json` を実行し、`loggedIn` が true か確かめてください。メールアドレスなどは表示しないでください。
               - true でなければ、`auth login` を裏で動かしてください。ブラウザが開くので、私に「画面の承認ボタンを押してください」と伝え、終わるまで待ってください。パスワードや確認コードを、この会話に書かせないでください。
            """,
        ]
        if let tools {
            steps.append("アプリが使う道具を入れる\n" + tools.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? "" : "   " + $0 }.joined(separator: "\n"))
        }
        steps.append("""
            開いて、使い方を伝える
               「\(name)」を開き、使い方を2〜3行で教えてください。「\(skill.button)」ボタンを押すと動きます。次からは「アプリケーション」フォルダか Launchpad から開けることも伝えてください。
               最後に、途中で作った一時フォルダを消してください。消すのは、今回あなたが作ったものだけです。
            """)

        return """
            （Claude のMacアプリの「Code」に、この文章を全部貼り付けて送ってください）

            「\(name)」というアプリを、このMacに入れてください。

            - どんなアプリか：\(skill.summary)
            - アプリがすること：\(abilities.joined(separator: "、"))
            - 版：\(skill.version)

            私はパソコンに詳しくありません。専門用語やコマンドを見せずに、今していることを短く伝えながら進めてください。うまくいかないときは、別の方法を勝手に試さず、何が起きたかを教えてください。下に書いたこと以外は、このMacで変えないでください。

            \(steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n\n"))

            """
    }
}
