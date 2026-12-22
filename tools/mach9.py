#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Prepare the Apple silicon runtime using the same inputs and inventory as Kura."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import stat
import struct
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parents[1]
BASE = HERE / "bases/mach9-0.4.0"
PIN = dict(line.split("=", 1) for line in BASE.read_text().splitlines()
           if line and not line.startswith("#"))
ID = PIN["id"]
APP = Path("lib/wine/aarch64-unix/wine.app")
PROXY = Path("lib/wine/d3d9/mtld3d/i386-windows/d3d9.dll")
DONOR = Path("lib/wine/d3d9/wined3d/i386-windows/d3d9.dll")
# Only the installer writes these two records. Never trust them as evidence.
RECORDS = {"engine.json", "engine-files.json"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_host(system, machine, version):
    require(system == "Darwin" and machine == PIN["arch"],
            "Run a native arm64 Python on an Apple silicon Mac.")
    major_minor = tuple(map(int, version.split(".")[:2]))
    require(major_minor >= tuple(map(int, PIN["min_macos"].split("."))),
            "This engine requires macOS " + PIN["min_macos"] + " or later.")


def sha(data):
    return hashlib.sha256(data).hexdigest()


def file_hash(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def check_archive(path):
    require(path.stat().st_size == int(PIN["size"]) and file_hash(path) == PIN["sha256"],
            f"Unexpected archive size or SHA-256. Check the cached file at {path}.")


def fetch(folder):
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / PIN["url"].rsplit("/", 1)[1]
    if path.exists():
        check_archive(path)
        return path
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        part = Path(tmp) / "download"
        subprocess.run(["/usr/bin/curl", "-q", "-fsSL", "--retry", "3",
                        "--proto", "=https", "--proto-redir", "=https",
                        "--max-filesize", PIN["size"], "-o", part, PIN["url"]], check=True)
        check_archive(part)
        part.replace(path)
    return path


def versioned_proxy(proxy, donor):
    """Match Kura's 0.4.0-only PE resource repair. Never alter executable sections."""
    require(sha(proxy) == PIN["proxy"] and sha(donor) == PIN["donor"],
            "Unexpected D3D9 modules. Refusing to edit this build.")
    image = bytearray(proxy)
    # The sibling Wine DLL has a single VERSIONINFO resource. Copy its .rsrc
    # block and relocate the single IMAGE_RESOURCE_DATA_ENTRY to the new RVA.
    rva, size = 1_359_872, 948
    resource = bytearray(donor[159_744:160_768])
    struct.pack_into("<I", resource, 72, rva + 88)
    struct.pack_into("<H", image, 126, 6)  # NumberOfSections
    struct.pack_into("<I", image, 200, rva + 4096)  # SizeOfImage
    struct.pack_into("<II", image, 256, rva, size)  # resource directory
    struct.pack_into("<8s8I", image, 568, b".rsrc", size, rva, len(resource),
                     len(image), 0, 0, 0, 0x40000040)
    image.extend(resource)
    require(sha(image) == PIN["prepared"], "D3D9 output checksum mismatch.")
    return image


def inventory(root):
    """Serialize the same sorted UTF-8 records as Kura's store::installed."""
    items = []
    for path in sorted(root.rglob("*"), key=lambda p: p.relative_to(root).as_posix()):
        rel = path.relative_to(root).as_posix()
        mode = path.lstat().st_mode
        if rel in RECORDS:
            require(stat.S_ISREG(mode), f"Unexpected installer record at {rel}")
            continue
        if stat.S_ISLNK(mode):
            item = dict(path=rel, kind="link", target=os.readlink(path))
        elif stat.S_ISDIR(mode):
            item = dict(path=rel, kind="dir")
        elif stat.S_ISREG(mode):
            item = dict(path=rel, kind="file", size=path.stat().st_size,
                        sha256=file_hash(path), exec=bool(mode & 0o111))
        else:
            raise ValueError(f"Unsupported file at {rel}")
        items.append(item)
    return json.dumps(dict(format=1, items=items), separators=(",", ":"),
                      ensure_ascii=False).encode("utf-8")


def verify(root):
    root = root.resolve(strict=True)
    data = inventory(root)
    require(sha(data) == PIN["inventory"],
            f"Runtime differs from the Kura Preview inventory at {root}. "
            "Keep this folder and choose a fresh --work path.")
    app = root / APP
    require((root / "bin/wine").resolve(strict=True) == app / "Contents/MacOS/wine",
            "The Wine executable does not point to the signed loader.")
    requirement = (f'anchor apple generic and identifier "{PIN["loader"]}" '
                   f'and certificate leaf[subject.OU] = "{PIN["team"]}" '
                   'and entitlement["com.apple.developer.cross-architecture-support"] exists')
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "-R=" + requirement, app],
                   check=True)
    print(f"Verified {len(json.loads(data)['items'])} entries and the signed ARM64 loader.")
    return data


