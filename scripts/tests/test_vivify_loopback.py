""".config/vivify/loopback.cjs が、待ち受けを localhost だけにすることの仕様。

Usage:
    python3 -m unittest scripts/tests/test_vivify_loopback.py
"""

from __future__ import annotations

import ipaddress
import shutil
import subprocess
import unittest
from pathlib import Path

PRELOAD = Path(__file__).resolve().parents[2] / ".config" / "vivify" / "loopback.cjs"


def listen(args: str, *, preload: bool = True) -> subprocess.CompletedProcess[str]:
    """server.listen(args, callback) を呼び、待ち受けたアドレスを標準出力へ出す。"""
    script = (
        "const s = require('node:http').createServer();"
        f"s.listen({args}, () => {{ console.log(s.address().address); s.close(); }});"
    )
    require = ["--require", str(PRELOAD)] if preload else []
    return subprocess.run(
        ["node", *require, "-e", script],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )


@unittest.skipUnless(shutil.which("node"), "node が無い")
class LoopbackTest(unittest.TestCase):
    def test_default_listens_on_all_interfaces(self) -> None:
        """前提の確認。node の既定が変われば、loopback.cjs は要らない。"""
        address = ipaddress.ip_address(listen("0", preload=False).stdout.strip())
        self.assertTrue(address.is_unspecified)

    def test_listens_on_loopback(self) -> None:
        address = ipaddress.ip_address(listen("0").stdout.strip())
        self.assertTrue(address.is_loopback)

    def test_host_in_options_is_rejected(self) -> None:
        """Vivify が呼び方を変えたときは、公開せずに起動を失敗させる。"""
        result = listen("{ port: 0, host: '0.0.0.0' }")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
