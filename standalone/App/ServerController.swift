import Foundation
import SwiftUI
import UIKit
import Darwin
import CryptoKit
import SwiptermKit
import SwiptermKernel

struct ServerOptions: Sendable {
    var name: String
    var port: UInt16
    var heap: Int
    var players: Int
    var profile: String
    var guestAddress: String
    var advertisedAddress: String
    var mediaPort: UInt16 { port == .max ? port - 1 : port + 1 }
}

enum ServerError: LocalizedError {
    case seedMissing, seedInvalid, unavailable(String)
    var errorDescription: String? {
        switch self {
        case .seedMissing: "Không tìm thấy bộ cài Alpine trong app."
        case .seedInvalid: "Không xác minh được bộ cài Alpine."
        case let .unavailable(value): value
        }
    }
}

@MainActor
final class LogUI: ObservableObject {
    @Published var lines: [LogLine] = []
    @Published var latest = 0
    private var revision = -1
    func watch(_ disk: LogFile) async {
        revision = -1
        while !Task.isCancelled {
            if let (rev, values) = await disk.snapshot(since: revision) {
                revision = rev
                lines = values
                if let id = values.last?.id { latest = id }
            }
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { break }
        }
    }
}

@MainActor
final class ServerController: ObservableObject {
    enum Stage: String {
        case stopped = "Đã dừng", preparing = "Đang chuẩn bị", booting = "Đang khởi động"
        case starting = "Đang tải máy chủ", ready = "Máy chủ đã khởi động"
        case stopping = "Đang lưu và dừng", failed = "Không khởi động được"
        var active: Bool { self != .stopped && self != .failed }
    }
    @Published private(set) var stage = Stage.stopped
    @Published private(set) var detail = "Bấm Khởi động để bắt đầu."
    @Published private(set) var localProgress: Double?
    @Published private(set) var forwarding = "Chưa kiểm tra"
    @Published private(set) var connectionAddress = "127.0.0.1"
    @Published private(set) var joinPort: UInt16 = 19132
    @Published private(set) var mediaPort: UInt16 = 19133
    let logUI = LogUI()
    let log: LogFile