def prepare(archive, stage):
    if stage.exists() or stage.is_symlink():
        require(not stage.is_symlink(), "Choose a real staging directory.")
        return verify(stage)
    stage.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=stage.parent) as tmp:
        # Only the hash-checked, fixed upstream release can reach extraction.
        subprocess.run(["/usr/bin/tar", "-xf", archive, "-C", tmp], check=True)
        root = Path(tmp) / "wine"
        proxy = root / PROXY
        proxy.write_bytes(versioned_proxy(proxy.read_bytes(), (root / DONOR).read_bytes()))
        data = verify(root)
        root.rename(stage)
    return data


def smoke(stage, graphics):
    # Both PE architectures must execute real Intel instructions via FEX.
    # Wine's built-in cmd.exe alone can be an ARM64 Windows binary.
    with tempfile.TemporaryDirectory(prefix="kura-wine-") as tmp:
        home = Path(tmp)
        prefix = home / "prefix"
        env = dict(os.environ, HOME=tmp, WINEPREFIX=str(prefix), WINEDEBUG="fixme-all",
                   GST_REGISTRY_1_0=str(home / "gst.bin"),
                   WINEDLLOVERRIDES="mscoree,mshtml,winemenubuilder.exe=d")
        runner = [HERE / "tools/run-mach9.sh", stage]
        for arch, bits in [("i686", 32), ("x86_64", 64)]:
            cc = f"{arch}-w64-mingw32-gcc"
            require(shutil.which(cc), f"Install mingw-w64 for the smoke test ({cc}).")
            subprocess.run([cc, "-O2", "-static", "-Wall", "-Werror",
                            f"-DTEST_BITS={bits}", HERE / "tests/graphics.c",
                            "-o", home / f"test{bits}.exe", "-ld3d9", "-ld3d11", "-lversion"],
                           check=True)
        try:
            subprocess.run(runner + ["wineboot", "-i"], env=env, cwd=tmp,
                           check=True, timeout=180)
            for bits in (32, 64):
                name = f"test{bits}.exe"
                shutil.copyfile(home / name, prefix / "drive_c" / name)
                args = ["--graphics"] if graphics else []
                subprocess.run(runner + ["C:\\" + name] + args, env=env, cwd=tmp,
                               check=True, timeout=90)
                print(f"{bits}-bit Windows probe passed.")
        finally:
            if prefix.is_dir():
                subprocess.run([stage / "bin/wineserver", "-k"], env=env,
                               check=False, timeout=30)
                subprocess.run([stage / "bin/wineserver", "-w"], env=env,
                               check=True, timeout=30)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--work", type=Path, default=HERE / "work")
    parser.add_argument("--id", choices=[ID], default=os.environ.get("KURA_ENGINE_ID", ID))
    parser.add_argument("--verify-root", type=Path, help="check an existing engine read-only")
    parser.add_argument("--smoke", action="store_true", help="test Win32 and Win64 with FEX")
    parser.add_argument("--graphics", action="store_true", help="also initialize D3D9 and D3D11")
    args = parser.parse_args()
    require(args.id == ID, f"This build has the fixed ID {ID}.")
    check_host(platform.system(), platform.machine(), platform.mac_ver()[0])
    if args.verify_root:
        require(not (args.smoke or args.graphics), "Use --verify-root by itself.")
        verify(args.verify_root)
        return

    work = args.work.resolve()
    archive = fetch(work / "dl")
    stage = work / "stage" / ID
    data = prepare(archive, stage)
    if args.smoke or args.graphics:
        smoke(stage, args.graphics)
        verify(stage)
    manifest = {
        "id": ID, "version": PIN["version"], "wine": PIN["wine"],
        "arch": PIN["arch"], "min_macos": PIN["min_macos"],
        "source": PIN["source"], "release": PIN["release"],
        "archive": {"file": archive.name, "url": PIN["url"], "root": "wine", "bin": "bin",
                    "size": int(PIN["size"]), "sha256": PIN["sha256"]},
        "loader": {"identifier": PIN["loader"], "team": PIN["team"]},
        "repair": {"path": str(PROXY), "original": PIN["proxy"],
                   "donor": PIN["donor"], "prepared": PIN["prepared"]},
        "environment": {"WINE_D3D_CONFIG": "renderer=gdi"},
        "inventory": sha(data),
    }
    out = work / "out"
    out.mkdir(exist_ok=True)
    (out / f"{ID}.engine-files.json").write_bytes(data)
    (out / f"{ID}.manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(f"Prepared {stage}\nManifest and file inventory in {out}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"mach9: {error}")
