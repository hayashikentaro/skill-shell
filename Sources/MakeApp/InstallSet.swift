import CryptoKit
import Foundation
import SkillShellCore

/// 人に渡す1組。アプリのzipと、Claudeに貼ると導入が進む文章。
enum InstallSet {
    static let promptName = "Claudeに貼る文章.txt"

    static func make(app: URL, skill: Skill, into output: URL, url: String?) throws -> URL {
        if !skill.tools.isEmpty, !FileManager.default.fileExists(atPath: skill.folder.appendingPathComponent(Setup.installerName).path) {
            throw SkillError("このアプリは「\(skill.tools.joined(separator: "」「"))」を使います。使う人のMacに入れるスクリプトを、スキルのフォルダの \(Setup.installerName) に書いてください。")
        }

        let name = app.deletingPathExtension().lastPathComponent
        let folder = output.appendingPathComponent("\(name) セット", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("\(name).zip")
        if FileManager.default.fileExists(atPath: zip.path) { try FileManager.default.removeItem(at: zip) }
        // unzip ではなく ditto で作り、ditto で開く。日本語の名前と署名が崩れないため。
        let process = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"),
                                      arguments: ["-c", "-k", "--norsrc", "--noextattr", "--noacl", "--keepParent", app.path, zip.path])
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SkillError("zipを作れませんでした。") }

        // 実行ファイルには、ほかの全ファイルの指紋も署名として入っている。
        // だから、その指紋と codesign の確認だけで、zipがなくてもアプリ全体が同じだとわかる。
        try prompt(skill: skill, name: name, digest: digest(of: zip),
                   program: digest(of: app.appendingPathComponent("Contents/MacOS/SkillShell")), url: url)
            .write(to: folder.appendingPathComponent(promptName), atomically: true, encoding: .utf8)
        return folder
    }

    static func digest(of file: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
    }

    static func prompt(skill: Skill, name: String, digest: String, program: String, url: String?) -> String {
        let source = url.map {
            "次の場所から「\(name).zip」を、`curl -fL` で一時フォルダに取得してください。\n   \($0)"
        } ?? "「\(name).zip」は、もう受け取っています。「ダウンロード」フォルダとデスクトップを探してください。Safariで受け取ると自動で開かれ、「\(name).app」だけが残っていることがあります。どちらもなければ、どこに保存したかを私に聞いてください。"

        let steps = [
            """
            ファイルを用意する
               \(source)
               なお、macOS 13 より古いMacでは動きません。古ければ、そこで止めて私に伝えてください。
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
               - 私が「いい」と答えたときだけ、入れたアプリの印を、中のファイルの分も含めて外してください。対象は「\(name).app」だけです。Macの設定は変えないでください。
               - 断ったときは外さず、一度開いて止められたあとに、「システム設定 → プライバシーとセキュリティ → このまま開く」で開く方法を案内してください。
            """,
            """
            開いて、使い方を伝える
               「\(name)」を開いてください。初めて開いたときは、アプリが、足りないもの（Claudeの公式コマンドなど）を自分で入れます。あなたは入れないでください。
            \(guide(skill, next: "入れた場所（ふつうは「アプリケーション」フォルダ）か Launchpad から"))
               - 最後に、途中で作った一時フォルダを消してください。消すのは、今回あなたが作ったものだけです。
            """,
        ]

        return page(skill: skill, name: name, computer: "Mac", steps: steps)
    }

    private static func abilities(_ skill: Skill, computer: String) -> String {
        var list = ["私が画面に入れた内容を、私のClaudeの契約を使って処理する"]
        if skill.uses.contains(.web) { list.append("インターネットで調べる") }
        if skill.uses.contains(.commands) { list.append("この\(computer)で処理を実行する（毎回、画面で確認が出る）") }
        return list.joined(separator: "、")
    }

    /// 使い方を伝えるところは、どちらのパソコンでも同じ。
    private static func guide(_ skill: Skill, next: String) -> String {
        let note = skill.tools.isEmpty ? "" : skill.setup.map { "\n   - 準備について、これも伝えてください：\($0)" } ?? ""
        return """
               - 私に、「準備をはじめる」を押すことと、ブラウザが開いたら自分のClaudeのアカウントでログインして「承認」を押すことを伝えてください。\(note)
               - 続けて、準備が終わるのを待たずに、使い方を2〜3行で教えてください。準備が終わると、入力の画面になります。「\(skill.button)」ボタンを押すと動きます。次からは\(next)開けることも伝えてください。
            """
    }

    private static func page(skill: Skill, name: String, computer: String, steps: [String]) -> String {
        """
        （Claude の\(computer == "Mac" ? "Mac" : "Windows")アプリの「Code」に、この文章を全部貼り付けて送ってください）

        「\(name)」というアプリを、この\(computer)に入れてください。

        - どんなアプリか：\(skill.summary)
        - アプリがすること：\(abilities(skill, computer: computer))
        - 版：\(skill.version)

        私はパソコンに詳しくありません。専門用語やコマンドを見せずに、今していることを短く伝えながら進めてください。うまくいかないときは、別の方法を勝手に試さず、何が起きたかを教えてください。下に書いたこと以外は、この\(computer)で変えないでください。

        \(steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n\n"))

        """
    }

    static func windowsPrompt(skill: Skill, name: String, digest: String, program: String, url: String?) -> String {
        let source = url.map { "次の場所から「\(name).zip」を、新しい一時フォルダに取得してください。\n   \($0)" }
            ?? "「\(name).zip」は、もう受け取っています。「ダウンロード」フォルダとデスクトップを探してください。もう開いてあり、「\(name).exe」だけが残っていることもあります。どちらもなければ、どこに保存したかを私に聞いてください。"
        return page(skill: skill, name: name, computer: "PC", steps: [
            """
            ファイルを用意する
               \(source)
               なお、64ビットの Windows 10（1809）より古いPCでは動きません。古ければ、そこで止めて私に伝えてください。
            """,
            """
            本物か確かめる
               zipの SHA-256（`Get-FileHash`）が、次と同じことを確かめてください。違ったら、そこで止めて私に伝えてください。
               \(digest)
               zipがなく「\(name).exe」だけがあるときは、代わりに、その SHA-256 が次と同じことを確かめてください。
               \(program)
            """,
            """
            開けるようにする
               - zipは、新しい一時フォルダに開いてください（`Expand-Archive`）。
               - このアプリは個人が作ったもので、Microsoftに登録された署名がありません。「ダウンロードした印」（Zone.Identifier）が付いていると、開くときに警告が出ます。印が付いていたら、そのことを私にやさしく説明し、外してよいか聞いてください。
               - 私が「いい」と答えたときだけ、「\(name).exe」の1つだけに `Unblock-File` を使ってください。Windowsやセキュリティソフトの設定は変えないでください。
               - 断ったときは外さず、開いたときの青い画面で「詳細情報」→「実行」を押す方法を案内してください。
            """,
            """
            開いて、使い方を伝える
               「\(name).exe」を開いてください。アプリは、自分で決まった場所に入り、足りないもの（Claudeの公式コマンドなど）も自分で入れます。あなたは入れないでください。
               - Windowsの「スマート アプリ コントロール」や会社の決まりで止められたときは、回避せず、止められたことだけを私に伝えてください。
            \(guide(skill, next: "デスクトップかスタートメニューから"))
               - 最後に、途中で作った一時フォルダを消してください。消すのは、今回あなたが作ったものだけです。使用中で消せなければ、そのままでかまいません。
            """,
        ])
    }
}
