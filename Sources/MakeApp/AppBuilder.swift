import AppKit
import ImageIO
import SkillShellCore

/// 共通のひな形に、スキル1つ・名前・アイコンを入れて、1つのアプリにする。
enum AppBuilder {
    /// このひな形から作ったアプリの目印。
    static let markKey = "SkillShellSkill"

    static func build(skill: Skill, template: URL, into output: URL) throws -> URL {
        let files = FileManager.default
        let name = skill.title.components(separatedBy: CharacterSet(charactersIn: "/:\0\n")).joined(separator: "-")
        let target = output.appendingPathComponent("\(name).app", isDirectory: true)
        if files.fileExists(atPath: target.path) {
            // 置き換えるのは、同じスキルから作ったものだけ。
            let existing = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
            guard existing?[markKey] as? String == skill.id else {
                throw SkillError("出力先に、同じ名前の別のアプリがあります：\(target.lastPathComponent)")
            }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: skill.appID)
            guard !running.contains(where: { $0.bundleURL?.standardizedFileURL.path == target.standardizedFileURL.path }) else {
                throw SkillError("「\(name)」が起動中です。閉じてから、もう一度作ってください。")
            }
        }

        let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: temporary) }
        let app = temporary.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        let skills = resources.appendingPathComponent(Skill.resourceName, isDirectory: true)
        try files.createDirectory(at: macOS, withIntermediateDirectories: true)
        try files.createDirectory(at: skills, withIntermediateDirectories: true)
        try files.copyItem(at: template, to: macOS.appendingPathComponent("SkillShell"))
        try files.copyItem(at: skill.folder, to: skills.appendingPathComponent(skill.id))
        try icon(symbol: skill.symbol, color: skill.color, to: resources.appendingPathComponent("AppIcon.icns"))

        let info: NSDictionary = [
            "CFBundleDevelopmentRegion": "ja",
            "CFBundleExecutable": "SkillShell",
            "CFBundleIconFile": "AppIcon",
            "CFBundleIdentifier": skill.appID,
            "CFBundleName": skill.title,
            "CFBundleDisplayName": skill.title,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": skill.version,
            "CFBundleVersion": skill.version,
            "LSMinimumSystemVersion": "13.0",
            "NSHighResolutionCapable": true,
            "NSDownloadsFolderUsageDescription": "できたファイルを「ダウンロード」に入れるために使います。",
            markKey: skill.id,
        ]
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        try sign(app)

        try files.createDirectory(at: output, withIntermediateDirectories: true)
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.moveItem(at: app, to: target)
        return target
    }

    private static func sign(_ app: URL) throws {
        for arguments in [["--force", "--sign", "-"], ["--verify", "--strict"]] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            process.arguments = arguments + [app.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw SkillError("アプリの署名に失敗しました。") }
        }
    }

    static func icon(symbol: String, color: String, to url: URL) throws {
        try icon("com.apple.icns", sizes: [16, 32, 128, 256, 512, 1024], glyph: { box in
            NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(
                .init(pointSize: box * 0.45, weight: .semibold).applying(.init(paletteColors: [.white])))
        }, color: color, to: url)
    }

    static func icon(_ type: String, sizes: [Int], glyph: (CGFloat) -> NSImage?, color: String, to url: URL) throws {
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, sizes.count, nil) else {
            throw SkillError("アイコンを作れませんでした。")
        }
        for size in sizes {
            guard let image = draw(glyph: glyph, color: Palette.color(color), size: size) else {
                throw SkillError("アイコンを作れませんでした。")
            }
            CGImageDestinationAddImage(file, image, nil)
        }
        guard CGImageDestinationFinalize(file) else { throw SkillError("アイコンを作れませんでした。") }
    }

    private static func draw(glyph: (CGFloat) -> NSImage?, color: NSColor, size: Int) -> CGImage? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context

        let side = CGFloat(size)
        let box = NSRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.1, dy: side * 0.1)
        let shape = NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225)
        let color = color.usingColorSpace(.deviceRGB) ?? color
        let top = color.blended(withFraction: 0.25, of: .white) ?? color
        NSGradient(starting: color, ending: top)?.draw(in: shape, angle: 90)

        if let glyph = glyph(box.width) {
            let scale = min(1, box.width * 0.62 / max(glyph.size.width, glyph.size.height))
            let area = NSSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
            glyph.draw(in: NSRect(x: box.midX - area.width / 2, y: box.midY - area.height / 2,
                                  width: area.width, height: area.height))
        }
        return bitmap.cgImage
    }
}
