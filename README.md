# Skill Shell

AIのスキル（`SKILL.md`）を、**1つの機能だけを持つアプリ**（Mac・Windows）にするための共通のひな形。
スキルのフォルダを渡すと、専用の名前とアイコンのアプリができる。

使う人に見えるのは、入力欄・ボタン・結果だけ。スキルやAIという言葉も、選ぶ手間も出さない。裏では、本人がログイン済みの公式 `claude` コマンドを動かす。

身内で使うためのもの。使う人それぞれが、自分のClaude契約を持っていることが前提。

## Claudeに頼んで作る

「このスキルをアプリにして」と頼むと、[skill-to-app](.agents/skills/skill-to-app/SKILL.md) スキルが、画面の設計、試し、道具の導入スクリプト、人に渡す1組までを通して進める。どのフォルダからでも使えるようにするには、次のように登録する。Codexなら `~/.codex/skills/` にする。

```sh
ln -s "$PWD/.agents/skills/skill-to-app" ~/.claude/skills/skill-to-app
```

自分で進めるときは、下のスクリプトを使う。

## アプリを作る

```sh
scripts/build.sh Skills/polite-mail                      # dist/丁寧なメール.app
scripts/build.sh ~/my-skill ~/another-skill              # 2つのスキルから、2つのアプリ
scripts/build.sh --host Skills/polite-mail               # 今のMac用だけ（速い。手元で試すとき）
```

- 画面は、スキルのフォルダに置く `app.json` で決める（[書き方](docs/skill-format.md)）。なければ、文章とファイルの入力欄だけの画面になる。
- 同じフォルダ名のスキルから作り直すと、同じアプリの新しい版になる。直したら `app.json` の `version` を上げる。
- 必要なもの：Xcode（作るMacだけ。使う人のMacには要らない）。Windows版も、このMacで作る（下の「人に渡す1組を作る」）。

画面を開かずに、アプリと同じ流れを最後まで試せる。できたファイルと、画面の画像が残る。

```sh
scripts/try.sh --then "もう少し短く" Skills/summarize-text 'text=要約したい文章…'
```

## 人に渡す1組を作る

```sh
scripts/make-set.sh ~/my-skill             # Mac用      dist/<アプリ名> セット/
scripts/make-set.sh --windows ~/my-skill   # Windows用  dist/<アプリ名> セット（Windows）/
```

アプリのzipと、`Claudeに貼る文章.txt` ができる。相手には両方を送り、Claudeのアプリの「Code」に文章を貼ってもらう。あとはClaudeが、本物かの確認、導入、起動まで進める。

- `app.json` がないスキルには、Claudeが画面の案を作り、スキルのフォルダに保存する（使用量を消費する）。人に渡す前に、開いて確かめる。アプリに向かないスキルは、理由と直し方を出して止まる。
- 貼る文章には、zipの指紋（SHA-256）が入る。作り直したら、zipと文章を必ず両方とも渡し直す。
- 「ダウンロードした印」は、相手が了解したときだけ外すよう書いてある。
- 隠しファイル（`.env`、`.git` など）と `__pycache__` は、アプリに入れない。人に渡せないものが多いため。入れなかったものは、作るときに表示する。
- zipをネットに置くときは、`--url https://…` を付けると、Claudeがそこから取得する文章になる。
- `before` / `after` で道具を使うスキルには、道具を入れる `install.sh`（Windows用は `install.ps1`）が要る（[書き方](docs/skill-format.md)）。
- Windows版を作るには、.NET SDK 10 も要る（`brew install dotnet`）。使う人のPCには要らない。できるのは、Windows 10（1809）以降の64ビット版で動く、ファイル1つのアプリ。
- Windows版のアイコンは、アプリ名の最初の1文字になる。`symbol` の絵は、Apple以外では使えないため。

## 自分で入れてもらう

Claudeに頼まないときは、次のようにする。

**Mac**：アプリを「アプリケーション」に入れて開く（macOS 13以降）。Appleの公証を受けていないため、ブラウザやAirDropで渡すと、アプリごとに初回だけ警告が出る。「システム設定 → プライバシーとセキュリティ → このまま開く」で開く。

**Windows**：zipの中のアプリをダブルクリックする。Microsoftに登録された署名がないため、「WindowsによってPCが保護されました」と出る。「詳細情報」→「実行」で開く。Windows 11の「スマート アプリ コントロール」が有効なPCでは、開けないことがある。

## 初回の準備

足りないものは、アプリが初めて開いたときに自分で入れる。使う人がするのは、「準備をはじめる」を押すことと、開いたブラウザで「承認」を押すことだけ。手順やコマンドは見せない。

