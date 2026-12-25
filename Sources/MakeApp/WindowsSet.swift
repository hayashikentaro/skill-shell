import AppKit
import SkillShellCore

/// Windowsに渡す1組。zip（中に、アプリのファイルが1つ）と、Claudeに貼る文章。
enum WindowsSet {
    static let installerName = "install.ps1"

    static func make(skill: Skill, project: URL, into output: URL, url: String?) throws -> URL {
        let files = FileManager.default
        if !skill.tools.isEmpty, !files.fileExists(atPath: skill.folder.appendingPathComponent(installerName).path) {
            throw SkillError("このアプリは「\(skill.tools.joined(separator: "」「"))」を使います。Windowsで動く道具と、それを入れる \(installerName) がないので、Windows版は作れません。")
        }
        let name = skill.title.components(separatedBy: CharacterSet(charactersIn: "\\/:*?\"<>|\0\n")).joined(separator: "-")
        let staging = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: staging) }
        let program = staging.appendingPathComponent("zip/\(name).exe")
        try files.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: skill.folder, to: staging.appendingPathComponent(skill.id))
        for (type, file, sizes) in [("com.microsoft.ico", "icon.ico", [16, 32, 48, 128, 256]), ("public.png", "icon.png", [256])] {
            try icon(type, title: skill.title, color: skill.color, sizes: sizes, to: staging.appendingPathComponent(file))
        }

        let folder = output.appendingPathComponent("\(name) セット（Windows）", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("\(name).zip")
        let properties = [
            "SkillFolder": staging.appendingPathComponent(skill.id).path, "SkillPicture": staging.appendingPathComponent("icon.png").path,
            "ApplicationIcon": staging.appendingPathComponent("icon.ico").path, "SkillExe": program.path, "SkillZip": zip.path,
            "Version": skill.version, "AssemblyTitle": skill.title, "Product": skill.title, "Company": "Skill Shell", "Description": skill.appID,
        ]
        let settings = staging.appendingPathComponent("skill.props")
        try ("<Project><PropertyGroup>" + properties.map { "<\($0.key)>\(escape($0.value))</\($0.key)>" }.joined() + "</PropertyGroup></Project>")
            .write(to: settings, atomically: true, encoding: .utf8)
        try publish(project: project, settings: settings, build: project.deletingLastPathComponent()
            .appendingPathComponent("../.build/windows/\(skill.appID)").standardizedFileURL)

        // メモ帳の古い版でも読める形にする。
        let text = InstallSet.windowsPrompt(skill: skill, name: name, digest: try InstallSet.digest(of: zip),
                                            program: try InstallSet.digest(of: program), url: url)
        try ("\u{FEFF}" + text.replacingOccurrences(of: "\n", with: "\r\n"))
            .write(to: folder.appendingPathComponent(InstallSet.promptName), atomically: true, encoding: .utf8)
        return folder
    }

    /// Macの絵文字（SF Symbols）はWindowsのアプリに使えないため、名前の最初の1文字を使う。
    static func icon(_ type: String, title: String, color: String, sizes: [Int], to url: URL) throws {
        let letter = String(title.first { $0.isLetter || $0.isNumber } ?? "・")
        try AppBuilder.icon(type, sizes: sizes, glyph: { box in
            let text = NSAttributedString(string: letter, attributes: [
                .font: NSFont.systemFont(ofSize: box * 0.62, weight: .bold), .foregroundColor: NSColor.white,
            ])
            let image = NSImage(size: text.size(), flipped: false) { text.draw(in: $0); return true }
            return image
        }, color: color, to: url)
    }

    /// ビルドの設定で特別な意味を持つ文字を、ただの文字にする。
    static func escape(_ text: String) -> String {
        text.reduce(into: "") { result, character in
            switch character {
            case "%", "$", "@", "'", "(", ")", ";", "?", "*": result += String(format: "%%%02X", character.asciiValue!)
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            default: result.append(character)
            }
        }
    }

    private static func publish(project: URL, settings: URL, build: URL) throws {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["dotnet", "publish", project.path, "-c", "Release", "-r", "win-x64", "-v", "quiet", "--nologo",
                             "-p:SkillProps=\(settings.path)", "-p:ArtifactsPath=\(build.path)"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SkillError("Windows版を作れませんでした。\n\(log.suffix(3000))") }

        // 作った人のフォルダの場所（ユーザー名）が、残っていないかを見る。
        let home = Data(NSHomeDirectory().utf8), wide = NSHomeDirectory().data(using: .utf16LittleEndian)!
        let made = FileManager.default.enumerator(at: build.appendingPathComponent("obj"), includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { ["SkillShell.dll", "singlefilehost.exe", "apphost.exe"].contains($0.lastPathComponent) } ?? []
        guard !made.isEmpty, try made.allSatisfy({ file in
            let data = try Data(contentsOf: file)
            return data.range(of: home) == nil && data.range(of: wide) == nil
        }) else { throw SkillError("Windows版に、このMacのフォルダの場所が残っています。") }
    }
}
