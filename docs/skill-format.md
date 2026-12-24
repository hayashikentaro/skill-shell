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
| `followUps` | 結果の画面に出す「直す」ボタン |

## 入力欄

`id`・`type`・`label` は必須。ほかに `help`（説明）、`placeholder`（記入例）、`required`（必須にする）、`default`（最初の値）を書ける。

| `type` | 画面 | 追加の項目 |
| --- | --- | --- |
| `text` | 何行も書ける欄 | |
| `line` | 1行の欄 | |
| `choice` | 1つ選ぶ | `options`（必須） |
| `toggle` | チェック欄 | `default` は `true` / `false` |
| `files` | ファイルを入れる場所 | `extensions`（使える種類。例：`["pdf", "docx"]`） |

入力した内容は `■ ラベル` の形でスキルに渡る。`SKILL.md` からは「『相手との関係』に合わせて」のように、ラベルの名前で指せる。

## 書くときのこつ

- 最後の返答が、そのまま結果として画面に出る。「成果だけを返す」と書いておく。
- 途中で聞きたいことは「質問する」と書けば、選択肢の画面になる。
- WordとRTFは、文章だけを取り出して渡す。画像・表の体裁は渡らない。Excel・PowerPoint・Pagesなどは、`uses` に `commands` がなければ受け付けない。
- 付属のスクリプトを動かすスキルは `commands` が必要。実行のたびに確認が出るため、慣れていない人に渡すスキルでは避ける。
