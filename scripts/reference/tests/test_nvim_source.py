"""Tests for Neovim keymap mode aliasing and source attribution."""

from __future__ import annotations

import json
import unittest

from keybindings.nvim_diff import (
    DumpRoots,
    NvimKeymap,
    classify_source,
    exclude_builtin,
    parse_keymap_dump,
    parse_keymap_json,
)
from keybindings.schema import Keybinding, to_record, validate_record

ROOTS = DumpRoots(
    config="/home/u/.config/nvim", plugins="/home/u/.local/share/nvim/lazy"
)


def keymap(
    mode: str = "n",
    lhs: str = "q",
    *,
    map_mode: str | None = None,
    script: str = "",
    lnum: int = 0,
    lazy_plugin: str = "",
) -> NvimKeymap:
    return NvimKeymap(
        mode=mode,
        lhs=lhs,
        rhs=":q<CR>",
        desc="",
        callback=False,
        map_mode=mode if map_mode is None else map_mode,
        script=script,
        lnum=lnum,
        lazy_plugin=lazy_plugin,
    )


class TestParseKeymapDump(unittest.TestCase):
    def test_object_form_carries_roots_and_definition_site(self) -> None:
        text = json.dumps(
            {
                "config_root": ROOTS.config,
                "plugin_root": ROOTS.plugins,
                "maps": [
                    {
                        "mode": "x",
                        "lhs": "S",
                        "rhs": "",
                        "desc": "",
                        "callback": True,
                        "map_mode": "v",
                        "script": f"{ROOTS.config}/lua/base.lua",
                        "lnum": 12,
                        "lazy_plugin": "",
                    }
                ],
            }
        )
        roots, maps = parse_keymap_dump(text)
        self.assertEqual(roots, ROOTS)
        self.assertEqual(maps[0].map_mode, "v")
        self.assertEqual(maps[0].script, f"{ROOTS.config}/lua/base.lua")
        self.assertEqual(maps[0].lnum, 12)

    def test_list_form_has_no_roots_and_defaults_map_mode_to_query_mode(self) -> None:
        text = json.dumps([{"mode": "i", "lhs": "jj", "rhs": "<Esc>"}])
        roots, maps = parse_keymap_dump(text)
        self.assertIsNone(roots)
        self.assertEqual(maps[0].map_mode, "i")
        self.assertEqual(parse_keymap_json(text), maps)


class TestModeAlias(unittest.TestCase):
    def test_map_listed_under_another_queried_mode_is_emitted_once(self) -> None:
        # nvim_get_keymap("x") also returns maps made for "v", and "v" returns "x" maps
        maps = [
            keymap("v", "S", map_mode="v"),
            keymap("x", "S", map_mode="v"),
            keymap("v", "gS", map_mode="x"),
            keymap("x", "gS", map_mode="x"),
        ]
        records = exclude_builtin(maps, [])
        self.assertEqual(
            sorted((r.mode, r.key) for r in records),
            [("v", "S"), ("x", "gS")],
        )

    def test_multi_mode_map_stays_under_each_queried_mode(self) -> None:
        # " " (nvo) and "!" (ic) have no single queried mode of their own
        maps = [keymap("n", "Q", map_mode=" "), keymap("o", "Q", map_mode=" ")]
        self.assertEqual(len(exclude_builtin(maps, [])), 2)


class TestClassifySource(unittest.TestCase):
    def test_config_file_is_custom_with_relative_path_and_line(self) -> None:
        entry = keymap(script=f"{ROOTS.config}/lua/base.lua", lnum=95)
        self.assertEqual(
            classify_source(entry, ROOTS),
            ("custom", ".config/nvim/lua/base.lua:95"),
        )

    def test_plugin_file_is_plugin_named_by_its_directory(self) -> None:
        entry = keymap(
            script=f"{ROOTS.plugins}/nvim-surround/plugin/nvim-surround.lua", lnum=38
        )
        self.assertEqual(classify_source(entry, ROOTS), ("plugin", "nvim-surround"))

    def test_lazy_keys_spec_is_custom_and_names_the_plugin(self) -> None:
        entry = keymap(
            script=f"{ROOTS.plugins}/lazy.nvim/lua/lazy/core/handler/keys.lua",
            lazy_plugin="snacks.nvim",
        )
        self.assertEqual(
            classify_source(entry, ROOTS),
            ("custom", ".config/nvim (keys of snacks.nvim)"),
        )

    def test_config_site_wins_over_lazy_keys_owner(self) -> None:
        # a plugin's config function may replace the stub map its keys spec created
        entry = keymap(
            script=f"{ROOTS.config}/lua/plugins/editor.lua",
            lnum=90,
            lazy_plugin="nvim-hlslens",
        )
        self.assertEqual(
            classify_source(entry, ROOTS),
            ("custom", ".config/nvim/lua/plugins/editor.lua:90"),
        )

    def test_lazy_handler_without_owner_falls_back_to_config(self) -> None:
        entry = keymap(
            script=f"{ROOTS.plugins}/lazy.nvim/lua/lazy/core/handler/keys.lua"
        )
        self.assertEqual(classify_source(entry, ROOTS), ("custom", ".config/nvim"))

    def test_unknown_site_falls_back_to_config(self) -> None:
        self.assertEqual(classify_source(keymap(), ROOTS), ("custom", ".config/nvim"))
        self.assertEqual(
            classify_source(keymap(script="/elsewhere/x.lua"), ROOTS),
            ("custom", ".config/nvim"),
        )

    def test_without_roots_everything_is_attributed_to_config(self) -> None:
        entry = keymap(script=f"{ROOTS.plugins}/nvim-surround/plugin/nvim-surround.lua")
        self.assertEqual(classify_source(entry, None), ("custom", ".config/nvim"))

    def test_exclude_builtin_applies_classification(self) -> None:
        entry = keymap(
            script=f"{ROOTS.plugins}/vim-fugitive/plugin/fugitive.vim", lnum=1
        )
        record = exclude_builtin([entry], [], ROOTS)[0]
        self.assertEqual((record.origin, record.source), ("plugin", "vim-fugitive"))


class TestPluginOrigin(unittest.TestCase):
    def test_schema_accepts_plugin_origin(self) -> None:
        record = to_record(
            Keybinding(
                tool="nvim",
                context="global:all-loaded",
                mode="n",
                key="ys",
                action="<Plug>(nvim-surround-normal)",
                description="",
                source="nvim-surround",
                origin="plugin",
                change="added",
            )
        )
        self.assertEqual(validate_record(record), [])


if __name__ == "__main__":
    unittest.main()
