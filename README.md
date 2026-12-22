# Kura Engine

[![Apple silicon checks](https://github.com/Dalton-Pike/kura-engine/actions/workflows/native.yml/badge.svg?branch=main)](https://github.com/Dalton-Pike/kura-engine/actions/workflows/native.yml)

Wine runtimes for [Kura](https://github.com/Dalton-Pike/Kura), a launcher for Windows visual novels. This repository prepares the Apple silicon runtime used by Kura Preview and builds two Intel Wine variants from source.

**Playing a visual novel?** On an Apple silicon Mac running macOS 26.4 or later, open **Settings → Engines** in Kura Preview and install **Mach9**. Use a fresh bottle for a standalone Windows game. Existing bottles keep their original engine. Steam games on Mac still use CrossOver through Kura.

**Building or checking an engine?** Choose the base by the Mac code it runs.

| Base | Engine ID | Wine | On Apple silicon |
| --- | --- | --- | --- |
| [Mach9 0.4.0](bases/mach9-0.4.0) | `mach9-0.4.0-arm64` | 11.21 | Native ARM64 Wine with FEX, no Rosetta dependency |
| [WineHQ 11.23](bases/upstream-11.23) | `wine-11.23-kura1` | 11.23 | Intel Wine via Rosetta |
| [CodeWeavers Wine source](bases/cx-26.3.0) | `wine-11.0-kura3` | 11.0 | Intel Wine via Rosetta |

## Apple silicon

The Mac side of Wine runs directly on Apple silicon. A Windows executable still contains instructions for the CPU it was built for. [FEX](https://github.com/athei/mach9/blob/v0.4.0/docs/internals.md#fex) translates the game’s x86 or x86-64 instructions. Graphics follow separate paths.

| Game feature | Implementation |
| --- | --- |
| Direct3D 9 | mtld3d draws through Metal. Kura supplies the file version that some 32-bit games check on startup. |
| Direct3D 10 and 11 | DXMT draws through Metal. |
| Older DirectDraw movie surfaces | Wine uses `renderer=gdi` to avoid a crash in the OpenGL path. The Metal bridges stay active. |

The native engine is a preview. A game can reach the title screen and still have trouble decoding a movie, rendering a scene or playing audio. Check the affected scene before moving saves. Future macOS updates need their own verification.

### Prepare a runtime

Use an Apple silicon Mac with macOS 26.4 or later, Xcode Command Line Tools and a native ARM64 Python 3.9 or later. Allow about 132 MB for the download and up to 3 GiB for the runtime.

```sh
git clone https://github.com/Dalton-Pike/kura-engine.git
cd kura-engine
./build.sh mach9-0.4.0
```

[The preparation script](tools/mach9.py) downloads the [signed portable Wine archive from Mach9](https://github.com/athei/mach9/releases/tag/v0.4.0). It verifies the size and SHA-256 before unpacking. It then copies the version resource from the matching Wine DLL into the 32-bit mtld3d proxy. The inputs and output have separate checksums.

Kura preserves Mach9’s signed loader and embedded provisioning profile. The script checks the loader’s signature, signing team, identifier and cross-architecture entitlement. It compares the whole prepared runtime with the inventory from [Kura Preview](https://github.com/Dalton-Pike/Kura/tree/505e3fe822975b024c1fbb5ea35ba3ae1a1e75c0). This path uses the published Mach9 binary. See [Mach9’s build instructions](https://github.com/athei/mach9/blob/v0.4.0/docs/building.md) for compilation and signing.

| Under `work/` | Contents |
| --- | --- |
| `dl/` | Original verified upstream download |
| `stage/mach9-0.4.0-arm64/` | Ready-to-run engine with `bin/wine` and `bin/wineserver` |
| `out/mach9-0.4.0-arm64.manifest.json` | Archive, source, loader, version repair and inventory identifiers |
| `out/mach9-0.4.0-arm64.engine-files.json` | Sorted list of 4,103 entries, including file hashes, executable bits and link targets |

Choose another directory with `--work "/path/to/work"`. A matching stage can be reused. If a file has changed, the script stops and leaves the existing directory in place. Keep the original and retry in a fresh work directory.

### Check an installed engine

This command reads the installed runtime without launching Wine or modifying bottles. It calculates the inventory independently and ignores Kura’s own two installer records.

```sh
./build.sh mach9-0.4.0 --verify-root \
  "$HOME/Library/Application Support/Kura Preview/Engines/mach9-0.4.0-arm64"
```

### Test Windows execution and graphics

```sh
brew install mingw-w64
./build.sh mach9-0.4.0 --graphics
```

The script runs [two compiled Windows programs](tests/graphics.c) in a temporary bottle. One targets 32-bit x86 and the other targets 64-bit x86. Both check the DirectDraw setting and load D3D9. The 32-bit probe checks the DLL version resource. With `--graphics` both must find a D3D9 adapter and create a D3D11 hardware device at feature level 11.0 or above. Use `--smoke` to skip device creation. Neither test measures frame rate or movie playback.

To run a program manually, choose a dedicated, absolute bottle path. The [wrapper](tools/run-mach9.sh) requires an explicit `WINEPREFIX` and selects the staged Wine server.

```sh
export WINEPREFIX="$PWD/work/example-prefix"
engine="$PWD/work/stage/mach9-0.4.0-arm64"
./tools/run-mach9.sh "$engine" wineboot -i
./tools/run-mach9.sh "$engine" cmd /c ver
```

## Build Intel Wine from source

Install Xcode Command Line Tools and the build dependencies. Use paths without spaces for the checkout and work directory because the Wine makefiles require it. On Apple silicon the Intel smoke test also requires Rosetta.

```sh
brew install llvm lld bison flex gettext freetype gnutls sdl2 xz
export BISON="$(brew --prefix bison)/bin/bison"
./build.sh upstream-11.23 --work /tmp/kura-winehq --smoke --sources
./build.sh cx-26.3.0 --work /tmp/kura-cx --smoke --sources
```

The [WineHQ series](patches/upstream-11.23/series) covers the Rosetta far-jump workaround, rendering, audio and window updates. The [CodeWeavers series](patches/cx-26.3.0/series) starts with the Wine source published for CrossOver 26.3.0 and adjusts naming, audio and Windows user handling. Both builds support 32-bit and 64-bit Windows programs through WoW64.

[build.sh](build.sh) checks pinned downloads, applies patches without fuzz, builds the Windows modules with Clang and checks dependencies, 32-bit audio code and the Vulkan driver path. It writes `out/<id>.tar.xz`, the archive checksum and a build manifest under the work directory. Inside the archive the Wine executable is `<id>/Contents/Resources/wine/bin/wine`.

| Option | Purpose |
| --- | --- |
| `--id <id>`, `--series <file>` | Use a fresh Intel engine ID or test another patch set |
| `--keep-build`, `--jobs <n>` | Reuse the tree or adjust parallelism |
| `--configure-only`, `--stage-only` | Stop after configuration or before packaging |
| `--runtime-from <folder>` | Use an unpacked copy of the [runtime](deps/runtime) |
| `--moltenvk <dylib>` | Bundle a replacement built with [build-moltenvk.sh](tools/build-moltenvk.sh) |
| `--smoke`, `--sources` | Check Windows startup or gather release sources |

## Releases and contributions

- [Apple silicon verification](.github/workflows/native.yml) runs on pull requests and pushes to `main`. The `mach9-0.4.0-arm64` tag publishes the preparation kit, manifest, inventory and checksums. The signed runtime comes directly from Mach9. Physical GPU checks run separately.
- [Intel builds](.github/workflows/build.yml) run manually or on a `wine-*-kura*` tag. Binary releases include the corresponding sources and [runtime library sources](deps/runtime-sources).
- An engine ID identifies immutable output. Give changed engine contents a new ID. Kura maintains its signed engine catalog separately.
- Read [Contributing](CONTRIBUTING.md) and the [No Claude policy and training opt-out](NO-CLAUDE.md) before submitting changes.

The scripts and workflows use [GPL-3.0-or-later](COPYING). Wine and the Wine patches use [LGPL-2.1-or-later](COPYING.LIB). See [notices and third-party licenses](NOTICE.md).
