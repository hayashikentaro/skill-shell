#!/bin/bash
# スキルのフォルダから、人に渡す1組を作る。
#   scripts/make-set.sh [--windows] [--out 出力先] [--url zipを置く場所] <スキルのフォルダ>...
# できるもの： dist/<アプリ名> セット/ に、アプリのzipと「Claudeに貼る文章.txt」。
# --windows を付けると、Windows用の1組を dist/<アプリ名> セット（Windows）/ に作る（.NET SDK 10 が必要）。
# app.json がないスキルには、Claudeが画面の案を作って、スキルのフォルダに保存する。
[ $# -gt 0 ] || { sed -n '2,6p' "$0" >&2; exit 2; }
exec "$(dirname "$0")/build.sh" --set "$@"