    private let dataFolder: URL
    private var runtime: LinuxRuntime?
    private var terminal: LinuxTerminal?
    private var runTask: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var epoch = UUID()
    private var stopRequested = false
    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MCIPA", isDirectory: true)
        dataFolder = base
        log = LogFile(folder: base.appendingPathComponent("Logs", isDirectory: true))
    }

    func start(_ options: ServerOptions) {
        guard !stage.active else { return }
        stopRequested = false
        let token = UUID()
        epoch = token
        stage = .preparing
        detail = "Đang kiểm tra môi trường. Lần đầu sẽ tải Java và PowerNukkitX."
        forwarding = "Đang chờ cổng"
        connectionAddress = options.advertisedAddress
        joinPort = options.port
        mediaPort = options.mediaPort
        runTask = Task { await run(options, token: token) }
    }

    func stop() {
        guard stage.active, stage != .stopping else { return }
        stopRequested = true
        stage = .stopping
        detail = "Yêu cầu máy chủ lưu thế giới trước khi dừng."
        if let terminal {
            Task { await terminal.write(Data("stop\n".utf8)) }
        } else {
            runTask?.cancel()
        }
    }

    func forceStop() {
        guard stage == .stopping else { return }
        terminal?.close()
        if let runtime {
            // Only invoked after the user's separate confirmation. Save may not complete.
            Task.detached(priority: .utility) { runtime.shutdown() }
        } else {
            runTask?.cancel()
        }
    }

    func handleBackground() {
        guard stage.active, backgroundTask == .invalid else { return }
        // Standard short iOS background task only. Does not bypass app suspension.
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "MCIPA Save") { [weak self] in
            Task { @MainActor in
                self?.stop()
                self?.endBackgroundTask()
            }
        }
    }

    func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func append(_ text: String) async {
        _ = await log.append(Data((text + "\n").utf8))
    }
    private func run(_ options: ServerOptions, token: UUID) async {
        var reader: Task<Void, Never>?
        var openedTerminal: LinuxTerminal?
        var activeRuntime: LinuxRuntime?
        do {
            try await log.begin()
            await append("[MCIPA] Bắt đầu cấu hình Bedrock \(options.profile), TCP \(options.port), UDP \(options.mediaPort).")
            let root = try await prepareRoot(token: token)
            stage = .booting
            detail = "Đang mở môi trường máy chủ."
            localProgress = nil
            let portForwarding: [LinuxPort: Bool] = [
                LinuxPort(.tcp, options.port): true, LinuxPort(.udp, options.mediaPort): true
            ]
            // This is the embeddable ARM64 Linux engine, not the Swipterm app.
            // No SwiftTerm/Ghostty, no JIT, app-location background hacks or device pairing.
            LinuxRuntime.isJITEnabled = false
            let configuration = LinuxRuntime.Configuration(
                root: root, initMode: .managed, kernel: .native(.swipterm),
                hostname: "mcipa", forwarding: portForwarding, blocksDevicePairing: true
            )
            let host = try await LinuxRuntime.boot(configuration) { _ in }
            activeRuntime = host
            runtime = host
            try await host.waitReady(timeout: 45)
            try Task.checkCancellation()
            let tty = try host.makeTerminal(size: .init(columns: 120, rows: 32))
            openedTerminal = tty
            let path = "/root/mcipa-start.sh"
            guard let launch = Bundle.main.url(forResource: "launch-server", withExtension: "sh") else {
                throw ServerError.unavailable("Thiếu bộ khởi động máy chủ.")
            }
            try await host.fileSystem.writeFile(path, contents: Data(contentsOf: launch), permissions: 0o600)
            let store = log
            reader = Task.detached(priority: .utility) { [weak self] in
                for await data in tty.output {
                    if Task.isCancelled { break }
                    let newLines = await store.append(data)
                    // Only communicate a lifecycle event; log rendering polls in 200 ms batches.
                    if newLines.contains(where: {
                        let l = $0.lowercased()
                        return l.contains("done (") && l.contains("help")
                    }) {
                        await self?.serverReady(token: token, options: options)
                    }
                }
            }
            stage = .starting
            detail = "Đang cài hoặc mở PowerNukkitX. Xem Console nếu cần."
            let config = LinuxProcess.Configuration(
                executablePath: "/bin/sh",
                arguments: [path, options.guestAddress, String(options.port), String(options.heap),
                            String(options.players), options.name, options.profile, options.advertisedAddress],
                environment: ["HOME": "/root", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                              "USER": "root", "TERM": "dumb", "LANG": "C.UTF-8", "NO_COLOR": "1"],
                workingDirectory: "/root", standardInput: .terminal(tty), standardOutput: .terminal(tty),
                standardError: .terminal(tty)
            )
            let proc = try await host.spawn(config)
            terminal = tty
            if stopRequested { await tty.write(Data("stop\n".utf8)) }
            let exit = await proc.termination
            // Let the reader drain final save and shutdown messages before closing its transport.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if stopRequested || exit == .exited(0) {
                stage = .stopping
                detail = "Máy chủ đã dừng. Có thể xuất nhật ký."
                await append("[MCIPA] Kết thúc máy chủ: \(exit).")
            } else {
                await append("[MCIPA] Tiến trình kết thúc: \(exit).")
                stage = .stopping
                detail = "Máy chủ kết thúc bất ngờ. Xem Console để đọc lỗi."
            }
        } catch {
            stage = .stopping
            if stopRequested || error is CancellationError {
                detail = "Đã hủy khởi động."; await append("[MCIPA] Đã hủy.")
            } else {
                detail = error.localizedDescription
                await append("[MCIPA] Lỗi: \(error.localizedDescription)")
            }
        }
        let success = stopRequested || detail.hasPrefix("Máy chủ đã dừng")
        openedTerminal?.close()
        reader?.cancel()
        if let reader { await reader.value }
        terminal = nil
        if let activeRuntime { await Task.detached(priority: .utility) { activeRuntime.shutdown() }.value }
        runtime = nil
        await log.finish()
        localProgress = nil
        forwarding = "Chưa kiểm tra"
        endBackgroundTask()
        stage = success ? .stopped : .failed
    }

    private func serverReady(token: UUID, options: ServerOptions) {
        guard epoch == token, stage == .starting else { return }
        stage = .ready
        detail = "PowerNukkitX đã báo sẵn sàng. Hãy thử vào bằng Minecraft cùng phiên bản."
        if let runtime {
            let ports = runtime.networkStatus.ports
            let wanted = [LinuxPort(.tcp, options.port), LinuxPort(.udp, options.mediaPort)]
            let bound = wanted.allSatisfy { port in
                ports.contains { $0.id == port && $0.isForwarded && $0.bindings.contains { $0.state == .bound } }
            }
            forwarding = bound ? "TCP và UDP đã mở trên iPhone" : "Chưa xác nhận đủ TCP và UDP"
        }
    }

    private func prepareRoot(token: UUID) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: dataFolder, withIntermediateDirectories: true)
        let root = dataFolder.appendingPathComponent("AlpineARM64", isDirectory: true)
        if LinuxRootImage.isInstalled(at: root) { return root }
        guard !fm.fileExists(atPath: root.path) else {
            throw ServerError.unavailable("Môi trường không hoàn chỉnh. Không tự xóa dữ liệu; xuất nhật ký để kiểm tra.")
        }
        guard let archive = Bundle.main.url(forResource: "seed", withExtension: "tar.gz") else { throw ServerError.seedMissing }
        let fingerprint = "3f1bd6811370264cc363bb991ff15ac67621b239ea6e25ff2eb22af3d0641473"
        let digest = try await Task.detached(priority: .utility) {
            SHA256.hash(data: try Data(contentsOf: archive, options: .mappedIfSafe))
                .map { String(format: "%02x", $0) }.joined()
        }.value
        guard digest == fingerprint else { throw ServerError.seedInvalid }
        try Task.checkCancellation()
        let staging = dataFolder.appendingPathComponent("installation-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        let builder = try LinuxRootImageBuilder(root: staging)
        try await builder.add(.archive(at: archive)) { [weak self] value in
            Task { @MainActor in
                guard let self, self.epoch == token, self.stage == .preparing else { return }
                self.localProgress = value
            }
        }
        try Task.checkCancellation()
        let mirror = "https://dl-cdn.alpinelinux.org/alpine/v3.23"
        try builder.write(Data(("\(mirror)/main\n\(mirror)/community\n").utf8), to: "/etc/apk/repositories")
        try await builder.finish()
        try fm.moveItem(at: staging, to: root)
        return root
    }

    static func wifiAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var cursor = first
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard String(cString: item.pointee.ifa_name) == "en0", let address = item.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var output = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &output, socklen_t(output.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: output)
            }
        }
        return nil
    }
}
