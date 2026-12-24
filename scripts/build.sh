#!/bin/bash
# アプリを dist/ に作る。既定は Apple Silicon と Intel の両対応。--host で今のMac用だけにする（速い）。
set -euo pipefail
cd "$(dirname "$0")/.."
name="スキルアプリ"
app="dist/$name.app"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT

if [ "${1:-}" = "--host" ]; then
  swift build -c release --product SkillShell
  cp "$(swift build -c release --show-bin-path)/SkillShell" "$staging/SkillShell"
else
  # 2つの種類を別々の場所で同時に作り、最後に1つにまとめる。
  pids=()
  for arch in arm64 x86_64; do
    swift build -c release --product SkillShell --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch" &
    pids+=($!)
  done
  for pid in "${pids[@]}"; do wait "$pid"; done
  lipo -create -output "$staging/SkillShell" .build/{arm64,x86_64}/release/SkillShell
fi

bundle="$staging/$name.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$staging/SkillShell" "$bundle/Contents/MacOS/SkillShell"
cp -R Skills "$bundle/Contents/Resources/Skills"
"$bundle/Contents/MacOS/SkillShell" --write-icon "$bundle/Contents/Resources/AppIcon.icns"
cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>ja</string>
  <key>CFBundleExecutable</key><string>SkillShell</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>local.skillshell.app</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
mkdir -p dist
rm -rf "$app"
mv "$bundle" "$app"
echo "$PWD/$app"