1. 置き場所（Windowsだけ）：アプリが自分を `%LOCALAPPDATA%\Programs` に写し、デスクトップとスタートメニューに出す。新しい版を開くと入れ替わる。
2. `claude`：ふだん使っている `claude` が動けば、それを使う。ない・壊れている・古すぎるときは、公式の導入スクリプト（`https://claude.ai/install.sh`、Windowsは `install.ps1`）で、アプリ専用の場所に入れる。ふだんの `claude` とその設定・ログインには触らないので、専用のほうのログインが1回要る。管理者の権限は要らない。アプリには同梱しない（再配布にあたるため）。
3. スキルが使う道具：スキルの `install.sh`（Windowsは `install.ps1`）を動かす。
4. ログイン：公式の `claude auth login` を動かし、終わるのを待つ。表示や確認コードは読まない。

専用の `claude` は、Macでは `~/Library/Application Support/SkillShell/claude/`、Windowsでは `%LOCALAPPDATA%\SkillShell\claude\` に入り、このひな形のアプリどうしで共有する。フォルダごと消せば元に戻る。自動では新しくならず、古くて動かなくなったときに入れ直す。

もう入っているものは飛ばす。`version` を上げたアプリを開くと、道具だけを自動で入れ直す。つながらないときは、今ある道具のまま使える。

## 決めごと

- **1つのアプリに1つの機能。** 一覧、切り替え、設定の画面を足さない。別のことをしたくなったら、別のアプリにする。
- **ログインに触らない。** アプリの中にログイン画面を作らず、認証情報も読まない。APIキーなどの環境変数も渡さない。1つの契約を複数人で使い回さない（Claudeの利用規約）。`claude` 本体は改変しない。
- **元のファイルに触らない。** AIに渡すのは複製だけ。保存先は、その回の作業フォルダに限る。`before` / `after` の道具は元のファイルを直接読むので、書き換えない道具だけを使う。
- **決まった処理はアプリが動かす。** 変換や書き出しは `before` / `after` に書き、AIにはコマンドを渡さない。
- **使わない力は渡さない。** ネット検索とコマンド実行は、`app.json` に書いたスキルだけが使える。サイトを開く前（サイトごと）と、コマンドの実行前（毎回）に確認が出る。
- スキルに埋め込まれたコマンド（`` !`…` ``）とフックは動かさない。

**アプリにするのは、中身を読んで信用できるスキルだけにする。** 特にコマンドを許可すると、作業フォルダの外にも影響が及ぶ。

## 結果の保存場所

できたファイルは、自動で「ダウンロード」に入る。直しを頼むと、新しい版に置き換わる。同じ名前のファイルがもともとあるときや、使う人が書き換えたあとは、上書きせず「名前 2」のように入れる。初回は、「ダウンロード」を使ってよいかを macOS が確認する。

表示した文章と、ファイルの控えは、次の場所にも残る。

- Mac：`~/Library/Application Support/<アプリのID>/Runs/`。メニューの「ファイル → これまでの結果を開く」で見られる
- Windows：`%LOCALAPPDATA%\SkillShell\<アプリのID>\Runs\`

アプリごとに分かれる。自動では消えない。渡したファイルの複製は、終わったときに消す。

## 開発

```sh
swift build --build-tests && swift test --skip-build --parallel   # 自動テスト。Claudeは呼ばない
SKILLSHELL_LIVE=1 swift test --parallel --filter LiveTests        # 本物のClaudeで確かめる。使用量を消費する
SKILLSHELL_SHOTS=/tmp/shots swift test --filter ScreenTests       # 各画面を画像に書き出す
dotnet run --project windows/Tests                                # Windows版の自動テスト。Macでも動く
```

Windows版は、画面も処理もMacで動かせる。環境変数 `SKILLSHELL_LIVE=1` と `SKILLSHELL_SHOTS` も同じように使える。Windowsだけの動き（置き場所、PowerShell、公式の導入、渡す1組を開くところ）は、pushすると [GitHub Actions](.github/workflows/windows.yml) が本物のWindowsで確かめる。Claudeのログインが要るところは、そこでは確かめられない。

- `Sources/SkillShellCore/`：スキルの読み込み、作業フォルダ、許可の判断、`claude` とのやり取り
- `Sources/SkillShell/`：画面。すべてのアプリに共通
- `windows/`：Windows版の、処理と画面（C#、[Avalonia](https://avaloniaui.net)）。スキルの形式、画面の並び、言葉はMac版と同じ
- `Sources/MakeApp/`：ひな形とスキルから、1つのアプリと、人に渡す1組を作る道具
- `Skills/`：見本のスキル
- `.agents/skills/`：このリポジトリを使って作業する、ClaudeやCodex向けのスキル

## 知っておくこと

- `claude` とのやり取り（`--permission-prompt-tool stdio` の `control_request`）は、公式の文書に形式の説明が見当たらず、2.1.358 の実際の動きに合わせている。`claude` の更新後に動かなくなったら、まず `LiveTests` で確かめる。
- 公式の文書には、`claude -p` の標準を、契約のログインを使わない `--bare` に変える予定とある（時期の記載なし）。変わったら、起動の引数を直す必要がある。

## ライセンス

[MIT](LICENSE)
