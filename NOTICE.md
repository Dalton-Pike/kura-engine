# Kura Engine notices

Kura Engine prepares Wine runtimes for the Kura visual novel launcher. Each component retains its own license.

- The build scripts, workflows and standalone verification tools and tests are [GPL-3.0-or-later](COPYING).
- Wine and Kura’s Wine patches are [LGPL-2.1-or-later](COPYING.LIB). Patch headers identify their authors and sources.
- The [contribution policy and training opt-out](NO-CLAUDE.md) leave these licenses unchanged.

## Apple silicon

The native release includes Kura’s preparation scripts and verification records. The scripts download the signed [Mach9 v0.4.0 portable Wine archive](https://github.com/athei/mach9/releases/tag/v0.4.0) from its publisher. Kura preserves the loader, signing identity and embedded provisioning profile. The local repair copies the version resource from the accompanying 32-bit Wine D3D9 library into the 32-bit mtld3d proxy.

See the [Mach9 source used for this release](https://github.com/athei/mach9/tree/cc71942acedec93aa48c98fcdba73ddf0f383399), its [build documentation](https://github.com/athei/mach9/blob/v0.4.0/docs/building.md) and the notices in the downloaded tree. Wine, FEX, mtld3d, DXMT and other components retain their respective licenses. The Kura release assets contain no copy of the Mach9 runtime.

## Intel

Kura builds Intel engines from WineHQ releases or the LGPL Wine source published by CodeWeavers. Installed Intel builds include Wine’s `AUTHORS` and `COPYING.LIB` in `share/wine/`. Bundled libraries including FreeType, GnuTLS, SDL2, MoltenVK, the Vulkan loader, GStreamer, FFmpeg, wine-mono and wine-gecko retain their own licenses.

Intel binary releases include the original source archive, Kura’s scripts and patches, the build manifest and the bundled libraries’ sources listed in `deps/runtime-sources`. These sources remain available for as long as the corresponding engine is offered.

CrossOver is a trademark of CodeWeavers. Wine is a trademark of the Wine project. Kura Engine is independent of CodeWeavers and WineHQ. Neither organization endorses it.
