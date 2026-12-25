#!/bin/bash
# アプリ「〈アプリ名〉」が使う道具（〈取得する道具〉）を、このMacに入れる。管理者の権限は要らない。
# 途中で止まっても、もう一度動かせば続きから進む。
set -eEuo pipefail

name="〈スキル名〉-tool"        # 入口の名前。app.json の run に書くもの。ほかのアプリや道具と重ならないようにする
binary="〈取得する実行ファイル〉" # 例：ffmpeg
check="--version"               # 動くかを確かめるときの引数。自作のスクリプトを挟まない ffmpeg なら -version
minimum=13                      # 動く macOS の、いちばん古い版
space=1                         # 必要な空き容量（GB）
# 版を固定した取得元と、その SHA-256。片方のMacで動かないときは、その2行を空にする。
ARM_URL="〈Apple シリコン用〉"
ARM_SHA="〈SHA-256〉"
INTEL_URL="〈Intel 用〉"
INTEL_SHA="〈SHA-256〉"

# 取得したもの（$1）を、フォルダ（$2）に実行ファイルとして置く。配り方に合わせて、どれか1行だけを残す。
unpack() {
  cp "$1" "$2/$binary"                       # 実行ファイルそのもの
  # gunzip -c "$1" > "$2/$binary"            # .gz
  # ditto -x -k "$1" "$2"                    # .zip
  # tar -xzf "$1" -C "$2" --strip-components 1 # .tar.gz（中に1つのフォルダがあるとき）
}

# 本人の設定に左右されないよう、アプリが道具を動かすときに近い環境で動かし直す。
if [ "${SKILL_INSTALL:-}" != clean ]; then
  exec env -i SKILL_INSTALL=clean HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" LANG=ja_JP.UTF-8 PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    ${HTTP_PROXY:+HTTP_PROXY="$HTTP_PROXY"} ${HTTPS_PROXY:+HTTPS_PROXY="$HTTPS_PROXY"} ${NO_PROXY:+NO_PROXY="$NO_PROXY"} \
    /bin/bash "$0" "$@"
fi

here="$(cd "$(dirname "$0")" && pwd)"
[ -n "$name" ] || exit 2 # 空だと、下の rm が、ほかのアプリの道具まで消す
folder="Library/Application Support/local.skillshell.tools/$name"
root="$HOME/$folder"
command="$HOME/.local/bin/$name"
mark="# skill-shell のアプリの install.sh が作ったファイル"

stop() { echo "入れられませんでした：$1" >&2; exit 1; }
trap 'echo "途中で止まりました。インターネットの接続を確かめて、もう一度動かしてください。" >&2' ERR

if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then url="$ARM_URL" sha="$ARM_SHA"; else url="$INTEL_URL" sha="$INTEL_SHA"; fi
[ -n "$url" ] || stop "この種類の Mac では使えません。"
version="$(sw_vers -productVersion)"
[ "${version%%.*}" -ge "$minimum" ] || stop "macOS ${minimum} 以降が必要です（この Mac は ${version}）。"
if [ -e "$command" ] || [ -L "$command" ]; then
  grep -qF "$mark" "$command" 2>/dev/null || stop "別の ${name} がすでに入っています（${command}）。上書きしません。"
fi
temporary="$(mktemp -d)"
trap 'rm -rf "$temporary"' EXIT

if [ ! -x "$root/$binary" ] || [ "$(cat "$root/version" 2>/dev/null || true)" != "$sha" ]; then
  [ "$(df -g "$HOME" | awk 'NR == 2 { print $4 }')" -ge "$space" ] || stop "空き容量が ${space}GB 以上必要です。"
  echo "1/2 道具を取得しています…"
  curl -fsSL --retry 3 -o "$temporary/download" "$url"
  echo "$sha  $temporary/download" | shasum -a 256 -c - > /dev/null || stop "取得したファイルが、決めた版と違います。"
  mkdir "$temporary/new"
  unpack "$temporary/download" "$temporary/new"
  chmod +x "$temporary/new/$binary"
  echo "$sha" > "$temporary/new/version"
  mkdir -p "$(dirname "$root")"
  rm -rf "$root"
  mv "$temporary/new" "$root"
fi

echo "2/2 動くか確かめています…"
program="$binary"
if [ -f "$here/$name" ]; then
  # 自作のスクリプトは、アプリが新しくなったときにそろうよう、毎回入れ直す。
  # cp だと、アプリに付いた「ダウンロードした印」まで写るので、中身だけを写す。
  cat "$here/$name" > "$temporary/$name"
  chmod +x "$temporary/$name"
  mv -f "$temporary/$name" "$root/$name"
  program="$name"
fi
cat > "$temporary/entry" <<EOF
#!/bin/bash
$mark
exec "\$HOME/$folder/$program" "\$@"
EOF
chmod +x "$temporary/entry"
"$temporary/entry" "$check" > /dev/null 2>&1 || stop "入れた道具が動きませんでした。"
mkdir -p "$(dirname "$command")"
mv -f "$temporary/entry" "$command"
echo "準備ができました"
