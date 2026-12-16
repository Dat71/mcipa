import SwiftUI
import Perception
import SwiptermKit
import Foundation
import Darwin
import UIKit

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
    @State private var wifiAddress: String?

    private var serverSession: TerminalSession? {
        services.sessionManager.sessions.first {
            $0.shortcut?.name == "MCIPA Server" && $0.phase != .finished(.exited(code: 0))
                && !$0.phase.isFinishedForMCIPA
        }
    }
    private var latestServerSession: TerminalSession? {
        services.sessionManager.sessions.last { $0.shortcut?.name == "MCIPA Server" }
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
                    .disabled(busy || serverSession != nil)
                HStack {
                    Picker("Guest host", selection: $host) {
                        Text("Wi-Fi + this iPhone").tag("0.0.0.0")
                        Text("This iPhone only").tag("127.0.0.1")
                    }.pickerStyle(.menu)
                    TextField("UDP port", text: $port)
                        .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                }.disabled(busy || serverSession != nil)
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
                        if let session = latestServerSession {
                            services.sessionManager.activeSessionID = session.id
                        }
                    }.disabled(latestServerSession == nil)
                }
                HStack {
                    Text("This iPhone: 127.0.0.1:\(port)").font(.caption.monospaced())
                    Spacer()
                    Button("Forward UDP") {
                        guard let p = validPort else { return }
                        let failure = services.system.network.setForwarding(LinuxPort(.udp, p), enabled: true)
                        status = failure == nil ? "Forward requested. Check Network panel and console." : "Port forwarding failed."
                    }.font(.caption).disabled(validPort == nil)
                }
                if host == "0.0.0.0" {
                    Text(wifiAddress.map { "Same Wi-Fi: \($0):\(port) / UDP" } ?? "Connect to Wi-Fi to show the LAN address.")
                        .font(.caption.monospaced()).textSelection(.enabled)
                }
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                Text("Setup supports Alpine and Ubuntu/Debian with Java 21. Wait for server-ready messages in Console. iOS may suspend the app.").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(10)
            .background(.regularMaterial)
            .disabled(services.system.state != .running)
            .onAppear { wifiAddress = Self.currentWiFiAddress() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                wifiAddress = Self.currentWiFiAddress()
            }
        }
    }

    private func start() {
        guard let p = validPort, !cleanName.isEmpty, agreed, !busy,
              services.system.state == .running, serverSession == nil else { return }
        let address = host == "127.0.0.1" ? host : "0.0.0.0"
        let title = cleanName
        let heap = [512,768,1024,1536].contains(ram) ? ram : 768
        let count = min(10, max(1, players))
        let command = "/bin/sh -c " + Self.shellQuote(Self.serverScript)
            + " mcipa \(address) \(p) \(heap) \(count) " + Self.shellQuote(title)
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
            for _ in 0..<1800 {
                guard serverSession != nil else {
                    status = "Server session ended. Open Console to read the error."
                    break
                }
                if network.ports.contains(where: { $0.id == target }) {
                    let failure = network.setForwarding(target, enabled: true)
                    status = failure == nil ? "UDP forwarding requested. Test Minecraft after server startup." : "Forwarding failed; check Network panel."
                    break
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private static func currentWiFiAddress() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0 else { return nil }
        defer { freeifaddrs(interfaces) }
        var cursor = interfaces
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard String(cString: entry.pointee.ifa_name) == "en0",
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer,
                           socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(cString: buffer)
            }
        }
        return nil
    }

    // Arguments carry user settings without inserting them into shell or Python source.
    private static let serverScript = #"""
    set -eu
    PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
    export PATH
    stage="checking dependencies"
    trap 'code=$?; if [ "$code" -ne 0 ]; then printf "\nMCIPA failed while %s (exit %s). Read the error above, then retry Start Server.\n" "$stage" "$code" >&2; fi' EXIT

    fail() { printf '%s\n' "$*" >&2; exit 1; }
    run_root() {
        if [ "$(id -u)" = 0 ]; then
            "$@"
        elif command -v sudo >/dev/null 2>&1; then
            sudo "$@"
        elif command -v doas >/dev/null 2>&1; then
            doas "$@"
        else
            fail "Package installation needs root, sudo or doas in this Linux container."
        fi
    }
    select_java() {
        JAVA=java
        for candidate in /usr/lib/jvm/java-21-openjdk*/bin/java; do
            if [ -x "$candidate" ]; then JAVA="$candidate"; break; fi
        done
    }
    java21_available() {
        "$JAVA" -version 2>&1 | grep -Eq 'version "21([."]|$)'
    }
    select_java
    if ! java21_available || ! python3 -c 'import yaml' 2>/dev/null || ! command -v curl >/dev/null 2>&1; then
        stage="installing Java 21, Python YAML and curl"
        if command -v apk >/dev/null 2>&1; then
            # Use community from the same configured Alpine release and mirror.
            community=$(awk '$1 !~ /^#/ && $1 ~ /\/main\/?$/ {sub(/\/main\/?$/, "/community", $1); print $1; exit}' /etc/apk/repositories)
            if [ -n "$community" ]; then
                run_root apk --repository "$community" add --no-cache openjdk21-jre-headless python3 py3-yaml curl ca-certificates || fail "Alpine package installation failed. Check the error and network connection above."
            else
                run_root apk add --no-cache openjdk21-jre-headless python3 py3-yaml curl ca-certificates || fail "Alpine package installation failed. Enable the community repository for your Alpine version."
            fi
        elif command -v apt-get >/dev/null 2>&1; then
            run_root apt-get update || fail "Updating the Ubuntu/Debian package index failed."
            run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y openjdk-21-jre-headless python3-yaml curl ca-certificates || fail "Installing Java 21 failed. Use Ubuntu Noble or a Debian release with OpenJDK 21."
        else
            fail "Automatic setup supports Alpine (apk) and Ubuntu/Debian (apt-get). Select one of these containers, or install Java 21, Python YAML and curl manually."
        fi
        select_java
    fi
    java21_available || fail "Java 21 is required. Check the Java installation output above."
    python3 -c 'import yaml' || fail "Python YAML is unavailable."
    command -v curl >/dev/null 2>&1 || fail "curl is unavailable."

    mkdir -p "$HOME/mcipa-server"
    cd "$HOME/mcipa-server"
    stage="downloading PowerNukkitX"
    if [ ! -s powernukkitx.jar ]; then
        curl --fail --location --retry 2 --connect-timeout 30 --output powernukkitx.jar.tmp https://github.com/PowerNukkitX/PowerNukkitX/releases/download/3.0.8/powernukkitx.jar
        python3 - <<'PY'
    import hashlib, pathlib
    jar = pathlib.Path("powernukkitx.jar.tmp")
    expected = "f8cbc33827b05d449b1186f8474fb515a76cf13440a11301cd4134f1ab902da5"
    if hashlib.sha256(jar.read_bytes()).hexdigest() != expected:
        raise SystemExit("PowerNukkitX download checksum mismatch. Retry Start Server.")
    PY
        mv powernukkitx.jar.tmp powernukkitx.jar
    fi
    stage="saving server settings"
    python3 - "$1" "$2" "$4" "$5" <<'PY'
    import pathlib, shutil, sys, yaml
    path = pathlib.Path("pnx.yml")
    data = yaml.safe_load(path.read_text()) if path.exists() else {}
    if data is None:
        data = {}
    if not isinstance(data, dict):
        raise SystemExit("pnx.yml must contain YAML settings. Repair it before retrying.")
    for key in ("config", "settings", "gameplay-settings"):
        if data.get(key) is None:
            data[key] = {}
        if not isinstance(data[key], dict):
            raise SystemExit("Invalid settings section in pnx.yml: " + key)
    data["config"].setdefault("version", "3.0.2")
    data["settings"].update(ip=sys.argv[1], port=int(sys.argv[2]), maxPlayers=int(sys.argv[3]), motd=sys.argv[4], xboxAuth=True)
    data["gameplay-settings"].setdefault("gamemode", 0)
    data["gameplay-settings"].setdefault("viewDistance", 4)
    if path.exists():
        shutil.copy2(path, "pnx.yml.bak")
    temporary = path.with_suffix(".yml.tmp")
    temporary.write_text(yaml.safe_dump(data, allow_unicode=True, sort_keys=False))
    temporary.replace(path)
    PY
    stage="starting PowerNukkitX"
    printf '\nStarting server on %s:%s. Wait for the server-ready message.\n' "$1" "$2"
    exec "$JAVA" -Xms128M -Xmx"$3"M -XX:ActiveProcessorCount=2 -jar powernukkitx.jar --skip-setup --language eng --accept-license
    """#
}

private extension TerminalSession.Phase {
    var isFinishedForMCIPA: Bool {
        if case .finished = self { return true }
        return false
    }
}
