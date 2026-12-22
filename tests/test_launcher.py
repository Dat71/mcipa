"""Regression tests for the bootstrap embedded in the actual Start Server action.
Run: python3 tests/test_launcher.py (Python with PyYAML, POSIX sh). Does not start
a licensed game server: only Java execution and HTTP are substituted."""
import hashlib
import os
import pathlib
import subprocess
import sys
import tempfile
import textwrap
import unittest
import yaml

SWIFT = (pathlib.Path(__file__).resolve().parents[1] / "overlay/MCIPAPanel.swift").read_text()
SCRIPT = textwrap.dedent(SWIFT.split('private static let serverScript = #"""\n', 1)[1].split('\n    """#', 1)[0])
VERSIONS = {"2225": ("3.0.6", "10822d818c1f2c7d423092a235f3f04bd0eb915b2298b204ed1697d7a0dd9539"),
            "2259": ("3.0.8", "f8cbc33827b05d449b1186f8474fb515a76cf13440a11301cd4134f1ab902da5")}

class Launcher(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = pathlib.Path(self.tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.script = SCRIPT.replace('/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH', str(self.bin)+':/usr/bin:/bin')
        self.script = self.script.replace('/usr/lib/jvm/java-21-openjdk*/bin/java', str(self.root / "no-override"))
        for version, digest in VERSIONS.values():
            self.assertIn(digest, self.script)
            self.script = self.script.replace(digest, hashlib.sha256(version.encode()).hexdigest())
        self.cmd("java", 'if [ "$1" = "-version" ]; then echo \'openjdk version "21.0.1"\' >&2; exit; fi\nprintf "%s\\n" "$@" > "$HOME/java-args"\npwd > "$HOME/java-dir"')
        for name in ("apk", "apt-get", "curl"):
            self.cmd(name, 'echo "unexpected '+name+'" >&2; exit 77')
        (self.bin / "python3").symlink_to(sys.executable)
        (self.root / "sitecustomize.py").write_text(textwrap.dedent("""
            import io, os, pathlib, urllib.request
            def fetch(req, timeout=None):
                url = req.full_url
                with (pathlib.Path(os.environ["HOME"])/"urls").open("a") as f:
                    print(url, file=f)
                version = url.split("/")[-2]
                return io.BytesIO((version if not os.environ.get("CORRUPT") else "invalid").encode())
            urllib.request.urlopen = fetch
        """))
    def cmd(self,name,body):
        path=self.bin/name
        path.write_text("#!/bin/sh\n"+body+"\n")
        path.chmod(0o755)
    def launch(self, protocol, corrupt=False, port="19222", address="192.168.1.25"):
        env = dict(os.environ, HOME=str(self.root), PYTHONPATH=str(self.root), CORRUPT="1" if corrupt else "")
        return subprocess.run(["/bin/sh","-c",self.script,"mcipa","0.0.0.0",port,"512","4","Sam Demo",protocol,address],env=env,text=True,capture_output=True)
    def test_two_profiles_config_cache_and_legacy_world(self):
        self.assertIn('private var protocolID = "2225"',SWIFT)
        self.assertIn('(protocolID == "2259" ? "2259" : "2225")',SWIFT)
        newer = self.root/"mcipa-server"
        newer.mkdir()
        marker = newer/"worlds-keep.txt"
        marker.write_text("unchanged")
        (newer/"powernukkitx.jar").write_text("unrelated legacy file")
        for proto, (version,_) in VERSIONS.items():
            result=self.launch(proto)
            self.assertEqual(result.returncode,0,result.stderr)
            folder=self.root/("mcipa-server-2225" if proto=="2225" else "mcipa-server")
            self.assertEqual((self.root/"java-dir").read_text().strip(),str(folder))
            self.assertIn("powernukkitx-"+version+".jar",(self.root/"java-args").read_text().splitlines())
            self.assertEqual((folder/("powernukkitx-"+version+".jar")).read_text(),version)
            settings=yaml.safe_load((folder/"pnx.yml").read_text())["settings"]
            self.assertEqual([settings[x] for x in ("ip","port","motd","maxPlayers")],["0.0.0.0",19222,"Sam Demo",4])
            net = yaml.safe_load((folder/"pnx.yml").read_text())["network-settings"]
            self.assertFalse(net["enableQuery"])
            self.assertEqual(net["nethernet"]["signalingPort"],19222)
            self.assertEqual(net["nethernet"]["udpPort"],19223)
            self.assertEqual(net["nethernet"]["advertise-addresses"],["192.168.1.25"])
            self.assertEqual(self.launch(proto,port="65535",address="127.0.0.1").returncode,0)
            net2=yaml.safe_load((folder/"pnx.yml").read_text())["network-settings"]["nethernet"]
            self.assertEqual((net2["signalingPort"],net2["udpPort"],net2["advertise-addresses"]),(65535,65534,["127.0.0.1"]))
            self.assertIn("setForwarding(LinuxPort(.tcp, port)",SWIFT)
            self.assertIn("setForwarding(LinuxPort(.udp, media)",SWIFT)
        self.assertEqual(len((self.root/"urls").read_text().splitlines()),2)
        self.assertEqual((newer/"powernukkitx.jar").read_text(),"unrelated legacy file")
        self.assertEqual(marker.read_text(),"unchanged")
    def test_bad_or_corrupt_profile_does_not_start(self):
        self.assertNotEqual(self.launch("unsupported").returncode,0)
        failed=self.launch("2225",corrupt=True)
        self.assertNotEqual(failed.returncode,0)
        self.assertIn("checksum mismatch",failed.stderr)
        self.assertFalse((self.root/"java-args").exists())
        self.assertFalse((self.root/"mcipa-server-2225"/"powernukkitx-3.0.6.jar").exists())
if __name__=="__main__":
    unittest.main()
