# Kura's engine: notices

Kura's engine is a build of Wine for macOS (Intel code, run by Rosetta 2 on Apple silicon),
made for Kura, a launcher for Windows visual novels.

- **Wine** is free software, LGPL-2.1-or-later. Its authors are listed in `AUTHORS` and its
  license is in `COPYING.LIB`, both beside this file in each engine.
- **Kura's patches** (`patches/`) are LGPL-2.1-or-later, as Wine. Each says where it came
  from in its header.
- **The build scripts and the workflow** are GPL-3.0-or-later (`COPYING`).
- **The bundled libraries** (FreeType, GnuTLS and its dependencies, SDL2, MoltenVK, the
  Vulkan loader, GStreamer and FFmpeg, wine-mono, wine-gecko) keep their own licenses: LGPL,
  MIT, Apache-2.0, zlib, BSD and others. Their sources are listed in `deps/runtime-sources`
  and attached to every release.

An engine whose base is `cx-*` is built from the Wine source CodeWeavers publishes under the
LGPL. Kura's engine is not affiliated with or endorsed by CodeWeavers or by WineHQ.
"CrossOver" is a trademark of CodeWeavers and "Wine" is a trademark of the Wine project; the
engine uses neither as its name.

**Getting the source.** Every release of this repository carries, beside the engine: the
base's source file exactly as it was fetched (its SHA-256 is in `bases/`), the patches and
scripts that built it, the manifest of what went in, and the bundled libraries' sources. The
same files will stay there for as long as the engine is offered.
