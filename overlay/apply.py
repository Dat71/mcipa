from pathlib import Path
import shutil, sys

root = Path(sys.argv[1])
overlay = Path(__file__).resolve().parent
def replace(path, old, new):
    p = root / path
    s = p.read_text()
    if old not in s:
        raise RuntimeError(f"Upstream anchor missing in {path}: {old}")
    p.write_text(s.replace(old, new, 1))

shutil.copyfile(overlay / "MCIPAPanel.swift", root / "Swipterm/MCIPAPanel.swift")
replace("Swipterm/SwiptermApp.swift",
        "TerminalContainerView(sessionManager: sessionManager, showSettings: $showSettings)",
        """VStack(spacing: 0) {
                        if system.state == .running {
                            MCIPAPanel(services: services)
                        }
                        TerminalContainerView(sessionManager: sessionManager, showSettings: $showSettings)
                    }""")
replace("Swipterm/Terminal/TerminalSession.swift",
        "    func close() {",
        """    func mcipaSend(_ command: String) {
        relay.sendInput(Data(command.utf8))
    }

    func close() {""")
p = root / "Swipterm.xcodeproj/project.pbxproj"
s = p.read_text().replace("INFOPLIST_KEY_CFBundleDisplayName = Swipterm;", "INFOPLIST_KEY_CFBundleDisplayName = MCIPA;").replace("PRODUCT_BUNDLE_IDENTIFIER = io.nekohasekai.swipterm;", "PRODUCT_BUNDLE_IDENTIFIER = io.dat71.mcipa;")
p.write_text(s)
# Retain upstream legal notice and change the visible permission purpose.
p = root / "Swipterm/Info.plist"
s = p.read_text().replace("Linux programs in Swipterm can access your location, including in the background.", "MCIPA uses optional background location to keep the Linux server running when you switch apps.").replace("Linux programs in Swipterm can access your precise location when you request high accuracy.", "Linux programs may access precise location only when requested.")
p.write_text(s)

# Compatibility with the GitHub-hosted Xcode SDK: retain existing legacy drag/drop.
p = root / "Swipterm/Terminal/ReorderableSessionStack.swift"
s = p.read_text()
start = s.index("            if #available(iOS 27.0, *) {")
end = s.index("            } else if #available(iOS 16, *) {", start)
s = s[:start] + "            if #available(iOS 16, *) {" + s[end + len("            } else if #available(iOS 16, *) {"):]
p.write_text(s)
replace("Swipterm/Terminal/TerminalContainerView.swift",
        """        if #available(iOS 27.1, *) {
            content.toolbarVerticalBehavior(.disabled)
        } else {
            content
        }""",
        "        content")

# Work around Swift 6.3.3 EarlyPerfInliner crash in ModalContinuation.deinit.
# Scope to the app Release target, leaving SwiftPM packages and emulator optimized.
p = root / "Swipterm.xcodeproj/project.pbxproj"
s = p.read_text()
anchor = "5D0000000000000000000604 /* Release */ = {"
start = s.index(anchor)
end = s.index("name = Release;", start)
block = s[start:end]
assert "PRODUCT_NAME = Swipterm;" in block and "SWIFT_OPTIMIZATION_LEVEL" not in block
block = block.replace("PRODUCT_NAME = Swipterm;", 'PRODUCT_NAME = Swipterm;\n\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";\n\t\t\t\tSWIFT_COMPILATION_MODE = singlefile;')
s = s[:start] + block + s[end:]
p.write_text(s)
