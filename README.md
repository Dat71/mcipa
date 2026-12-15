# MCIPA (experimental)
Unofficial Bedrock host for iOS, based on the GPL-3.0-or-later Linux application at https://github.com/swipt-automation/Swipterm/tree/bf2cbe1f34ac318cd84d72fb3ef45552f42b7a13. No affiliation with upstream or Minecraft/Mojang. Upstream copyright and notices apply. The overlay is GPL-3.0-or-later. The corresponding source is the pinned upstream tree plus this repository's overlay and workflow. PowerNukkitX is downloaded separately from its official release.

## Install and test
- Actions builds an unsigned IPA, then publishes the individual file to Releases (no outer ZIP). Sign with your usual sideload tool.
- First launch: choose Ubuntu Noble ARM64, preferably root for apt, finish Linux provisioning.
- In the MCIPA panel enter name, guest bind IP, UDP port, heap and player count. Read the PowerNukkitX license before accepting.
- Start Server opens a dedicated console and installs Java 21 and PowerNukkitX 3.0.8 if missing. This needs internet and storage. Wait for actual server-ready logs, not just console activation.
- Forward UDP if auto-forwarding does not work. Test Minecraft using 127.0.0.1 and configured port; for LAN use iPhone Wi-Fi IP if host forwarding is available.
- Background mode uses upstream optional location permission; it cannot guarantee that iOS will not suspend or kill the app, particularly while Minecraft uses RAM. Don't swipe it away. Stop from the panel or type stop in the server console.
- This is an untested prototype. Xcode and dependency compatibility, PowerNukkitX Java execution inside emulation, YAML configuration, network forwarding and background operation all require testing. The server is not Mojang's official BDS, and game protocol compatibility depends on PNX version.
