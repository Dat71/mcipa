import SwiftUI
import UIKit

@main
struct MCIPAApp: App {
    var body: some Scene {
        WindowGroup { Dashboard().preferredColorScheme(.dark) }
    }
}

private let mint = Color(red: 0.42, green: 0.96, blue: 0.72)
private let night = Color(red: 0.04, green: 0.07, blue: 0.09)
private let panel = Color(red: 0.10, green: 0.14, blue: 0.17)

struct Dashboard: View {
    @StateObject private var server = ServerController()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("mcipa.name") private var name = "Máy chủ của tôi"
    @AppStorage("mcipa.port") private var port = "19132"
    @AppStorage("mcipa.profile") private var profile = "2225"
    @AppStorage("mcipa.ram") private var ram = 512
    @AppStorage("mcipa.players") private var players = 5
    @AppStorage("mcipa.lan") private var lan = false
    @AppStorage("mcipa.acceptedPNXLicense") private var accepted = false
    @State private var showConsole = false
    @State private var showSettings = false
    @State private var showLicense = false
    @State private var showForce = false
    @State private var problem: String?
    @State private var exported: ExportView.Item?
    @State private var exporting = false
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                heading
                hero
                if server.stage.active { addressCard }
                consoleCard
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "iphone.and.arrow.forward")
                    Text("iOS có thể tạm dừng app khi chuyển sang Minecraft. Không vuốt tắt MCIPA nếu vẫn muốn thử kết nối.")
                }.font(.footnote).foregroundStyle(.secondary)
            }.padding(.horizontal, 19).padding(.vertical, 16).frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(night.ignoresSafeArea())
        .sheet(isPresented: $showSettings) {
            SettingsView(name: $name, port: $port, profile: $profile, ram: $ram, players: $players, lan: $lan)
        }
        .sheet(isPresented: $showLicense) { licenseCard }
        .sheet(item: $exported) { ExportView(url: $0.url) }
        .alert("Không thực hiện được", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("Đóng", role: .cancel) { problem = nil }
        } message: { Text(problem ?? "") }
        .confirmationDialog("Dừng khẩn cấp?", isPresented: $showForce, titleVisibility: .visible) {
            Button("Dừng ngay", role: .destructive) { server.forceStop() }
            Button("Tiếp tục chờ", role: .cancel) {}
        } message: { Text("Thay đổi gần đây trong thế giới có thể chưa được lưu.") }
        .onChange(of: scenePhase) { phase in
            if phase == .background { server.handleBackground() }
            if phase == .active { server.endBackgroundTask() }
        }
    }

    private var heading: some View {
        HStack(spacing: 12) {
            Image(systemName: "shippingbox.fill")
                .font(.title3.bold()).foregroundStyle(night)
                .frame(width: 47, height: 47).background(mint.gradient, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("MCIPA").font(.system(size: 27, weight: .heavy, design: .rounded))
                Text("MÁY CHỦ BEDROCK").font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(2.5).foregroundStyle(mint)
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3").font(.body.weight(.semibold))
                    .frame(width: 46, height: 46).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain).accessibilityLabel("Cấu hình").disabled(server.stage.active)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                Circle().fill(stageColor).frame(width: 8, height: 8)
                Text(server.stage.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(stageColor)
            }
            Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Máy chủ của tôi" : name)
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .lineLimit(2).accessibilityAddTraits(.isHeader)
            Text(server.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let fraction = server.localProgress { ProgressView(value: fraction).tint(mint) }
            Divider().overlay(.white.opacity(0.06))
            HStack(spacing: 10) {
                metric("BEDROCK", profile == "2259" ? "26.70–71" : "26.60–66")
                Spacer()
                metric("RAM", "\(ram) MB")
                Spacer()
                metric("NGƯỜI CHƠI", "\(players)")
            }
            if server.stage == .stopping {
                Button("Dừng khẩn cấp") { showForce = true }
                    .foregroundStyle(.orange).padding(.top, 3)
            } else if server.stage.active {
                action("Dừng máy chủ", icon: "stop.fill", enabledColor: Color.orange) { server.stop() }
            } else {
                action("Khởi động máy chủ", icon: "play.fill", enabledColor: mint) { launch() }
            }
        }.padding(20)
            .background {
                RoundedRectangle(cornerRadius: 25).fill(
                    LinearGradient(colors: [Color(red: 0.075, green: 0.235, blue: 0.195), panel],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay { RoundedRectangle(cornerRadius: 25).strokeBorder(.white.opacity(0.10)) }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(0.7)
                .foregroundStyle(.secondary)
            Text(value).font(.system(.subheadline, design: .rounded, weight: .semibold))
        }
    }

    private func action(_ label: String, icon: String, enabledColor: Color, handler: @escaping () -> Void) -> some View {
        Button(action: handler) {
            Label(label, systemImage: icon)
                .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13)
                .foregroundStyle(night)
                .background(enabledColor.gradient, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).padding(.top, 4)
    }

    private var addressCard: some View {
        let address = "\(server.connectionAddress):\(server.joinPort)"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Kết nối", systemImage: "network").font(.headline)
                Spacer()
                Button {
                    UIPasteboard.general.string = address
                    copied = true
                    Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
                } label: {
                    Label(copied ? "Đã chép" : "Chép", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.subheadline.weight(.medium)).foregroundStyle(mint)
                }.buttonStyle(.plain)
            }
            Text(address).font(.system(.title3, design: .monospaced, weight: .semibold)).textSelection(.enabled)
            Text("TCP \(server.joinPort) • UDP \(server.mediaPort) • \(server.forwarding)")
                .font(.caption).foregroundStyle(.secondary)
            if server.connectionAddress != "127.0.0.1" {
                Text("Cùng iPhone, thử 127.0.0.1 nếu nhập IP Wi-Fi không được.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(15).background(panel, in: RoundedRectangle(cornerRadius: 17))
    }

    private var consoleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showConsole.toggle() }
                } label: {
                    Label(showConsole ? "Thu gọn" : "Console", systemImage: showConsole ? "chevron.up" : "chevron.down")
                        .font(.headline).frame(minHeight: 44)
                }.buttonStyle(.plain).accessibilityHint("Console chỉ đọc, không mở bàn phím")
                Spacer()
                Button {
                    exporting = true
                    Task {
                        defer { exporting = false }
                        do { exported = .init(url: try await server.log.export()) }
                        catch { problem = error.localizedDescription }
                    }
                } label: {
                    Label("Xuất log", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(mint).frame(minHeight: 44)
                }.buttonStyle(.plain).disabled(exporting).accessibilityIdentifier("exportLogs")
            }
            if showConsole { ConsolePanel(log: server.logUI, file: server.log) }
            else { Text("Nhật ký chỉ đọc • Chia sẻ dưới dạng .txt").font(.caption).foregroundStyle(.secondary) }
        }.padding(.horizontal, 15).padding(.bottom, 12).padding(.top, 4)
            .background(panel, in: RoundedRectangle(cornerRadius: 17))
    }

    private var stageColor: Color {
        switch server.stage {
        case .ready: mint
        case .failed: .red
        case .stopped: .gray
        default: .orange
        }
    }

    private func launch() {
        if !accepted { showLicense = true; return }
        guard let number = UInt16(port), number >= 1024 else { problem = "Chọn cổng từ 1024 tới 65535 trong Cấu hình."; return }
        let effective = String(name.filter { !$0.isNewline }.prefix(48)).trimmingCharacters(in: .whitespaces)
        guard !effective.isEmpty else { problem = "Nhập tên máy chủ trong Cấu hình."; return }
        let address: String
        if lan {
            guard let found = ServerController.wifiAddress() else { problem = "Kết nối Wi-Fi rồi thử lại, hoặc chọn dùng cùng iPhone."; return }
            address = found
        } else { address = "127.0.0.1" }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        server.start(ServerOptions(name: effective, port: number, heap: ram, players: players,
                                   profile: profile == "2259" ? "2259" : "2225",
                                   guestAddress: lan ? "0.0.0.0" : "127.0.0.1", advertisedAddress: address))
    }

    private var licenseCard: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Chạy PowerNukkitX").font(.title.bold())
            Text("MCIPA sẽ tự chuẩn bị môi trường Linux và tải máy chủ PowerNukkitX khi bạn chấp nhận. Cần Internet và dung lượng trống ở lần đầu.")
            Link("Đọc giấy phép PowerNukkitX", destination: URL(string: "https://github.com/PowerNukkitX/PowerNukkitX/blob/3.0.8/LICENSE")!)
                .foregroundStyle(mint)
            action("Chấp nhận", icon: "checkmark", enabledColor: mint) {
                accepted = true; showLicense = false
            }
            Button("Để sau") { showLicense = false }.frame(minHeight: 44)
            Spacer()
        }.padding(24).padding(.top, 12).presentationDetents([.medium, .large])
    }
}

