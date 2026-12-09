"""claude-vanilla（.config/zsh/plugins/claude-vanilla.zsh）の仕様。

本物の claude の代わりに、受け取った引数と環境変数を記録するスタブを PATH に置く。
起動モードごとに、claude へ何が渡るかを検査する。
渡したフラグで Claude Code が実際に何を読み込むかは test_claude_vanilla_e2e.py が検査する。

Usage:
    python3 -m unittest scripts/tests/test_claude_vanilla.py
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
PLUGIN = REPO_ROOT / ".config" / "zsh" / "plugins" / "claude-vanilla.zsh"

STUB = """#!/usr/bin/env python3
import json, os, sys
with open(os.environ["STUB_CLAUDE_OUT"], "w") as f:
    json.dump({"args": sys.argv[1:], "env": dict(os.environ)}, f)
sys.exit(int(os.environ.get("STUB_CLAUDE_EXIT", "0")))
"""

USER_SETTINGS = {
    "model": "opus[1m]",
    "effortLevel": "xhigh",
    "language": "Japanese",
    "env": {"CLAUDE_CODE_EFFORT_LEVEL": "max"},
    "permissions": {"allow": ["Read"], "defaultMode": "auto"},
    "statusLine": {"type": "command", "command": "status"},
    "skillOverrides": {"skill-off": "off"},
    "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "x"}]}]},
    "enabledPlugins": {"codex@openai-codex": True},
    "extraKnownMarketplaces": {"m": {"source": {"source": "github", "repo": "a/b"}}},
    "mcpServers": {"notion": {"url": "https://mcp.notion.com/mcp"}},
    "outputStyle": "Explanatory",
    "agent": "reviewer",
}

# 操作系の好み。モデルへの指示にならないので引き継ぐ側
CARRIED_KEYS = {
    "model",
    "effortLevel",
    "language",
    "env",
    "permissions",
    "statusLine",
    "skillOverrides",
}
# プロンプトや拡張を持ち込む分類（safe mode が無効化する分類）。引き継がない側
DROPPED_KEYS = {
    "hooks",
    "enabledPlugins",
    "extraKnownMarketplaces",
    "mcpServers",
    "outputStyle",
    "agent",
}


@dataclass(frozen=True)
class Launch:
    returncode: int
    args: list[str]
    env: dict[str, str]
    stdout: str
    stderr: str
    called: bool


def option_value(args: list[str], name: str) -> str:
    """`--name value` の value を返す。無ければ AssertionError。"""
    assert name in args, f"{name} not in {args}"
    return args[args.index(name) + 1]


def option_values(args: list[str], name: str) -> list[str]:
    """`--name value` が何度も現れるとき、その value を順に返す。"""
    return [args[i + 1] for i, arg in enumerate(args[:-1]) if arg == name]


@unittest.skipUnless(shutil.which("zsh") and shutil.which("jq"), "needs zsh and jq")
class ClaudeVanillaTestCase(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.home = self.root / "home"
        self.config = self.home / ".claude"
        self.cache = self.root / "cache"
        self.stub_dir = self.root / "stub"
        self.out = self.root / "claude-call.json"
        self.xdg_config = self.root / "xdg-config"
        self.config.mkdir(parents=True)
        self.stub_dir.mkdir()
        stub = self.stub_dir / "claude"
        stub.write_text(STUB)
        stub.chmod(0o755)
        (self.config / "settings.json").write_text(json.dumps(USER_SETTINGS))
        for name in ("skill-a", "skill-off"):
            self.add_skill(name)
        # SKILL.md の無いディレクトリはスキルではない
        (self.config / "skills" / "not-a-skill").mkdir()
        # apm は実体を置くが、手で置いたスキルがシンボリックリンクのこともある
        linked = self.root / "elsewhere" / "skill-linked"
        linked.mkdir(parents=True)
        (linked / "SKILL.md").write_text("---\nname: skill-linked\n---\n")
        (self.config / "skills" / "skill-linked").symlink_to(linked)

    def add_skill(self, name: str) -> Path:
        path = self.config / "skills" / name
        path.mkdir(parents=True)
        (path / "SKILL.md").write_text(f"---\nname: {name}\n---\n")
        return path

    def run_zsh(
        self,
        script: str,
        *args: str,
        exit_code: int = 0,
        inherited: dict[str, str] | None = None,
    ) -> Launch:
        # スタブへの指示は STUB_ で始める。CLAUDE で始めると、親から引き継いだ変数として外される
        env = {
            "HOME": str(self.home),
            "PATH": f"{self.stub_dir}{os.pathsep}{os.environ['PATH']}",
            "XDG_CACHE_HOME": str(self.cache),
            "XDG_CONFIG_HOME": str(self.xdg_config),
            "STUB_CLAUDE_OUT": str(self.out),
            "STUB_CLAUDE_EXIT": str(exit_code),
            **(inherited or {}),
        }
        if self.out.exists():
            self.out.unlink()
        proc = subprocess.run(
            ["zsh", "-f", "-c", f'source "$1"; shift; {script}', "zsh", str(PLUGIN)]
            + list(args),
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        call = json.loads(self.out.read_text()) if self.out.exists() else {}
        return Launch(
            returncode=proc.returncode,
            args=call.get("args", []),
            env=call.get("env", {}),
            stdout=proc.stdout,
            stderr=proc.stderr,
            called=bool(call),
        )

    def launch(
        self, *args: str, exit_code: int = 0, inherited: dict[str, str] | None = None
    ) -> Launch:
        launch = self.run_zsh(
            'claude-vanilla "$@"', *args, exit_code=exit_code, inherited=inherited
        )
        self.assertTrue(self.out.exists(), "claude was not called")
        return launch

    def plugin_dir(self, launch: Launch) -> Path:
        return Path(option_value(launch.args, "--plugin-dir"))

    def carried_settings(self, launch: Launch) -> dict[str, object]:
        settings = json.loads(Path(option_value(launch.args, "--settings")).read_text())
        assert isinstance(settings, dict)
        return settings


class VanillaTest(ClaudeVanillaTestCase):
    """オプション無しは公式の safe mode に任せる。"""

    def test_uses_official_safe_mode(self) -> None:
        self.assertEqual(self.launch().args, ["--safe-mode"])

    def test_passes_other_arguments_through(self) -> None:
        launch = self.launch("--dangerously-skip-permissions", "-c")
        self.assertEqual(
            launch.args, ["--safe-mode", "--dangerously-skip-permissions", "-c"]
        )

    def test_generates_nothing(self) -> None:
        self.launch()
        self.assertFalse((self.cache / "claude-vanilla").exists())

    def test_propagates_exit_status(self) -> None:
        self.assertEqual(self.launch(exit_code=3).returncode, 3)


class SkillsTest(ClaudeVanillaTestCase):
    """--skills は読み込み元を全部外し、~/.claude/skills だけを足す。"""

    def test_loads_no_setting_source(self) -> None:
        launch = self.launch("--skills")
        self.assertEqual(option_value(launch.args, "--setting-sources"), "")
        self.assertIn("--strict-mcp-config", launch.args)
        self.assertNotIn("--safe-mode", launch.args)

    def test_disables_memory_claude_md_and_claude_ai_connectors(self) -> None:
        env = self.launch("--skills").env
        self.assertEqual(env.get("CLAUDE_CODE_DISABLE_AUTO_MEMORY"), "1")
        self.assertEqual(env.get("CLAUDE_CODE_DISABLE_CLAUDE_MDS"), "1")
        self.assertEqual(env.get("ENABLE_CLAUDEAI_MCP_SERVERS"), "false")

    def test_environment_does_not_leak_into_calling_shell(self) -> None:
        launch = self.run_zsh(
            'claude-vanilla --skills; print -r -- "${CLAUDE_CODE_DISABLE_AUTO_MEMORY-unset}"'
        )
        self.assertEqual(launch.stdout.strip(), "unset")

    def test_wraps_user_skills_as_plugin_named_my(self) -> None:
        plugin = self.plugin_dir(self.launch("--skills"))
        manifest = json.loads((plugin / ".claude-plugin" / "plugin.json").read_text())
        self.assertEqual(manifest["name"], "my")
        link = plugin / "skills" / "skill-a"
        self.assertTrue(link.is_symlink())
        self.assertEqual(link.resolve(), (self.config / "skills" / "skill-a").resolve())

    def test_includes_symlinked_skills(self) -> None:
        plugin = self.plugin_dir(self.launch("--skills"))
        self.assertTrue((plugin / "skills" / "skill-linked" / "SKILL.md").is_file())

    def test_excludes_skills_turned_off_and_non_skill_dirs(self) -> None:
        plugin = self.plugin_dir(self.launch("--skills"))
        names = sorted(p.name for p in (plugin / "skills").iterdir())
        self.assertEqual(names, ["skill-a", "skill-linked"])

    def test_follows_changes_to_skills_dir(self) -> None:
        self.launch("--skills")
        shutil.rmtree(self.config / "skills" / "skill-a")
        self.add_skill("skill-new")
        plugin = self.plugin_dir(self.launch("--skills"))
        names = sorted(p.name for p in (plugin / "skills").iterdir())
        self.assertEqual(names, ["skill-linked", "skill-new"])

    def test_carries_operational_preferences_only(self) -> None:
        self.assertEqual(set(USER_SETTINGS), CARRIED_KEYS | DROPPED_KEYS)
        settings = self.carried_settings(self.launch("--skills"))
        self.assertEqual(set(settings), CARRIED_KEYS)
        self.assertEqual(settings["model"], "opus[1m]")

    def test_generated_files_live_in_xdg_cache(self) -> None:
        launch = self.launch("--skills")
        cache = self.cache / "claude-vanilla"
        self.assertTrue(self.plugin_dir(launch).is_relative_to(cache))
        self.assertTrue(
            Path(option_value(launch.args, "--settings")).is_relative_to(cache)
        )

    def test_launches_without_user_settings(self) -> None:
        (self.config / "settings.json").unlink()
        launch = self.launch("--skills")
        self.assertNotIn("--settings", launch.args)
        self.assertEqual(launch.returncode, 0)

    def test_own_options_are_recognized_anywhere(self) -> None:
        launch = self.launch("-c", "--skills", "--dangerously-skip-permissions")
        self.assertNotIn("--skills", launch.args)
        self.assertIn("--plugin-dir", launch.args)
        self.assertEqual(launch.args[-2:], ["-c", "--dangerously-skip-permissions"])

    def test_arguments_after_double_dash_are_passed_verbatim(self) -> None:
        launch = self.launch("-p", "--", "--skills")
        self.assertEqual(launch.args, ["--safe-mode", "-p", "--", "--skills"])


class ProjectTest(ClaudeVanillaTestCase):
    """--project は個人の資産を外し、リポジトリの共有設定だけ読む。"""

    def test_loads_project_scope_only(self) -> None:
        launch = self.launch("--project")
        self.assertEqual(option_value(launch.args, "--setting-sources"), "project")
        self.assertNotIn("--strict-mcp-config", launch.args)
        self.assertNotIn("--plugin-dir", launch.args)
        self.assertNotIn("--safe-mode", launch.args)

    def test_keeps_claude_md_but_drops_memory_and_claude_ai_connectors(self) -> None:
        env = self.launch("--project").env
        self.assertNotIn("CLAUDE_CODE_DISABLE_CLAUDE_MDS", env)
        self.assertEqual(env.get("CLAUDE_CODE_DISABLE_AUTO_MEMORY"), "1")
        self.assertEqual(env.get("ENABLE_CLAUDEAI_MCP_SERVERS"), "false")

    def test_carries_operational_preferences_only(self) -> None:
        settings = self.carried_settings(self.launch("--project"))
        self.assertEqual(set(settings), CARRIED_KEYS)


class ChromeTest(ClaudeVanillaTestCase):
    """Chrome 連携は ~/.claude.json の既定値で有効になり、setting sources では外れない。"""

    def test_disabled_in_modes_without_safe_mode(self) -> None:
        for flag in ("--skills", "--project"):
            with self.subTest(flag=flag):
                self.assertIn("--no-chrome", self.launch(flag).args)

    def test_can_be_reenabled_by_passing_chrome(self) -> None:
        # claude は同じオプションの後勝ちなので、利用者の --chrome が後ろに来ればよい
        args = self.launch("--skills", "--chrome").args
        self.assertLess(args.index("--no-chrome"), args.index("--chrome"))


class CombinedTest(ClaudeVanillaTestCase):
    def test_project_with_skills(self) -> None:
        launch = self.launch("--project", "--skills")
        self.assertEqual(option_value(launch.args, "--setting-sources"), "project")
        self.assertIn("--plugin-dir", launch.args)
        self.assertNotIn("CLAUDE_CODE_DISABLE_CLAUDE_MDS", launch.env)

    def test_option_order_does_not_matter(self) -> None:
        first = self.launch("--skills", "--project").args
        second = self.launch("--project", "--skills").args
        self.assertEqual(first, second)


PREFIXES = ("CLAUDE_T", "ANTHROPIC_T", "OTHER_T")

# 名前の先頭と、利用者の .zshenv での扱い（export しない、同じ値、違う値）の組をすべて並べる
INHERITED = {
    **{f"{p}_ABSENT": "v" for p in PREFIXES},
    **{f"{p}_SAME": "v" for p in PREFIXES},
    **{f"{p}_DIFF": "parent" for p in PREFIXES},
    "CLAUDE_T_LOCAL": "v",
    "CLAUDECODE": "1",
    "CLAUDE_CODE_CHILD_SESSION": "1",
    "MY_CLAUDE_T": "v",
    "claude_t_lower": "v",
}

USER_ZSHENV = """\
export CLAUDE_T_SAME=v ANTHROPIC_T_SAME=v OTHER_T_SAME=v
export CLAUDE_T_DIFF=config ANTHROPIC_T_DIFF=config OTHER_T_DIFF=config
CLAUDE_T_LOCAL=v
"""


def reaches_claude(name: str) -> bool:
    """INHERITED の name が claude に渡るべきか。"""
    if not name.startswith(("CLAUDE", "ANTHROPIC")):
        return True
    return name.endswith("_SAME")


class InheritedEnvTest(ClaudeVanillaTestCase):
    """親のプロセスから引き継いだ CLAUDE と ANTHROPIC の変数は、利用者の設定が同じ値で export するものだけ渡す。

    Claude のアプリや Claude Code のツールから起動すると CLAUDE_CODE_CHILD_SESSION などが渡り、
    そのままでは会話が記録されない。利用者の設定は、新しく起動した zsh が .zshenv から作る環境で判定する。
    """

    MODES: tuple[tuple[str, ...], ...] = ((), ("--skills",), ("--project",))

    def setUp(self) -> None:
        super().setUp()
        (self.home / ".zshenv").write_text(USER_ZSHENV)

    def test_passes_only_what_user_config_exports_with_the_same_value(self) -> None:
        for mode in self.MODES:
            with self.subTest(mode=mode):
                env = self.launch(*mode, inherited=INHERITED).env
                for name, value in INHERITED.items():
                    if reaches_claude(name):
                        self.assertEqual(env.get(name), value, name)
                    else:
                        self.assertNotIn(name, env)

    def test_own_variables_are_set_after_dropping_inherited_ones(self) -> None:
        env = self.launch(
            "--skills", inherited={"CLAUDE_CODE_DISABLE_AUTO_MEMORY": "0"}
        ).env
        self.assertEqual(env.get("CLAUDE_CODE_DISABLE_AUTO_MEMORY"), "1")

    def test_calling_shell_keeps_inherited_variables(self) -> None:
        launch = self.run_zsh(
            'claude-vanilla --skills; print -r -- "${CLAUDE_CODE_CHILD_SESSION-unset}"',
            inherited={"CLAUDE_CODE_CHILD_SESSION": "1"},
        )
        self.assertEqual(launch.stdout.strip(), "1")

    def other_config(self) -> Path:
        other = self.root / "other-config"
        other.mkdir()
        (other / "settings.json").write_text(json.dumps({"model": "inherited"}))
        return other

    def test_settings_ignore_config_dir_inherited_from_parent(self) -> None:
        other = self.other_config()
        launch = self.launch("--skills", inherited={"CLAUDE_CONFIG_DIR": str(other)})
        self.assertNotIn("CLAUDE_CONFIG_DIR", launch.env)
        self.assertEqual(self.carried_settings(launch)["model"], "opus[1m]")

    def test_settings_follow_config_dir_the_user_exports(self) -> None:
        other = self.other_config()
        (self.home / ".zshenv").write_text(f"export CLAUDE_CONFIG_DIR='{other}'\n")
        launch = self.launch("--skills", inherited={"CLAUDE_CONFIG_DIR": str(other)})
        self.assertEqual(launch.env.get("CLAUDE_CONFIG_DIR"), str(other))
        self.assertEqual(self.carried_settings(launch)["model"], "inherited")


PSTACK_TREE = Path("apm_modules/cursor/plugins/harness/pstack/claude-code")
PSTACK_MOD = Path("mods/pstack-assist")


class PstackTest(ClaudeVanillaTestCase):
    """--pstack は ~/.config/claude-pstack の apm が展開した pstack と追加スキルを読む。"""

    def setUp(self) -> None:
        super().setUp()
        self.pstack_root = self.xdg_config / "claude-pstack"
        tree = self.pstack_root / PSTACK_TREE
        (tree / ".claude-plugin").mkdir(parents=True)
        (tree / ".claude-plugin" / "plugin.json").write_text('{"name": "pstack"}')
        deployed = self.pstack_root / ".claude" / "skills"
        # apm は pstack のスキルも .claude/skills へ展開する。追加スキルと混ざって並ぶ
        for name in ("poteto-mode", "tdd"):
            for base in (tree / "skills", deployed):
                (base / name).mkdir(parents=True)
                (base / name / "SKILL.md").write_text(f"---\nname: {name}\n---\n")
        (deployed / "yomiyasu").mkdir()
        (deployed / "yomiyasu" / "SKILL.md").write_text("---\nname: yomiyasu\n---\n")
        (self.pstack_root / "system-prompt.md").write_text("MARKER_PROMPT\n")

    def pstack_launch(self, *args: str) -> Launch:
        return self.launch("--project", "--pstack", *args)

    def test_claude_pstack_is_project_with_pstack_and_chrome(self) -> None:
        expected = self.pstack_launch("--chrome", "-c").args
        actual = self.run_zsh('claude-pstack "$@"', "-c").args
        self.assertEqual(actual, expected)

    def test_claude_pstack_enables_chrome_but_lets_user_turn_it_off(self) -> None:
        # claude は同じオプションの後勝ち
        args = self.run_zsh('claude-pstack "$@"').args
        self.assertLess(args.index("--no-chrome"), args.index("--chrome"))
        args = self.run_zsh('claude-pstack "$@"', "--no-chrome").args
        self.assertEqual(args[-1], "--no-chrome")

    def test_claude_pstack_drops_variables_inherited_from_parent(self) -> None:
        env = self.run_zsh('claude-pstack "$@"', inherited=INHERITED).env
        for name, value in INHERITED.items():
            if name.startswith(("CLAUDE", "ANTHROPIC")):
                self.assertNotIn(name, env)
            else:
                self.assertEqual(env.get(name), value, name)

    def test_loads_repository_settings_but_not_personal_assets(self) -> None:
        launch = self.pstack_launch()
        self.assertEqual(option_value(launch.args, "--setting-sources"), "project")
        self.assertNotIn("CLAUDE_CODE_DISABLE_CLAUDE_MDS", launch.env)
        self.assertEqual(launch.env.get("CLAUDE_CODE_DISABLE_AUTO_MEMORY"), "1")
        self.assertEqual(launch.env.get("ENABLE_CLAUDEAI_MCP_SERVERS"), "false")
        self.assertEqual(set(self.carried_settings(launch)), CARRIED_KEYS)

    def test_loads_pstack_from_apm_tree(self) -> None:
        dirs = option_values(self.pstack_launch().args, "--plugin-dir")
        self.assertIn(str(self.pstack_root / PSTACK_TREE), dirs)

    def test_loads_pstack_assist_mod(self) -> None:
        dirs = option_values(self.pstack_launch().args, "--plugin-dir")
        self.assertIn(str(self.pstack_root / PSTACK_MOD), dirs)

    def test_extra_skills_exclude_pstack_skills(self) -> None:
        dirs = option_values(self.pstack_launch().args, "--plugin-dir")
        known = {
            str(self.pstack_root / PSTACK_TREE),
            str(self.pstack_root / PSTACK_MOD),
        }
        extras = [Path(d) for d in dirs if d not in known]
        self.assertEqual(len(extras), 1)
        manifest = json.loads(
            (extras[0] / ".claude-plugin" / "plugin.json").read_text()
        )
        self.assertEqual(manifest["name"], "my")
        names = sorted(p.name for p in (extras[0] / "skills").iterdir())
        self.assertEqual(names, ["yomiyasu"])
        self.assertTrue(extras[0].is_relative_to(self.cache / "claude-vanilla"))

    def test_appends_system_prompt(self) -> None:
        launch = self.pstack_launch()
        self.assertEqual(
            option_value(launch.args, "--append-system-prompt-file"),
            str(self.pstack_root / "system-prompt.md"),
        )

    def test_passes_other_arguments_after_own_options(self) -> None:
        launch = self.launch("-c", "--pstack", "--project", "--chrome")
        self.assertEqual(launch.args[-2:], ["-c", "--chrome"])
        self.assertNotIn("--pstack", launch.args)

    def test_fails_without_apm_install(self) -> None:
        shutil.rmtree(self.pstack_root / "apm_modules")
        launch = self.run_zsh('claude-pstack "$@"')
        self.assertNotEqual(launch.returncode, 0)
        self.assertFalse(launch.called)
        self.assertIn("apm install", launch.stderr)

    def test_rejects_skills_with_pstack(self) -> None:
        launch = self.run_zsh('claude-vanilla "$@"', "--pstack", "--skills")
        self.assertEqual(launch.returncode, 2)
        self.assertFalse(launch.called)


if __name__ == "__main__":
    unittest.main()
