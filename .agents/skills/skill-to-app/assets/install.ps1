# アプリ「〈アプリ名〉」が使う道具（〈取得する道具〉）を、このPCに入れる。管理者の権限は要らない。
# 途中で止まっても、もう一度動かせば続きから進む。
$ErrorActionPreference = 'Stop'

$name = '〈スキル名〉-tool'          # 入口の名前。app.json の run に書くもの。install.sh と同じにする
$binary = '〈取得する実行ファイル〉'   # 例：ffmpeg.exe
$check = '--version'                 # 動くかを確かめるときの引数。自作のスクリプトを挟まない ffmpeg なら -version
$space = 1                           # 必要な空き容量（GB）
# 版を固定した取得元（64ビット用）と、その SHA-256。
$url = '〈Windows 用〉'
$sha = '〈SHA-256〉'

# 取得したもの（$file）を、フォルダ（$folder）に置く。配り方に合わせて、どちらか1行だけを残す。
function Unpack($file, $folder) {
    Copy-Item $file "$folder\$binary"        # 実行ファイルそのもの
    # Expand-Archive $file $folder           # .zip（中のフォルダに入っているときは、$binary に「フォルダ\名前」を書く）
}

$root = "$env:LOCALAPPDATA\SkillShell\tools\$name"
$command = "$env:USERPROFILE\.local\bin\$name.ps1"
$mark = '# skill-shell のアプリの install.ps1 が作ったファイル'

function Stop-Install($text) { throw "入れられませんでした：$text" }

$temporary = $null
try {
    if (-not $name) { Stop-Install '道具の名前がありません。' } # 空だと、下の Remove-Item が、ほかのアプリの道具まで消す
    if ((Test-Path $command) -and -not (Get-Content -Raw -Encoding UTF8 $command).Contains($mark)) {
        Stop-Install "別の $name がすでに入っています（$command）。上書きしません。"
    }
    # 入れる場所と同じドライブに作る。別のドライブだと、フォルダのまま移せない。
    $temporary = "$env:LOCALAPPDATA\SkillShell\$([Guid]::NewGuid())"
    New-Item -ItemType Directory "$temporary\new" | Out-Null

    if (-not (Test-Path "$root\$binary") -or -not (Test-Path "$root\version") -or (Get-Content "$root\version") -ne $sha) {
        if ((Get-PSDrive $env:LOCALAPPDATA.Substring(0, 1)).Free -lt $space * 1GB) { Stop-Install "空き容量が ${space}GB 以上必要です。" }
        Write-Output '1/2 道具を取得しています…'
        & "$env:SystemRoot\System32\curl.exe" -fsSL --retry 3 -o "$temporary\download.zip" $url
        if ($LASTEXITCODE -ne 0) { throw '途中で止まりました。インターネットの接続を確かめて、もう一度試してください。' }
        if ((Get-FileHash "$temporary\download.zip").Hash -ne $sha) { Stop-Install '取得したファイルが、決めた版と違います。' }
        Unpack "$temporary\download.zip" "$temporary\new"
        Set-Content "$temporary\new\version" $sha
        New-Item -ItemType Directory -Force (Split-Path $root) | Out-Null
        if (Test-Path $root) { Remove-Item -Recurse -Force $root }
        Move-Item "$temporary\new" $root
    }

    Write-Output '2/2 動くか確かめています…'
    $program = $binary
    if (Test-Path "$PSScriptRoot\$name.ps1") {
        # 自作のスクリプトは、アプリが新しくなったときにそろうよう、毎回入れ直す。
        Copy-Item -Force "$PSScriptRoot\$name.ps1" "$root\$name.ps1"
        $program = "$name.ps1"
    }
    New-Item -ItemType Directory -Force (Split-Path $command) | Out-Null
    # 日本語を含むスクリプトは、BOM付きでないと読み違えられる。Windowsの PowerShell の UTF8 は、BOM付き。
    Set-Content -Encoding UTF8 "$temporary\entry.ps1" @($mark, "& `"`$env:LOCALAPPDATA\SkillShell\tools\$name\$program`" @args", 'exit $LASTEXITCODE')
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$temporary\entry.ps1" $check | Out-Null
    if ($LASTEXITCODE -ne 0) { Stop-Install '入れた道具が動きませんでした。' }
    Move-Item -Force "$temporary\entry.ps1" $command
    Write-Output '準備ができました'
    $code = 0
} catch {
    # この最後の1行だけが、理由として画面に出る。
    if ($_.Exception.Message -match '^(入れられません|途中で止まり)') { Write-Output $_.Exception.Message }
    else { Write-Output '入れられませんでした。もう一度試してください。' }
    $code = 1
} finally {
    if ($temporary) { Remove-Item -Recurse -Force $temporary -ErrorAction SilentlyContinue }
}
exit $code
