"""Exercise the macOS path helpers without requiring SDL or game data."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


HUB = Path(__file__).resolve().parents[3] / "cmake/switch/hub"


@unittest.skipUnless(sys.platform == "darwin", "requires the macOS SDK")
class MacOSBundlePathsTest(unittest.TestCase):
    def test_bundle_resources_and_writable_data_root(self):
        with tempfile.TemporaryDirectory() as directory:
            workspace = Path(directory).resolve()
            contents = workspace / "AliceHub thử nghiệm.app/Contents"
            executable = contents / "MacOS/probe"
            executable.parent.mkdir(parents=True)
            asset = contents / "Resources/alicehub/fonts/Chữ Việt.txt"
            asset.parent.mkdir(parents=True)
            asset.write_text("asset fixture", encoding="utf-8")
            source = workspace / "probe.c"
            source.write_text(
                r'''
#include <stdio.h>
#include "platform.h"

int main(void)
{
    char path[HUB_PATH_SIZE];
    if (!hub_asset_path(path, "fonts/Chữ Việt.txt"))
        return 1;
    puts(path);
    puts(hub_root());
    return 0;
}
''',
                encoding="utf-8",
            )
            subprocess.run(
                ["xcrun", "clang", "-std=c11", "-DALICEHUB_LINUX", "-I", str(HUB),
                 str(source), str(HUB / "platform_linux.c"), "-o", str(executable)],
                check=True,
            )
            symlink = workspace / "probe-link"
            symlink.symlink_to(executable)
            home = workspace / "Home Việt"
            override = workspace / "Thư viện riêng"
            env = {"PATH": os.defpath, "HOME": str(home)}
            scenarios = (
                ({}, home / "Library/Application Support/AliceHub"),
                ({"ALICEHUB_ROOT": str(override)}, override),
                ({"ALICEHUB_DATA_DIR": str(override)}, override),
            )
            for overrides, expected_root in scenarios:
                with self.subTest(overrides=overrides):
                    output = subprocess.check_output(
                        [symlink], cwd=workspace, env={**env, **overrides},
                        text=True, encoding="utf-8",
                    ).splitlines()
                    self.assertTrue(Path(output[0]).samefile(asset))
                    self.assertEqual(Path(output[1]), expected_root)
                    self.assertTrue(expected_root.is_dir())
