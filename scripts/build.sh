#!/bin/bash
# スキルのフォルダから、その機能だけのアプリを作る。1フォルダにつき1つ。
#   scripts/build.sh [--host] [--out 出力先] <スキルのフォルダ>...
# 既定は Apple Silicon と Intel の両対応。--host は今のMac用だけ（速い。手元で試すとき用）。
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
host=0 windows=0 out="$repo/dist" skills=() options=()
while [ $# -gt 0 ]; do
  case "$1" in
    --host) host=1 ;;
    --out) shift; out="$1" ;;
    --set) options+=(--set) ;;
    --windows) windows=1; options+=(--windows) ;;
    --url) shift; options+=(--url "$1") ;;
    -*) echo "使えない指定です: $1" >&2; exit 2 ;;
    *) skills+=("$(cd "$1" && pwd)") ;;
  esac
  shift
done
[ ${#skills[@]} -gt 0 ] || { sed -n '2,4p' "$0" >&2; exit 2; }
mkdir -p "$out"; out="$(cd "$out" && pwd)"
cd "$repo"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
log() { "$@" > "$staging/$name.log" 2>&1 || { cat "$staging/$name.log" >&2; return 1; }; }

# 組み立ての道具と、種類ごとのひな形を、別々の場所で同時に作る。変更がなければすぐ終わる。
pids=()
if [ "$windows" = 1 ]; then
  dotnet --list-sdks 2>/dev/null | grep -q '^1[0-9]\.' || { echo "Windows版を作るには、.NET SDK 10 が必要です（brew install dotnet）。" >&2; exit 1; }
  name=tool log swift build --product MakeApp
  "$(swift build --show-bin-path)/MakeApp" "${options[@]}" "$repo/windows/App" "$out" "${skills[@]}"
  exit
fi
name=tool log swift build --product MakeApp & pids+=($!)
if [ "$host" = 1 ]; then archs=("$([ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] && echo arm64 || echo x86_64)"); else archs=(arm64 x86_64); fi
for arch in "${archs[@]}"; do
  name="$arch" log swift build -c release --product SkillShell \
    --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch" & pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create -output "$staging/template" $(printf ".build/%s/release/SkillShell " "${archs[@]}")
# 調査用の情報には、作った人のフォルダの場所（ユーザー名）が入っている。配る前に取り除き、残っていないかも見る。
strip -S -no_code_signature_warning "$staging/template"
if LC_ALL=C grep -aqF -e "$HOME" -e "$repo" "$staging/template"; then echo "ひな形に、このMacのフォルダの場所が残っています。" >&2; exit 1; fi

"$(swift build --show-bin-path)/MakeApp" ${options[@]+"${options[@]}"} "$staging/template" "$out" "${skills[@]}"
