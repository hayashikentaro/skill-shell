import AppKit
import CryptoKit
import ImageIO
import SkillShellCore

enum AppExporter {
    /// 今のアプリを複製し、1つのスキルだけを開く専用アプリにする。
    static func export(skill: Skill, from source: URL, to target: URL) throws {
        guard source.pathExtension == "app" else {
            throw SkillError("アプリとして起動しているときだけ作れます。")
        }
        let files = FileManager.default
        if files.fileExists(atPath: target.path) {
            // 保存画面で置き換えを選んでいても、このアプリが作ったもの以外は消さない。
            let existing = NSDictionary(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
            guard existing?[AppModel.skillKey] != nil else {
                throw SkillError("同じ名前の別のアプリがあります。違う名前にしてください。")
            }
        }

        let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }
        let app = temporary.appendingPathComponent(target.lastPathComponent)
        try files.copyItem(at: source, to: app)

        let resources = app.appendingPathComponent("Contents/Resources", isDirectory: true)
        let skills = resources.appendingPathComponent("Skills", isDirectory: true)
        if files.fileExists(atPath: skills.path) { try files.removeItem(at: skills) }
        try files.createDirectory(at: skills, withIntermediateDirectories: true)
        try files.copyItem(at: skill.folder, to: skills.appendingPathComponent(skill.id))
        try icon(symbol: skill.symbol, color: skill.color, to: resources.appendingPathComponent("AppIcon.icns"))

        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let info = NSMutableDictionary(contentsOf: plist) else { throw SkillError("アプリの情報を読めません。") }
        let digest = SHA256.hash(data: Data(skill.id.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        info["CFBundleIdentifier"] = "local.skillshell.skill.\(digest)"
        info["CFBundleName"] = skill.title
        info["CFBundleDisplayName"] = skill.title
        info[AppModel.skillKey] = skill.id
        try info.write(to: plist)

        // 中身を変えると署名が無効になり、起動できなくなるため、付け直す。
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", app.path]
        sign.standardOutput = FileHandle.nullDevice
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        guard sign.terminationStatus == 0 else { throw SkillError("アプリの署名に失敗しました。") }

        if files.fileExists(atPath: target.path) {
            _ = try files.replaceItemAt(target, withItemAt: app)
        } else {
            try files.moveItem(at: app, to: target)
        }
    }

    static func icon(symbol: String, color: String, to url: URL) throws {
        let sizes = [16, 32, 128, 256, 512, 1024]
        guard let file = CGImageDestinationCreateWithURL(url as CFURL, "com.apple.icns" as CFString, sizes.count, nil) else {
            throw SkillError("アイコンを作れませんでした。")
        }
        for size in sizes {
            guard let image = draw(symbol: symbol, color: Palette.nsColor(color), size: size) else {
                throw SkillError("アイコンを作れませんでした。")
            }
            CGImageDestinationAddImage(file, image, nil)
        }
        guard CGImageDestinationFinalize(file) else { throw SkillError("アイコンを作れませんでした。") }
    }

    private static func draw(symbol: String, color: NSColor, size: Int) -> CGImage? {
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
        let top = color.blended(withFraction: 0.25, of: .white) ?? color
        NSGradient(starting: color, ending: top)?.draw(in: shape, angle: 90)

        let config = NSImage.SymbolConfiguration(pointSize: box.width * 0.45, weight: .semibold)
            .applying(.init(paletteColors: [.white]))
        let glyph = (NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil))?.withSymbolConfiguration(config)
        if let glyph {
            let scale = min(1, box.width * 0.62 / max(glyph.size.width, glyph.size.height))
            let area = NSSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
            glyph.draw(in: NSRect(x: box.midX - area.width / 2, y: box.midY - area.height / 2,
                                  width: area.width, height: area.height))
        }
        return bitmap.cgImage
    }
}
