# kura-engine

This is the Wine engine for [Kura](https://github.com/Dalton-Pike/Kura), the macOS launcher for
Windows visual novels.

The Wine build Kura runs Windows visual novels with on macOS: "Kura's engine (built on
Wine)". This repository holds everything that makes it, and every release
holds an engine with its complete sources.

- **Intel only for now** (x86_64, 32-bit and 64-bit Windows programs in one engine, through
  WoW64). On Apple silicon it runs under Rosetta 2.
- **One script** (`build.sh`) builds any base in `bases/` with its patch series.
- **Never changed after release.** A fix is a new engine id.

## What's here

| Path | What |
|---|---|
| `bases/<base>` | A Wine source to build: where it's fetched, its SHA-256, the Wine version, the engine id it builds by default |
| `patches/<base>/series` | Kura's patches for that base, in the order they're applied |
| `patches/<base>/NNNN-<area>-<what>.patch` | One change each: a header (class, source, license, why), then the diff |
| `deps/runtime` | The Mac libraries bundled beside Wine, pinned by SHA-256 (for now taken from Gcenx's wine-devel 11.23 build) |
| `deps/gstreamer-devel` | GStreamer's official development package, for its headers only |
| `deps/runtime-sources` | Where each bundled library's source is, and `deps/fetch-runtime-sources.sh` to gather them |
| `build.sh` | Fetch, check, unpack, patch, configure, build, install, bundle, check, pack |
| `tools/build-moltenvk.sh` | Builds the MoltenVK in CodeWeavers' published CrossOver source (Apache-2.0) with the Command Line Tools, as an alternative to the runtime's |
| `tools/moltenvk/` | That build's stand-in for the GLSL converter MoltenVK's runtime never calls |
| `.github/workflows/build.yml` | Builds a base on GitHub's Intel Mac runner and publishes a release |
| `NOTICE.md`, `COPYING`, `COPYING.LIB` | Notices and licenses |

## The bases

| Base | Wine | What it is |
|---|---|---|
| `upstream-11.23` | 11.23 | WineHQ's development release. Its series carries the fixes Kura needs that upstream doesn't have, starting with the Rosetta 2 far-jump workaround (WineHQ bug 60034) |
| `cx-26.3.0` | 11.0 | The Wine source CodeWeavers publishes with CrossOver 26.3.0 (Wine 11.0 plus their changes, the far-jump workaround among them). Its series only takes their product's names out of what the engine shows |

Which base Kura ships is decided by a test: every visual novel in the owner's library,
started three times on each.

## Patch classes

Each patch's header names one: `port` (someone else's fix), `fix` (ours, could go upstream),
`workaround` (ours to keep), `original` (a Kura feature, such as 0005's silent audio for test
runs), `names` (a name clean-up), `debug` (never applied by the series).

`test-patches/` holds test-only patches: never named in a `series`, never in a release.
`silent-audio-always.TEST-ONLY.patch` makes 0005's silent audio unconditional for Kura's test
runs (a guard can check the file's SHA-256, but can't read a Wine process's environment).

## Building

On a Mac (Apple silicon or Intel), with Xcode's command-line tools and Homebrew's
`llvm lld bison flex gettext freetype gnutls sdl2`:

```sh
./build.sh upstream-11.23 --work /path/without/spaces --smoke
```

Make can't build in a path with spaces: give `--work` (and run `build.sh`) through links
without any.

Other options:

- `--id <id>`: the engine id (default: the base's). It may not name CrossOver or CodeWeavers.
- `--series <file>`: a different patch list for the base (to test a patch set).
- `--keep-build`: reuse the unpacked tree and build folder. A changed series is applied by
  reverse-applying the patches past the last common one, then applying the new ones.
- `--stage-only`: stop after the engine folder (`<work>/stage/<id>`), no archive.
- `--runtime-from <wine-devel tarball folder>`, `--configure-only`, `--jobs <n>`.

The engine lands in `<work>/out/<id>.tar.xz` with its `.sha256` and `<id>.manifest.json`:
the base and its hash, each patch and its hash, the runtime's and the tools' versions, and the
archive's size and hash. Inside the archive, `<id>/Contents/Resources/wine/bin/wine` starts it.

What `build.sh` checks on the way:

- the base and every download are exactly the files pinned (SHA-256);
- every patch applies as written (no fuzz); the first that doesn't stops the build;
- the Windows side is built with clang: the 32-bit `dsound.dll` must hold SSE code (with
  mingw-gcc, 32-bit math is x87, which Rosetta runs many times slower);
- configure found FreeType, GnuTLS, SDL2, Vulkan (MoltenVK), GStreamer and FFmpeg;
- the engine holds `share/vulkan/icd.d/MoltenVK_icd.json` and its `library_path` resolves
  inside the engine (without it the Vulkan loader finds no driver, and every d3d10/11 game is
  left on OpenGL);
- nothing built shows CodeWeavers' product names or sends people to their support.

## MoltenVK

The runtime's MoltenVK (1.4.0) reports no geometry shaders, pipeline statistics queries or
cull distances, so wined3d's Vulkan renderer stops at feature level 9_3. CodeWeavers' MoltenVK
1.2.10 fork reports all three. `tools/build-moltenvk.sh --work <work>` builds it from the pinned
CrossOver source (with Vulkan-Headers and cereal pinned by SHA-256) into
`<work>/stage/moltenvk-<base>/libMoltenVK.dylib`; it isn't part of an engine yet.

## On GitHub

`build.yml` runs on the `macos-15-intel` runner when started by hand or by a tag
`<engine id>` (for example `wine-11.23-kura1`). It installs the build tools on the runner,
runs `build.sh --smoke --sources`, and publishes a release with: the engine archive, its
`.sha256`, the manifest, the base's source file as fetched, this repository's scripts and
patches, and the bundled libraries' sources. **CI never signs Kura's engine list**: the
owner's Mac checks the release, adds the entry to the signed list in the
[Kura repository](https://github.com/Dalton-Pike/Kura) and signs it.

## Adding a fix

1. Name the failure (Kura's `--why-start` and the bottle's log).
2. Engine or setup? A missing runtime, font, codec or setting belongs in Kura's bottle setup
   (in the [Kura repository](https://github.com/Dalton-Pike/Kura)), not here.
3. Look before writing: WineHQ's bugs, the CodeWeavers source's changes, wine-staging,
   GE-Proton.
4. Add `patches/<base>/NNNN-<area>-<what>.patch` with its header, and its name to `series`.
5. Build, then run every game three times. No game may get worse.

## Moving to a new base

Add `bases/<new>`, copy the series, and build: the first patch that no longer applies stops
it. Fix it, or move it to `patches/<base>/superseded/` when the base already has it.

## Licenses

See `NOTICE.md`. Wine and the patches: LGPL-2.1-or-later (`COPYING.LIB`). The scripts and
the workflow: GPL-3.0-or-later (`COPYING`). Kura's engine is not affiliated with or endorsed
by CodeWeavers or by WineHQ.
