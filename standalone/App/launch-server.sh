#!/bin/sh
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
if ! java21_available || ! python3 -c 'import ssl, yaml' 2>/dev/null; then
    stage="installing Java 21, Python TLS and YAML"
    if command -v apk >/dev/null 2>&1; then
        # Use community from the same configured Alpine release and mirror.
        community=$(awk '$1 !~ /^#/ && $1 ~ /\/main\/?$/ {sub(/\/main\/?$/, "/community", $1); print $1; exit}' /etc/apk/repositories)
        if [ -n "$community" ]; then
            run_root apk --repository "$community" add --no-cache openjdk21-jre-headless python3 py3-yaml ca-certificates || fail "Alpine package installation failed. Check the error and network connection above."
        else
            run_root apk add --no-cache openjdk21-jre-headless python3 py3-yaml ca-certificates || fail "Alpine package installation failed. Enable the community repository for your Alpine version."
        fi
    elif command -v apt-get >/dev/null 2>&1; then
        run_root apt-get update || fail "Updating the Ubuntu/Debian package index failed."
        run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y openjdk-21-jre-headless python3-yaml ca-certificates || fail "Installing Java 21 failed. Use Ubuntu Noble or a Debian release with OpenJDK 21."
    else
        fail "Automatic setup supports Alpine (apk) and Ubuntu/Debian (apt-get). Select one of these containers, or install Java 21 and Python with TLS and YAML support."
    fi
    select_java
fi
java21_available || fail "Java 21 is required. Check the Java installation output above."
python3 -c 'import ssl, yaml' || fail "Python TLS/YAML is unavailable."

# Never open or downgrade a newer world in the older server profile.
case "$6" in
    2225) version=3.0.6; digest=10822d818c1f2c7d423092a235f3f04bd0eb915b2298b204ed1697d7a0dd9539; data_dir="$HOME/mcipa-server-2225";;
    2259) version=3.0.8; digest=f8cbc33827b05d449b1186f8474fb515a76cf13440a11301cd4134f1ab902da5; data_dir="$HOME/mcipa-server";;
    *) fail "Unsupported Bedrock protocol. Choose a Minecraft version in the MCIPA panel.";;
esac
mkdir -p "$data_dir"
cd "$data_dir"
stage="verifying the server for protocol $6"
# Only start the verified versioned JAR. Preserve any pre-existing unversioned file.
jar="powernukkitx-$version.jar"
python3 - "$version" "$digest" "$jar" <<'PY'
import hashlib, os, pathlib, shutil, sys, tempfile, time, urllib.request
version, digest, name = sys.argv[1:]
target = pathlib.Path(name)
def matches(path):
    if not path.is_file():
        return False
    h = hashlib.sha256()
    with path.open("rb") as src:
        for chunk in iter(lambda: src.read(1048576), b""):
            h.update(chunk)
    return h.hexdigest() == digest
if not matches(target):
    url = f"https://github.com/PowerNukkitX/PowerNukkitX/releases/download/{version}/powernukkitx.jar"
    legacy = pathlib.Path("powernukkitx.jar")
    for attempt in range(3):
        fd, tmp = tempfile.mkstemp(prefix=name + ".", dir=".")
        try:
            with os.fdopen(fd, "wb") as output:
                if matches(legacy):
                    with legacy.open("rb") as source:
                        shutil.copyfileobj(source, output, 1048576)
                else:
                    print(f"Downloading PowerNukkitX {version} ...", flush=True)
                    req = urllib.request.Request(url, headers={"User-Agent": "MCIPA Bedrock host"})
                    with urllib.request.urlopen(req, timeout=45) as source:
                        shutil.copyfileobj(source, output, 1048576)
            if not matches(pathlib.Path(tmp)):
                raise ValueError("PowerNukkitX checksum mismatch")
            os.replace(tmp, target)
            break
        except (OSError, ValueError) as exc:
            if attempt == 2:
                raise SystemExit(f"Cannot prepare PowerNukkitX {version}: {exc}")
            time.sleep(1 + attempt)
        finally:
            try:
                os.unlink(tmp)
            except FileNotFoundError:
                pass
PY
stage="saving server settings"
python3 - "$1" "$2" "$4" "$5" "$7" <<'PY'
import ipaddress, pathlib, shutil, sys, yaml
path = pathlib.Path("pnx.yml")
data = yaml.safe_load(path.read_text()) if path.exists() else {}
if data is None:
    data = {}
if not isinstance(data, dict):
    raise SystemExit("pnx.yml must contain YAML settings. Repair it before retrying.")
for key in ("config", "settings", "gameplay-settings", "network-settings"):
    if data.get(key) is None:
        data[key] = {}
    if not isinstance(data[key], dict):
        raise SystemExit("Invalid settings section in pnx.yml: " + key)
data["config"].setdefault("version", "3.0.2")
data["settings"].update(ip=sys.argv[1], port=int(sys.argv[2]), maxPlayers=int(sys.argv[3]), motd=sys.argv[4], xboxAuth=True)
# NetherNet first contacts TCP, then negotiates a separate fixed UDP media port.
# The guest's emulated NIC address is not reachable by iPhone/LAN clients.
listen_port = int(sys.argv[2])
media_port = listen_port + 1 if listen_port < 65535 else 65534
addr = str(ipaddress.IPv4Address(sys.argv[5]))
network = data["network-settings"]
network["enableQuery"] = False
if network.get("nethernet") is None:
    network["nethernet"] = {}
if not isinstance(network["nethernet"], dict):
    raise SystemExit("Invalid settings section in pnx.yml: network-settings.nethernet")
network["nethernet"].update({"signalingMode": "builtin", "signalingPort": listen_port,
    "udpPort": media_port, "advertise-addresses": [addr], "stun-servers": []})
data["gameplay-settings"].setdefault("gamemode", 0)
data["gameplay-settings"].setdefault("viewDistance", 4)
if path.exists():
    shutil.copy2(path, "pnx.yml.bak")
temporary = path.with_suffix(".yml.tmp")
temporary.write_text(yaml.safe_dump(data, allow_unicode=True, sort_keys=False))
temporary.replace(path)
PY
stage="starting PowerNukkitX $version"
printf 'PowerNukkitX %s | Bedrock protocol %s\n' "$version" "$6"
printf '\nStarting server on %s:%s. Wait for the server-ready message.\n' "$1" "$2"
exec "$JAVA" -Xms128M -Xmx"$3"M -XX:ActiveProcessorCount=2 -jar "$jar" --skip-setup --language eng --accept-license