struct ConsolePanel: View {
    @ObservedObject var log: LogUI
    let file: LogFile
    @State private var following = true
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Theo dõi dòng cuối", isOn: $following).font(.caption).tint(mint)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if log.lines.isEmpty {
                            Text("Chưa có dòng mới. Dùng Xuất log để mở nhật ký đã lưu.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(log.lines) { entry in
                            Text(verbatim: entry.text.isEmpty ? " " : entry.text)
                                .lineLimit(8).id(entry.id)
                        }
                        Color.clear.frame(height: 1).id("lastLine")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(11)
                }.font(.system(.caption2, design: .monospaced))
                    .frame(height: 230)
                    .foregroundStyle(mint.opacity(0.88))
                    .background(night, in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: log.latest) { _ in if following { proxy.scrollTo("lastLine") } }
                    .onChange(of: following) { value in if value { proxy.scrollTo("lastLine") } }
            }
        }.task { await log.watch(file) }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    private enum Field: Hashable { case name, port }
    @FocusState private var entry: Field?
    @Binding var name: String
    @Binding var port: String
    @Binding var profile: String
    @Binding var ram: Int
    @Binding var players: Int
    @Binding var lan: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section("Máy chủ") {
                    TextField("Tên hiển thị", text: $name).focused($entry, equals: .name)
                    TextField("Cổng kết nối", text: $port).keyboardType(.numberPad).focused($entry, equals: .port)
                    Picker("Phiên bản Minecraft", selection: $profile) {
                        Text("26.60–26.66").tag("2225")
                        Text("26.70–26.71").tag("2259")
                    }
                    Toggle("Chơi qua Wi-Fi", isOn: $lan)
                }
                Section("Hiệu năng") {
                    Picker("RAM tối đa cho Java", selection: $ram) {
                        ForEach([512, 768, 1024], id: \.self) { Text("\($0) MB").tag($0) }
                    }
                    Stepper("Giới hạn người chơi: \(players)", value: $players, in: 1...10)
                    Text("512 MB là điểm bắt đầu để thử chạy chung với Minecraft trên iPhone.")
                        .font(.caption)
                }
                Section("Nguồn mở") {
                    Link("MCIPA và mã nguồn", destination: URL(string: "https://github.com/Dat71/mcipa/tree/standalone")!)
                    Link("SwiptermKit • thư viện máy Linux", destination: URL(string: "https://github.com/swipt-automation/SwiptermKit")!)
                    Link("Alpine Linux", destination: URL(string: "https://alpinelinux.org")!)
                }
            }.navigationTitle("Cấu hình")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Xong") { entry = nil; dismiss() } }
                    ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Ẩn bàn phím") { entry = nil } }
                }
        }.tint(mint)
    }
}

struct ExportView: UIViewControllerRepresentable {
    struct Item: Identifiable { let url: URL; var id: URL { url } }
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
