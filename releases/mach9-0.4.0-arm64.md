Kura Preview’s Apple silicon engine uses **Wine 11.21 and FEX** to run 32-bit and 64-bit Windows programs without Rosetta. It requires an Apple silicon Mac running macOS 26.4 or later.

**For players**, open **Settings → Engines** in Kura Preview, install **Mach9** and choose a fresh bottle for a standalone game. Your current bottles keep their existing engines.

**For developers**, download `kura-engine-mach9-0.4.0-arm64.tar.gz` and `SHA256SUMS`. With Command Line Tools and a native ARM64 Python 3.9 or later, run the following from the download folder.

```sh
grep 'kura-engine-mach9-0.4.0-arm64.tar.gz$' SHA256SUMS | shasum -a 256 -c -
tar -xzf kura-engine-mach9-0.4.0-arm64.tar.gz
cd kura-engine-mach9-0.4.0-arm64
./build.sh mach9-0.4.0
```

The kit downloads the [signed Mach9 0.4.0 portable archive](https://github.com/athei/mach9/releases/tag/v0.4.0) from its publisher, verifies it and repairs the 32-bit Direct3D 9 version resource. It checks the original loader signature and all 4,103 prepared entries. The two JSON files record the inputs and expected engine contents.

On a Mac with MinGW-w64 installed, run `./build.sh mach9-0.4.0 --graphics` to check both Windows architectures, Direct3D 9 adapter discovery and Direct3D 11 hardware device creation. Game compatibility and movie playback still vary by title.

[Setup and testing](https://github.com/Dalton-Pike/kura-engine/blob/mach9-0.4.0-arm64/README.md) · [Licenses](https://github.com/Dalton-Pike/kura-engine/blob/mach9-0.4.0-arm64/NOTICE.md) · [Contribution policy](https://github.com/Dalton-Pike/kura-engine/blob/mach9-0.4.0-arm64/NO-CLAUDE.md)
