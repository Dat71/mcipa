# MCIPA (experimental)
Unofficial Bedrock host for iOS, based on the GPL-3.0-or-later Linux application at https://github.com/swipt-automation/Swipterm/tree/bf2cbe1f34ac318cd84d72fb3ef45552f42b7a13. No affiliation with upstream or Minecraft/Mojang. Upstream copyright and notices apply. The overlay is GPL-3.0-or-later. The corresponding source is the pinned upstream tree plus this repository's overlay and workflow. PowerNukkitX is downloaded separately from its official release.

## Install and test
- Actions builds an unsigned IPA, then publishes the individual file to Releases (no outer ZIP). Sign with your usual sideload tool.
- First launch: finish provisioning Alpine Linux or Ubuntu Noble ARM64. Package installation uses root, sudo or doas in the Linux container.
- In the MCIPA panel enter name, guest bind IP, UDP port, heap and player count. Read the PowerNukkitX license before accepting.
- Start Server selects apk on Alpine or apt-get on Ubuntu/Debian to install Java 21, Python YAML and curl. It downloads PowerNukkitX 3.0.8 if missing. This needs internet and storage. Installation failures stop setup and remain visible in Console. Wait for actual server-ready logs before joining.
- Forward UDP if auto-forwarding does not work. Use 127.0.0.1 and the configured port on the same iPhone. For another device on the same Wi-Fi, select Wi-Fi + this iPhone and use the displayed iPhone Wi-Fi address. Allow Local Network access in iOS. The address is assigned by the network. A manually invented IP cannot route players to this phone.
- Background mode uses upstream optional location permission; it cannot guarantee that iOS will not suspend or kill the app, particularly while Minecraft uses RAM. Don't swipe it away. Stop from the panel or type stop in the server console.
- This is an untested prototype. Xcode and dependency compatibility, PowerNukkitX Java execution inside emulation, YAML configuration, network forwarding and background operation all require testing. The server is not Mojang's official BDS, and game protocol compatibility depends on PNX version.
