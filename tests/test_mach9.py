# SPDX-License-Identifier: GPL-3.0-or-later
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from tools import mach9


class NativeEngineTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="engine tests ")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def test_host_floor(self):
        for version in ("26.4", "26.10.1", "28.0"):
            mach9.check_host("Darwin", "arm64", version)
        for system, arch, version in (("Darwin", "arm64", "26.3.9"),
                                      ("Darwin", "x86_64", "26.4"),
                                      ("Linux", "arm64", "28.0")):
            with self.subTest(arch=arch, version=version), self.assertRaises(ValueError):
                mach9.check_host(system, arch, version)

    def test_cached_archive_must_match_size_and_hash(self):
        path = self.root / "test.tar.xz"
        with patch.dict(mach9.PIN, url="https://example.org/test.tar.xz",
                        size="2", sha256=mach9.sha(b"ok")), patch("subprocess.run") as run:
            for bad in (b"o", b"ox"):
                path.write_bytes(bad)
                with self.assertRaisesRegex(ValueError, "SHA-256"):
                    mach9.fetch(self.root)
            path.write_bytes(b"ok")
            self.assertEqual(mach9.fetch(self.root), path)
            run.assert_not_called()

    def test_wrong_proxy_or_donor_stops_before_repair(self):
        with patch.dict(mach9.PIN, proxy=mach9.sha(b"p"), donor=mach9.sha(b"d")):
            for pair in ((b"x", b"d"), (b"p", b"x")):
                with self.assertRaisesRegex(ValueError, "Unexpected D3D9"):
                    mach9.versioned_proxy(*pair)

    def test_inventory_matches_store_format(self):
        (self.root / "engine.json").write_text("ignored")
        (self.root / "engine-files.json").write_text("ignored")
        (self.root / "z").mkdir()
        (self.root / "link").symlink_to("z")
        file = self.root / "z/文"
        file.write_bytes(b"abc")
        file.chmod(0o755)
        expected = ('{"format":1,"items":[{"path":"link","kind":"link","target":"z"},'
                    '{"path":"z","kind":"dir"},{"path":"z/文","kind":"file","size":3,'
                    '"sha256":"' + mach9.sha(b"abc") + '","exec":true}]}').encode()
        self.assertEqual(mach9.inventory(self.root), expected)
        file.chmod(0o644)
        self.assertFalse(json.loads(mach9.inventory(self.root))["items"][-1]["exec"])

    def test_installer_metadata_cannot_hide_a_link(self):
        (self.root / "engine.json").symlink_to("missing")
        with self.assertRaisesRegex(ValueError, "installer record"):
            mach9.inventory(self.root)

    def test_changed_stage_is_preserved(self):
        stage = self.root / mach9.ID
        stage.mkdir()
        marker = stage / "user-file"
        marker.write_text("keep")
        with self.assertRaisesRegex(ValueError, "inventory"):
            mach9.prepare(self.root / "unused", stage)
        self.assertEqual(marker.read_text(), "keep")

    def test_launch_requires_explicit_prefix(self):
        for prefix in ("", "relative", "/"):
            result = subprocess.run([mach9.HERE / "tools/run-mach9.sh", self.root, "wineboot"],
                                    env={"WINEPREFIX": prefix}, capture_output=True)
            self.assertEqual(result.returncode, 2)
            self.assertIn(b"WINEPREFIX", result.stderr)

    def test_wrapper_with_spaces_and_inherited_intel_settings(self):
        (self.root / "bin").mkdir()
        fex = self.root / "lib/wine/aarch64-unix/libwow64fex.so"
        fex.parent.mkdir(parents=True)
        fex.touch()
        (self.root / "bin/wineserver").symlink_to("/usr/bin/true")
        wine = self.root / "bin/wine"
        wine.write_text('#!/bin/bash\nprintf "%s\\n" "$WINEPREFIX" "$WINESERVER" '
                        '"$WINE_D3D_CONFIG" "$WINE_COMPATDB" "$WINEARCH" "$@"\n')
        wine.chmod(0o755)
        prefix = str(self.root / "a bottle")
        result = subprocess.check_output(
            [mach9.HERE / "tools/run-mach9.sh", self.root, "a file.exe", "/q"],
            env=dict(os.environ, WINEPREFIX=prefix, WINEARCH="win32",
                     WINE_COMPATDB="old", WINE_D3D_CONFIG="renderer=vulkan"), text=True)
        self.assertEqual(result.splitlines(), [prefix, str(self.root.resolve() / "bin/wineserver"),
                                               "renderer=gdi", "", "", "a file.exe", "/q"])

    def test_intel_build_cannot_overwrite_native_engine(self):
        result = subprocess.run([mach9.HERE / "build.sh", "upstream-11.23", "--id", mach9.ID,
                                 "--work", self.root], capture_output=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(b"reserved Apple silicon", result.stderr)
        self.assertEqual(list(self.root.iterdir()), [])
