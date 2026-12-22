import Foundation

struct LogLine: Identifiable, Equatable, Sendable {
    let id: Int
    let text: String
}

// This instance is actor-isolated. UI snapshots are small and independent of the disk log.
struct LogTail {
    private var pending = Data()
    private(set) var lines: [LogLine] = []
    private(set) var revision = 0
    private var nextID = 0
    private let lineLimit = 400
    static let escape = try! NSRegularExpression(
        pattern: #"\x1B(?:\[[0-?]*[ -/]*[@-~]|\][^\x07]*(?:\x07|\x1B\\))"#)
    static let sensitive = try! NSRegularExpression(
        pattern: #"(?i)(bearer\s+|(?:api[_ -]?key|access[_ -]?token|refresh[_ -]?token|token|password|secret|authorization)["']?\s*[:=]\s*)(?:(?:bearer|basic)\s+)?(?:"[^"]*"|'[^']*'|[^\s,;}]+)"#)
    static func filtered(_ text: String) -> String {
        let stripped = escape.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        let safe = String(stripped.unicodeScalars.filter { $0.value == 9 || $0.value >= 32 && $0.value != 127 })
        return sensitive.stringByReplacingMatches(in: safe, range: NSRange(safe.startIndex..., in: safe), withTemplate: "$1<ẩn>")
    }
    mutating func push(_ data: Data) -> [String] {
        pending.append(data)
        var consumed = pending.startIndex
        var out: [String] = []
        for offset in pending.indices where pending[offset] == 10 {
            let bytes = pending[consumed..<offset]
            let line = Self.filtered(String(decoding: bytes.prefix(8192), as: UTF8.self))
            out.append(bytes.count > 8192 ? line + " … [dòng quá dài]" : line)
            consumed = offset + 1
        }
        if consumed > pending.startIndex { pending = Data(pending.suffix(from: consumed)) }
        if pending.count > 8192 {
            out.append(Self.filtered(String(decoding: pending.prefix(8192), as: UTF8.self)) + " … [dòng quá dài]")
            pending.removeAll(keepingCapacity: true)
        }
        append(out)
        return out
    }
    mutating func finish() -> [String] {
        guard !pending.isEmpty else { return [] }
        let last = Self.filtered(String(decoding: pending, as: UTF8.self))
        pending.removeAll()
        append([last])
        return [last]
    }
    private mutating func append(_ output: [String]) {
        guard !output.isEmpty else { return }
        for value in output {
            lines.append(LogLine(id: nextID, text: value))
            nextID += 1
        }
        if lines.count > lineLimit { lines.removeFirst(lines.count - lineLimit) }
        revision += 1
    }
}

actor LogFile {
    // 4 MiB per segment, 3 segments. Snapshot includes all available segments, oldest first.
    private let maxSegment = 4 * 1024 * 1024
    private let folder: URL
    private var tail = LogTail()
    private var writer: FileHandle?
    private var size = 0
    private var truncated = false
    private var writeFailed = false
    init(folder: URL) { self.folder = folder }

    func begin() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try writer?.close(); writer = nil
        // Starting a new session resets the current log. Export before restarting to preserve it.
        for index in 0...2 {
            let url = segment(index)
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        }
        let marker = folder.appendingPathComponent("truncated")
        if fm.fileExists(atPath: marker.path) { try fm.removeItem(at: marker) }
        tail = LogTail(); size = 0; truncated = false; writeFailed = false
        writer = try open(segment(0))
    }
    func append(_ data: Data) -> [String] {
        let output = tail.push(data)
        put(output)
        return output
    }
    func finish() {
        put(tail.finish())
        try? writer?.synchronize()
        try? writer?.close()
        writer = nil
    }
    func snapshot(since revision: Int) -> (Int, [LogLine])? {
        guard revision != tail.revision else { return nil }
        return (tail.revision, tail.lines)
    }
    func export() throws -> URL {
        try writer?.synchronize()
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("MCIPA-Exports", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for url in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
            if let d = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate, d.timeIntervalSinceNow < -86400 {
                try? fm.removeItem(at: url)
            }
        }
        let out = dir.appendingPathComponent("MCIPA-\(UUID().uuidString.prefix(8)).txt")
        let file = try open(out)
        defer { try? file.close() }
        if truncated || writeFailed || fm.fileExists(atPath: folder.appendingPathComponent("truncated").path) {
            try file.write(contentsOf: Data("[Một phần nhật ký không còn được lưu.]\n".utf8))
        }
        var found = false
        for index in (0...2).reversed() {
            guard let src = try? FileHandle(forReadingFrom: segment(index)) else { continue }
            defer { try? src.close() }
            while let chunk = try src.read(upToCount: 65536), !chunk.isEmpty {
                try file.write(contentsOf: chunk); found = true
            }
        }
        if !found { try file.write(contentsOf: Data("MCIPA: chưa có nhật ký máy chủ.\n".utf8)) }
        return out
    }
    private func segment(_ slot: Int) -> URL { folder.appendingPathComponent("current-\(slot).txt") }
    private func open(_ url: URL) throws -> FileHandle {
        try Data().write(to: url, options: .atomic)
        return try FileHandle(forWritingTo: url)
    }
    private func put(_ lines: [String]) {
        guard !lines.isEmpty, writer != nil else { return }
        do {
            for line in lines {
                let bytes = Data((line + "\n").utf8)
                if size + bytes.count > maxSegment { try rotate() }
                try writer?.write(contentsOf: bytes)
                size += bytes.count
            }
        } catch {
            try? writer?.close()
            writer = nil
            writeFailed = true
        }
    }
    private func rotate() throws {
        let fm = FileManager.default
        try writer?.close(); writer = nil
        if fm.fileExists(atPath: segment(2).path) {
            try fm.removeItem(at: segment(2))
            truncated = true
            try Data().write(to: folder.appendingPathComponent("truncated"), options: .atomic)
        }
        for index in [1, 0] where fm.fileExists(atPath: segment(index).path) {
            try fm.moveItem(at: segment(index), to: segment(index + 1))
        }
        writer = try open(segment(0))
        size = 0
    }
}
