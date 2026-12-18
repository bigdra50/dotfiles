""".claude/hooks/ja-reply-stop.py（Stop hook）が書き直しを求める条件の仕様。

Usage:
    python3 -m unittest scripts/tests/test_ja_reply_stop_hook.py
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOK = REPO_ROOT / ".claude" / "hooks" / "ja-reply-stop.py"

JA = "柱の位置を実測の値で決めます。値が届いたら URDF を書き出してテストを流します。"
EN = "I checked the existing URDFs and fitted the recorded poses to the pillar model."


def user(text: str) -> dict[str, Any]:
    return {"type": "user", "message": {"role": "user", "content": text}}


def assistant(text: str) -> dict[str, Any]:
    return {
        "type": "assistant",
        "message": {"role": "assistant", "content": [{"type": "text", "text": text}]},
    }


class JaReplyStopHookTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def transcript(self, entries: list[dict[str, Any]]) -> str:
        path = self.root / "session.jsonl"
        path.write_text(
            "".join(json.dumps(e, ensure_ascii=False) + "\n" for e in entries),
            encoding="utf-8",
        )
        return str(path)

    def run_hook(
        self, payload: dict[str, Any] | str
    ) -> subprocess.CompletedProcess[str]:
        env = {k: v for k, v in os.environ.items() if k != "CLAUDE_JA_REPLY_DISABLE"}
        return subprocess.run(
            [sys.executable, str(HOOK)],
            input=payload if isinstance(payload, str) else json.dumps(payload),
            capture_output=True,
            text=True,
            env=env,
            check=False,
            timeout=10,
        )

    def assert_blocks(self, proc: subprocess.CompletedProcess[str]) -> None:
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(json.loads(proc.stdout)["decision"], "block")

    def assert_passes(self, proc: subprocess.CompletedProcess[str]) -> None:
        self.assertEqual(proc.returncode, 0)
        self.assertEqual(proc.stdout, "")

    def test_blocks_english_final_reply_not_yet_in_transcript(self) -> None:
        # 記録には途中の日本語の経過報告しか無く、最後の英語の返答は入力にだけある
        path = self.transcript([user("柱の位置を調べて"), assistant(JA)])
        self.assert_blocks(
            self.run_hook({"transcript_path": path, "last_assistant_message": EN})
        )

    def test_blocks_english_final_reply_without_transcript(self) -> None:
        self.assert_blocks(self.run_hook({"last_assistant_message": EN}))

    def test_blocks_english_progress_note_in_transcript(self) -> None:
        path = self.transcript([user("柱の位置を調べて"), assistant(EN), assistant(JA)])
        self.assert_blocks(
            self.run_hook({"transcript_path": path, "last_assistant_message": JA})
        )

    def test_passes_japanese_turn(self) -> None:
        path = self.transcript([user("柱の位置を調べて"), assistant(JA)])
        self.assert_passes(
            self.run_hook({"transcript_path": path, "last_assistant_message": JA})
        )

    def test_ignores_english_before_last_user_prompt(self) -> None:
        path = self.transcript(
            [user("前の依頼"), assistant(EN), user("日本語で"), assistant(JA)]
        )
        self.assert_passes(
            self.run_hook({"transcript_path": path, "last_assistant_message": JA})
        )

    def test_passes_when_stop_hook_active(self) -> None:
        self.assert_passes(
            self.run_hook({"stop_hook_active": True, "last_assistant_message": EN})
        )

    def test_passes_short_english_reply(self) -> None:
        self.assert_passes(self.run_hook({"last_assistant_message": "Done."}))

    def test_passes_broken_input(self) -> None:
        self.assert_passes(self.run_hook("not json"))


if __name__ == "__main__":
    unittest.main()
