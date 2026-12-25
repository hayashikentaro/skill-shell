import Foundation
import SkillShellCore

func complain(_ text: String) { FileHandle.standardError.write(Data((text + "\n").utf8)) }

signal(SIGPIPE, SIG_IGN)
setvbuf(stdout, nil, _IOLBF, 0) // 途中のお知らせを、順番どおりにすぐ出す。
var paths: [String] = []
var makeSet = false
var windows = false
var url: String?
var rest = CommandLine.arguments.dropFirst()
while let argument = rest.popFirst() {
    switch argument {
    case "--set": makeSet = true
    case "--windows": (makeSet, windows) = (true, true)
    case "--url": url = rest.popFirst()
    default: paths.append(argument)
    }
}
guard paths.count >= 3, url == nil || paths.count == 3 else {
    complain("使い方: MakeApp [--set|--windows [--url zipの場所]] <ひな形の実行ファイル（Windows版は windows/App）> <出力先> <スキルのフォルダ>...（--url はスキル1つのときだけ）")
    exit(2)
}

let output = URL(fileURLWithPath: paths[1], isDirectory: true)
var failed = false
for path in paths.dropFirst(2) {
    do {
        let folder = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        if makeSet, !FileManager.default.fileExists(atPath: folder.appendingPathComponent("app.json").path) {
            print("画面の定義がないので、Claudeに案を作ってもらいます：\(folder.lastPathComponent)")
            let guide = try String(contentsOfFile: "docs/skill-format.md", encoding: .utf8)
            try ManifestDrafter.draft(for: folder, guide: guide, claude: ClaudeCommand.locate())
            print("  保存しました。直したいときは編集して、もう一度実行してください：\(folder.path)/app.json")
        }
        let skill = try Skill(folder: folder)
        if windows {
            print(try WindowsSet.make(skill: skill, project: URL(fileURLWithPath: paths[0]), into: output, url: url).path)
            continue
        }
        let app = try AppBuilder.build(skill: skill, template: URL(fileURLWithPath: paths[0]), into: output)
        print(makeSet ? try InstallSet.make(app: app, skill: skill, into: output, url: url).path : app.path)
    } catch {
        complain("\(path): \(error.localizedDescription)")
        failed = true
    }
}
exit(failed ? 1 : 0)
