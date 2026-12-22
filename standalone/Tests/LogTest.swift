import Foundation
@main struct LogTests {
    static func require(_ ok: Bool, _ message: String) {
        if !ok { fatalError(message) }
    }
    static func main() async throws {
        var tail = LogTail()
        let utf = Array("Đã mở máy chủ\n".utf8)
        require(tail.push(Data(utf.prefix(1))).isEmpty, "split UTF8 should not emit early")
        require(tail.push(Data(utf.dropFirst())) == ["Đã mở máy chủ"], "split UTF8 must round trip")
        let esc = String(UnicodeScalar(27)!)
        let cleaned = tail.push(Data(("\(esc)[31mok\(esc)[0m token=abc password: abc\r\n").utf8))
        require(cleaned == ["ok token=<ẩn> password: <ẩn>"], "filter secrets and ANSI before exporting")
        let auth = tail.push(Data("Authorization: Bearer keep-this-private\n".utf8))
        require(auth == ["Authorization: <ẩn>"], "do not leave the Bearer credential in text")
        let boom = (0..<800).map { "row-\($0)" }.joined(separator: "\n") + "\n"
        _ = tail.push(Data(boom.utf8))
        require(tail.lines.count == 400 && tail.lines.first?.text == "row-400", "bounded rendering window")
        require(Set(tail.lines.map(\.id)).count == 400, "stable unique identifiers")
        let disk = LogFile(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        try await disk.begin()
        _ = await disk.append(Data("begin-diagnostic\n".utf8))
        _ = await disk.append(Data(boom.utf8))
        _ = await disk.append(Data("last-fragment".utf8))
        await disk.finish()
        let out = try await disk.export()
        let exported = try String(contentsOf: out, encoding: .utf8)
        require(exported.hasPrefix("begin-diagnostic\n"), "export must include non-visible early data")
        require(exported.hasSuffix("last-fragment\n"), "export must include final partial line")
        require(out.pathExtension == "txt", "export filename")
        print("MCIPA log tests passed: split UTF-8, ANSI, token redaction, bounded view, full diagnostic export.")
    }
}
