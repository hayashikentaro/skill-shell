# 渡す1組を、受け取った人と同じように開き、ボタンを押して、ログインの手前まで進める。
# そのあと、本物の代わりに偽の claude（FakeClaude）を置き、入力から結果までを押し進める。GitHub ActionsのWindowsで動かす。
param([string]$Set, [string]$Shots, [string]$Fake)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
$automation = [Windows.Automation.AutomationElement]
New-Item -ItemType Directory -Force $Shots | Out-Null
$Shots = (Resolve-Path $Shots).Path

function Shoot($name) {
    $area = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $image = New-Object Drawing.Bitmap $area.Width, $area.Height
    [Drawing.Graphics]::FromImage($image).CopyFromScreen($area.Location, [Drawing.Point]::Empty, $area.Size)
    $image.Save((Join-Path $Shots "$name.png"))
}
function Check($ok, $text) { if (-not $ok) { Shoot '失敗'; throw "だめ: $text" }; Write-Output "よし: $text" }
function Find($title, $name) {
    $window = $automation::RootElement.FindFirst('Children', (New-Object Windows.Automation.PropertyCondition $automation::NameProperty, $title))
    if ($window) { $window.FindFirst('Descendants', (New-Object Windows.Automation.PropertyCondition $automation::NameProperty, $name)) }
}
function Wait($title, $name, $seconds) {
    $limit = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $limit) {
        try { $found = Find $title $name } catch { $found = $null }
        if ($found) { Write-Output "出た: $name"; return }
        Start-Sleep -Milliseconds 300
    }
    Shoot '失敗'; throw "出ない: $name"
}
function Press($title, $name) { (Find $title $name).GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke() }

# 貼る文章どおりに、確かめて開く。
$zip = Get-ChildItem $Set -Recurse -Filter *.zip
$text = Get-Content -Raw -Encoding UTF8 (Get-ChildItem $Set -Recurse -Filter *.txt).FullName
Check $text.Contains((Get-FileHash $zip.FullName).Hash.ToLower()) 'zipの指紋が、文章と同じ'
$folder = Join-Path $env:TEMP ([Guid]::NewGuid())
Expand-Archive $zip.FullName $folder
$exe = Get-ChildItem $folder
$title = $zip.BaseName
Check ($exe.Name -eq "$title.exe") "中身は $title.exe だけ"
Check $text.Contains((Get-FileHash $exe.FullName).Hash.ToLower()) 'exeの指紋が、文章と同じ'
Check ($exe.VersionInfo.FileDescription -eq $title -and $exe.VersionInfo.ProductName -eq $title) "名前: $($exe.VersionInfo.FileDescription) $($exe.VersionInfo.FileVersion)"
[Drawing.Icon]::ExtractAssociatedIcon($exe.FullName).ToBitmap().Save((Join-Path $Shots 'アイコン.png'))

$first = Start-Process $exe.FullName -PassThru
Wait $title '準備をはじめる' 60
Start-Sleep 1; Shoot '1-最初'
Press $title '準備をはじめる'
Check $first.WaitForExit(60000) '受け取った場所のほうは閉じた'
Wait $title '準備しています' 60
$placed = Get-ChildItem "$env:LOCALAPPDATA\Programs\SkillShell" -Recurse -Filter *.exe
$running = Get-Process | Where-Object { $_.Path -eq $placed.FullName }
Check $running "入れたほうが開いた: $($placed.FullName)"
Remove-Item -Recurse $folder
Shoot '2-準備'
Wait $title 'ブラウザで「承認」を押してください' 300
Start-Sleep 5; Shoot '3-ログイン'
$own = "$env:LOCALAPPDATA\SkillShell\claude"
Check (Test-Path "$own\.local\bin\claude.exe") '公式のclaudeが、専用の場所に入った'
Check (-not (Test-Path "$env:USERPROFILE\.local\bin\claude.exe")) 'ふだんの場所には入れていない'
foreach ($place in 'Desktop', 'Programs') { Check (Test-Path (Join-Path ([Environment]::GetFolderPath($place)) "$title.lnk")) "$place にある" }
Press $title 'やめる'
Wait $title 'ログインする' 60
Start-Sleep 1; Shoot '4-ログイン前'

# 次からは、ショートカットで開く。
$running.CloseMainWindow() | Out-Null
Check $running.WaitForExit(15000) '閉じると終わる'
Start-Process (Join-Path ([Environment]::GetFolderPath('Desktop')) "$title.lnk")
Wait $title 'ログインする' 60
Check (@(Get-Process | Where-Object { $_.Path -eq $placed.FullName }).Count -eq 1) 'ショートカットから開けた'

# 配る形のアプリで、入力から結果まで。
(Get-Process | Where-Object { $_.Path -eq $placed.FullName }) | ForEach-Object { $_.CloseMainWindow() | Out-Null; $_.WaitForExit(15000) | Out-Null }
$bin = "$own\.local\bin"
Remove-Item "$bin\claude.exe"
Copy-Item "$Fake\*" $bin
Move-Item "$bin\FakeClaude.exe" "$bin\claude.exe"
Set-Content "$own\.claude\signed" ''
[IO.File]::WriteAllText("$env:USERPROFILE\claude.steps", @'
next
say {"type":"control_response","response":{"subtype":"success","request_id":"init","response":{"commands":[{"name":"skillapp:polite-mail"}]}}}
next
say {"type":"control_request","request_id":"q1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"いつまでに返事がほしいですか？","options":[{"label":"今週中","description":"急ぎではない"},{"label":"明日","description":"急ぎ"}],"multiSelect":false}]}}}
next
file メール.txt=お世話になっております。
say {"type":"result","is_error":false,"result":"件名：**会議の変更**のお願い\n\nお世話になっております。"}
next
say {"type":"result","is_error":false,"result":"短くしました。"}
next
'@)
$opened = Start-Process $placed.FullName -PassThru
Wait $title 'メールを作る' 60
$box = $automation::RootElement.FindFirst('Children', (New-Object Windows.Automation.PropertyCondition $automation::NameProperty, $title)).FindFirst('Descendants',
    (New-Object Windows.Automation.PropertyCondition $automation::ControlTypeProperty, ([Windows.Automation.ControlType]::Edit)))
$box.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('明日の会議を、1時間遅らせたい')
Start-Sleep 1; Shoot '5-入力'
Press $title 'メールを作る'
Wait $title 'いつまでに返事がほしいですか？' 30
$choice = $automation::RootElement.FindFirst('Children', (New-Object Windows.Automation.PropertyCondition $automation::NameProperty, $title)).FindFirst('Descendants',
    (New-Object Windows.Automation.PropertyCondition $automation::ControlTypeProperty, ([Windows.Automation.ControlType]::RadioButton)))
$choice.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
Start-Sleep 1; Shoot '6-質問'
Press $title 'これで続ける'
Wait $title 'できたファイル' 30
Start-Sleep 1; Shoot '7-結果'
Check (Test-Path "$env:USERPROFILE\Downloads\メール.txt") '「ダウンロード」に入った'
Check (Get-Content -Raw "$env:USERPROFILE\log").Contains('"answers"') '答えが届いた'
Press $title 'もう少し短く'
Start-Sleep 4; Shoot '8-直し'
$opened.CloseMainWindow() | Out-Null
Check $opened.WaitForExit(15000) '閉じると終わる'
Check (-not (Get-Process claude -ErrorAction SilentlyContinue)) '裏で動くものも残らない'
