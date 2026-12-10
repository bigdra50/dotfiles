"""Pure parsers and diff logic for Neovim keymap JSON dumps."""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import PurePosixPath
from typing import Any

from keybindings.schema import Keybinding

# Modes nvim_dump.lua queries. A map whose own mode is one of these but differs
# from the queried mode is the same map seen through another query.
QUERIED_MODES: frozenset[str] = frozenset({"n", "v", "i", "x", "o", "t", "c"})

CONFIG_SOURCE = ".config/nvim"
LAZY_NVIM = "lazy.nvim"


@dataclass(frozen=True)
class DumpRoots:
    config: str
    plugins: str


@dataclass(frozen=True)
class NvimKeymap:
    """One map as nvim_get_keymap(mode) listed it.

    map_mode is the map's own mode (" " for nvo, "!" for ic), which differs from
    mode when another query lists it. script is "" and lnum 0 when unknown.
    """

    mode: str
    lhs: str
    rhs: str
    desc: str
    callback: bool
    map_mode: str = ""
    script: str = ""
    lnum: int = 0
    lazy_plugin: str = ""


def _to_keymap(entry: dict[str, Any]) -> NvimKeymap:
    mode = str(entry["mode"])
    return NvimKeymap(
        mode=mode,
        lhs=str(entry["lhs"]),
        rhs=str(entry.get("rhs", "")),
        desc=str(entry.get("desc", "")),
        callback=bool(entry.get("callback", False)),
        map_mode=str(entry.get("map_mode", mode)),
        script=str(entry.get("script", "")),
        lnum=int(entry.get("lnum", 0)),
        lazy_plugin=str(entry.get("lazy_plugin", "")),
    )


def parse_keymap_dump(text: str) -> tuple[DumpRoots | None, list[NvimKeymap]]:
    """Parse a dump: an object with roots and maps, or a bare list of maps."""
    raw = json.loads(text)
    if isinstance(raw, list):
        return None, [_to_keymap(entry) for entry in raw]
    roots = DumpRoots(config=str(raw["config_root"]), plugins=str(raw["plugin_root"]))
    # vim.json.encode writes an empty Lua table as {}, so an empty map list is falsy here
    return roots, [_to_keymap(entry) for entry in raw.get("maps") or []]


def parse_keymap_json(text: str) -> list[NvimKeymap]:
    return parse_keymap_dump(text)[1]


def is_mode_alias(entry: NvimKeymap) -> bool:
    return entry.map_mode in QUERIED_MODES and entry.map_mode != entry.mode


def _relative_to(path: str, root: str) -> PurePosixPath | None:
    candidate = PurePosixPath(path)
    if root and candidate.is_relative_to(root):
        return candidate.relative_to(root)
    return None


def classify_source(entry: NvimKeymap, roots: DumpRoots | None) -> tuple[str, str]:
    """Return (origin, source) for where the map was defined.

    Maps from the config tree and from lazy.nvim keys specs are "custom"; maps a
    plugin sets on its own are "plugin". Unknown sites fall back to the config.
    A config file site is preferred to a keys spec owner, since it names the line.
    """
    in_config = _relative_to(entry.script, roots.config) if roots else None
    if in_config is not None:
        return "custom", f"{CONFIG_SOURCE}/{in_config}:{entry.lnum}"
    if entry.lazy_plugin:
        return "custom", f"{CONFIG_SOURCE} (keys of {entry.lazy_plugin})"
    if roots is None or not entry.script:
        return "custom", CONFIG_SOURCE
    in_plugins = _relative_to(entry.script, roots.plugins)
    if in_plugins is not None and in_plugins.parts and in_plugins.parts[0] != LAZY_NVIM:
        return "plugin", in_plugins.parts[0]
    return "custom", CONFIG_SOURCE


def normalize_lhs(lhs: str) -> str:
    if lhs.startswith(" "):
        return f"<leader>{lhs[1:]}"
    return lhs


def is_plug_mapping(entry: NvimKeymap) -> bool:
    return entry.lhs.startswith("<Plug>")


def resolve_action(entry: NvimKeymap) -> str:
    if entry.rhs:
        return entry.rhs
    if entry.callback:
        return "(lua callback)"
    return "(no-op)"


def _identity(entry: NvimKeymap) -> tuple[str, str]:
    return (entry.mode, entry.lhs)


def exclude_builtin(
    config_maps: list[NvimKeymap],
    clean_maps: list[NvimKeymap],
    roots: DumpRoots | None = None,
) -> list[Keybinding]:
    clean_index: dict[tuple[str, str], NvimKeymap] = {}
    for entry in clean_maps:
        clean_index[_identity(entry)] = entry

    results: list[Keybinding] = []

    for entry in config_maps:
        if is_plug_mapping(entry) or is_mode_alias(entry):
            continue

        identity = _identity(entry)
        clean_entry = clean_index.get(identity)

        if clean_entry is not None and clean_entry.rhs == entry.rhs:
            continue

        change = "added" if clean_entry is None else "overridden"
        origin, source = classify_source(entry, roots)

        results.append(
            Keybinding(
                tool="nvim",
                context="global:all-loaded",
                mode=entry.mode,
                key=normalize_lhs(entry.lhs),
                action=resolve_action(entry),
                description=entry.desc,
                source=source,
                origin=origin,
                change=change,
            )
        )

    return results
