# スキルの画面の決め方

スキルのフォルダに `app.json` を置く。`SKILL.md` は、ふだんのスキルのままでよい。

```
my-skill/
  SKILL.md
  app.json        ← これを足す
  references/     ← あれば、そのまま使える
```

1つのスキルが、1つのアプリになる。できることが2つあるスキルは、先に2つのスキルに分ける。

`app.json` がなくても、文章とファイルの入力欄だけの画面で動く。すべての項目は省略できる。

```json
{
  "title": "丁寧なメール",
  "summary": "伝えたいことを書くと、そのまま送れるメールにします。",
  "symbol": "envelope.fill",
  "color": "blue",
  "button": "メールを作る",
  "version": "1.0",
  "fields": [
    { "id": "points", "type": "text", "label": "伝えたいこと", "required": true },
    { "id": "relation", "type": "choice", "label": "相手との関係", "options": ["取引先", "知人"], "default": "取引先" }
  ],
  "uses": ["web"],
  "followUps": ["もう少し短く"]
}
```

| 項目 | 内容 |
| --- | --- |
| `title` / `summary` | アプリの名前と説明。「何ができるか」がそのままわかる名前にする。省略すると `SKILL.md` の `name` と `description` |
| `symbol` | Appleの「SF Symbols」の名前。アイコンになる |
| `color` | `red` `orange` `yellow` `green` `mint` `teal` `blue` `indigo` `purple` `pink` `brown` `gray` |
| `button` | 実行ボタンの文字 |
| `version` | アプリの版。`1.0` のように書く。省略すると `1.0` |
| `fields` | 入力欄（下の表）。少ないほどよい |
| `uses` | 追加で使う力。`web`（ネット検索とページの閲覧）、`commands`（このMacでのコマンド実行） |
| `model` | `haiku` などのモデル名。省略すると本人の標準 |
| `followUps` | 結果の画面に出す「直す」ボタン。`[]` にすると、自由に書く欄だけになる |
| `before` / `after` | AIの前後に、アプリが動かす決まった処理（下の説明） |

## 入力欄

`id`・`type`・`label` は必須。ほかに `help`（説明）、`placeholder`（記入例）、`required`（必須にする）、`default`（最初の値）を書ける。

| `type` | 画面 | 追加の項目 |
| --- | --- | --- |
| `text` | 何行も書ける欄 | |
| `line` | 1行の欄 | |
| `choice` | 1つ選ぶ | `options`（必須） |
| `toggle` | チェック欄 | `default` は `true` / `false` |
| `files` | ファイルを入れる場所 | `extensions`（使える種類。例：`["pdf", "docx"]`）、`multiple`（`false` で1つだけ）、`copy`（`false` で、AIには名前だけを伝える。動画のような大きなファイル用） |

入力した内容は `■ ラベル` の形でスキルに渡る。`SKILL.md` からは「『相手との関係』に合わせて」のように、ラベルの名前で指せる。

## AIの前後に、決まった処理を動かす

変換や書き出しのように、いつも同じ処理は、AIに任せずアプリに動かさせる。使う人への確認は出ず、AIにコマンドを渡す必要もない。

```json
"before": [{ "label": "セリフを聞き取っています", "run": ["telop", "{video}", "--out", "{work}"] }],
"after":  [{ "label": "テロップを仕上げています", "run": ["telop", "{video}", "--srt", "{work}/{video.name}_telop.srt", "--out", "{work}"] }]
```

- `before` は最初に1回、`after` はAIが終わるたび（直しを頼んだときも）に動く。
- `run` は、道具の名前と引数。道具は `~/.local/bin`、`/opt/homebrew/bin`、`/usr/local/bin` から探す。使う人のMacにも入っている必要がある。
- `{work}` は作業フォルダ。`{欄のid}` は選ばれたファイルの場所、`{欄のid.name}` は拡張子を除いた名前。使えるのは、`required` で `multiple` が `false` の `files` だけ。
- `before` で作業フォルダにできたファイルの名前と、道具の表示した文章は、AIに伝わる。
- 道具の表示のうち、「…」で終わる行と、進み具合（%）だけが画面に出る。失敗すると、最後の数行が画面に出る。

### 道具の入れ方（`install.md`）

人に渡す1組を `scripts/make-set.sh` で作るときは、スキルのフォルダに `install.md` を置き、道具の入れ方を書く。内容は「Claudeに貼る文章」にそのまま入り、相手のClaudeが読んで進める。

- 相手のMacで使える取得元だけを書く。自分しか入れない場所や、自分のMacのフォルダは書かない。
- 入ったことを確かめる方法（例：`mytool --version` が動く）も書く。
- 手順が多いときは、スクリプトにして同じフォルダに置く。フォルダの中身は `/Applications/<アプリ名>.app/Contents/Resources/Skill/<フォルダ名>/` に入るので、`install.md` にはその場所を書いて動かしてもらう。管理者でない人は `~/Applications` に入れるので、読み替えるようにも書く。

## 書くときのこつ

- 最後の返答が、そのまま結果として画面に出る。「成果だけを返す」と書いておく。
- 途中で聞きたいことは「質問する」と書けば、選択肢の画面になる。
- WordとRTFは、文章だけを取り出して渡す。画像・表の体裁は渡らない。Excel・PowerPoint・Pagesなどは、`uses` に `commands` がなければ受け付けない。
- 付属のスクリプトを動かすスキルは `commands` が必要。実行のたびに確認が出るため、慣れていない人に渡すスキルでは避ける。
