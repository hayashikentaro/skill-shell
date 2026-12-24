import Foundation
import SkillShellCore

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3 else {
    FileHandle.standardError.write(Data("使い方: MakeApp <ひな形の実行ファイル> <出力先> <スキルのフォルダ>...\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
var failed = false
for path in arguments.dropFirst(2) {
    do {
        let skill = try Skill(folder: URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL)
        print(try AppBuilder.build(skill: skill, template: URL(fileURLWithPath: arguments[0]), into: output).path)
    } catch {
        FileHandle.standardError.write(Data("\(path): \(error.localizedDescription)\n".utf8))
        failed = true
    }
}
exit(failed ? 1 : 0)
