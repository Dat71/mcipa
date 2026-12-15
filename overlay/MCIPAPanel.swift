import SwiftUI
import Perception
import SwiptermKit
import Foundation

struct MCIPAPanel: View {
    let services: AppServices
    @AppStorage("mcipa.port") private var port = "19132"
    @AppStorage("mcipa.host") private var host = "0.0.0.0"
    @AppStorage("mcipa.name") private var name = "My Bedrock Server"
    @AppStorage("mcipa.ram") private var ram = 768
    @AppStorage("mcipa.players") private var players = 5
    @State private var background = true
    @State private var agreed = false
    @State private var status = ""
    @State private var busy = false

    private var serverSession: TerminalSession? {
        services.sessionManager.sessions.first {
            $0.shortcut?.name == "MCIPA Server" && $0.phase != .finished(.exited(code: 0))
                && !$0.phase.isFinishedForMCIPA
        }
    }
    private var validPort: UInt16? {
        guard let value = UInt16(port), value >= 1024 else { return nil }
        return value
    }
    private var cleanName: String {
        String(name.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" || $0 == "_" }.prefix(48))
    }

    var body: some View {
        WithPerceptionTracking {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("MCIPA • Bedrock").font(.headline)
                    Spacer()
                    Text(serverSession == nil ? "Stopped" : "Console active").font(.caption)
                }
                TextField("Server name", text: $name).textFieldStyle(.roundedBorder)
                HStack {
                    Picker("Guest host", selection: $host) {
                        Text("All interfaces").tag("0.0.0.0")
                        Text("Guest loopback").tag("127.0.0.1")
                    }.pickerStyle(.menu)
                    TextField("UDP port", text: $port)
                        .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                }
                HStack {
                    Picker("Heap", selection: $ram) {
                        ForEach([512, 768, 1024, 1536], id: \.self) { value in
                            Text("\(value) MB").tag(value)
                        }
                    }
                    Stepper("Players: \(players)", value: $players, in: 1...10)
                }.font(.caption)
                Toggle("Keep running in background (location permission)", isOn: $background).font(.caption)
                Toggle("I accept the PowerNukkitX license", isOn: $agreed).font(.caption)
                Link("Read license", destination: URL(string: "https://github.com/PowerNukkitX/PowerNukkitX")!).font(.caption)
                HStack {
                    Button("Start Server") { start() }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || serverSession != nil || validPort == nil || cleanName.isEmpty || !agreed)
                    Button("Stop") {
                        if let session = serverSession {
                            session.mcipaSend("stop\n")
                            status = "Stop requested; watch console."
                        }
                    }.disabled(serverSession?.phase != .running)
                    Button("Console") {
                        if let session = serverSession {
                            services.sessionManager.activeSessionID = session.id
                        }
                    }.disabled(serverSession == nil)
                }
                HStack {
                    Text("Test: 127.0.0.1:\(port) / UDP").font(.caption.monospaced())
                    Spacer()
                    Button("Forward UDP") {
                        guard let p = validPort else { return }
                        let failure = services.system.network.setForwarding(LinuxPort(.udp, p), enabled: true)
                        status = failure == nil ? "Forward requested. Check Network panel and console." : "Port forwarding failed."
                    }.font(.caption).disabled(validPort == nil)
                }
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                Text("First setup: Ubuntu Noble ARM64, root or sudo. Server console shows installation and startup. iOS may suspend the app.").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(10)
            .background(.regularMaterial)
            .disabled(services.system.state != .running)
        }
    }

    private func start() {
        guard let p = validPort, !cleanName.isEmpty, serverSession == nil else { return }
        let address = host == "127.0.0.1" ? host : "0.0.0.0"
        let title = cleanName
        let heap = [512,768,1024,1536].contains(ram) ? ram : 768
        let count = min(10, max(1, players))
        let command = """
        sh -c 'set -eu
        mkdir -p "$HOME/mcipa-server"
        cd "$HOME/mcipa-server"
        if ! command -v java >/dev/null || ! java -version 2>&1 | grep -q "version \\"21\\." || ! python3 -c "import yaml" 2>/dev/null || ! command -v curl >/dev/null; then
          if [ "$(id -u)" = 0 ]; then apt-get update && apt-get install -y openjdk-21-jre-headless python3-yaml curl ca-certificates; else sudo apt-get update && sudo apt-get install -y openjdk-21-jre-headless python3-yaml curl ca-certificates; fi
        fi
        if [ ! -s powernukkitx.jar ]; then
          curl --fail --location --retry 2 --output powernukkitx.jar.tmp https://github.com/PowerNukkitX/PowerNukkitX/releases/download/3.0.8/powernukkitx.jar
          mv powernukkitx.jar.tmp powernukkitx.jar
        fi
        python3 - <<PY
        import pathlib, yaml
        p = pathlib.Path("pnx.yml")
        d = yaml.safe_load(p.read_text()) if p.exists() else {}
        d = d or {}
        d.setdefault("config", {}).setdefault("version", "3.0.2")
        d.setdefault("settings", {}).update({"ip": "\(address)", "port": \(p), "maxPlayers": \(count), "motd": "\(title)", "xboxAuth": True})
        d.setdefault("gameplay-settings", {}).update({"gamemode": 0, "viewDistance": 4})
        p.write_text(yaml.safe_dump(d, allow_unicode=True, sort_keys=False))
        PY
        exec java -Xms128M -Xmx\(heap)M -XX:ActiveProcessorCount=2 -jar powernukkitx.jar --skip-setup --language eng --accept-license
        '
        """
        busy = true
        status = "Preparing server. Watch the terminal."
        Task { @MainActor in
            defer { busy = false }
            if background {
                do { try await services.location.enableCaffeinateFromCommand() }
                catch { status = "Background permission unavailable: \(error.localizedDescription)" }
            } else {
                services.location.setCaffeinateEnabled(false)
            }
            services.sessionManager.addSession(shortcut: TerminalShortcut(name: "MCIPA Server", command: command, icon: "gamecontroller"))
            let network = services.system.network
            let target = LinuxPort(.udp, p)
            for _ in 0..<180 {
                guard serverSession != nil else { break }
                if network.ports.contains(where: { $0.id == target }) {
                    let failure = network.setForwarding(target, enabled: true)
                    status = failure == nil ? "UDP forwarding requested. Test Minecraft after server startup." : "Forwarding failed; check Network panel."
                    break
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

private extension TerminalSession.Phase {
    var isFinishedForMCIPA: Bool {
        if case .finished = self { return true }
        return false
    }
}
