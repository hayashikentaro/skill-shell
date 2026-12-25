#!/bin/bash
# スキルを、アプリと同じ流れで最後まで動かす。画面は開かない。本物のClaudeを呼ぶ（使用量を消費する）。
#   scripts/try.sh [--then "直しの依頼"]... [--allow] [--out 保存先] <スキルのフォルダ> [入力欄のid=値]...
# ファイルの欄の値は、ファイルの場所。いくつも入れるときは、同じidをくり返す。チェック欄は true か false。
# 保存先には、できたファイルと、入力・結果の画面の画像が入る。本物の「ダウンロード」には入れない。
# 質問には最初の選択肢で答える。サイトやコマンドの確認は断る。--allow を付けると、すべて許可する。
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
skill="" out="" allow=false items=()
while [ $# -gt 0 ]; do
  case "$1" in
    --then) shift; items+=("then=$1") ;;
    --allow) allow=true ;;
    --out) shift; out="$1" ;;
    -*) echo "使えない指定です: $1" >&2; exit 2 ;;
    *) if [ -z "$skill" ]; then skill="$(cd "$1" && pwd)"; else items+=("field=$1"); fi ;;
  esac
  shift
done
[ -n "$skill" ] || { sed -n '2,6p' "$0" >&2; exit 2; }
[ -n "$out" ] || out="$(mktemp -d)"
mkdir -p "$out"; out="$(cd "$out" && pwd)"
[ -z "$(ls -A "$out")" ] || { echo "保存先が空ではありません: $out" >&2; exit 2; }
printf '%s\0' "$PWD" "$allow" "$skill" ${items[@]+"${items[@]}"} > "$out/.request"

cd "$repo"
log="$(mktemp)"
trap 'rm -f "$log" "$out/.request"' EXIT
swift build --build-tests > "$log" 2>&1 || { cat "$log" >&2; exit 1; }
# 途中の様子を、出るたびに見せる。
status=0
NSUnbufferedIO=YES SKILLSHELL_TRY="$out" swift test --skip-build --filter TryTests 2>&1 | tee "$log" | sed -l -n 's/^TRY|//p' || status=$?
grep -q '^TRY|' "$log" || cat "$log" >&2
echo "保存先: $out"
exit "$status"
