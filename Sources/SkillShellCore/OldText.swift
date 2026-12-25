import Foundation

/// Windowsなどで作った古い形式のテキストを、AIが読めるUTF-8にする。
enum OldText {
    static let types: Set<String> = ["txt", "text", "md", "csv", "tsv", "log", "srt", "vtt"]

    /// UTF-8に直した中身。直さなくてよいときと、形式がわからないときは nil。
    static func utf8(_ data: Data) -> Data? {
        decode(data).map { Data($0.utf8) }
    }

    private static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        // JIS は英数字と同じ範囲の文字だけでできているので、UTF-8より先に見分ける。
        if data.range(of: Data([0x1B, 0x24])) != nil, let text = String(data: data, encoding: .iso2022JP) { return text }
        if String(data: data, encoding: .utf8) != nil { return nil }
        // 半角カナだけの Shift_JIS は、EUC の漢字としても読めてしまう。かなが出てくるときだけ EUC とみなす。
        if let text = String(data: data, encoding: .japaneseEUC),
           text.unicodeScalars.contains(where: { (0x3041...0x30FA).contains($0.value) }) { return text }
        return String(data: data, encoding: .shiftJIS)
    }
}
