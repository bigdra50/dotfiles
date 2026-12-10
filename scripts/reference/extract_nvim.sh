#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CONFIG_DUMP="$(mktemp)"
CLEAN_DUMP="$(mktemp)"
trap 'rm -f "${CONFIG_DUMP}" "${CLEAN_DUMP}"' EXIT

# nvim stdout goes to stderr: on a cold cache, lazy.nvim and nvim-treesitter
# print install progress to stdout, which would corrupt this script's JSON
# output. The keymap dump itself is written to KB_DUMP_PATH, not stdout.
# -V1 makes Nvim record the script and line of maps set from Lua, which the
# dump uses to tell config maps from plugin defaults; its messages go to /dev/null.
KB_DUMP_PATH="${CONFIG_DUMP}" nvim --headless -V1/dev/null \
    '+Lazy! load all' \
    "+luafile ${SCRIPT_DIR}/nvim_dump.lua" \
    '+qall!' 1>&2

KB_DUMP_PATH="${CLEAN_DUMP}" nvim --clean --headless \
    "+luafile ${SCRIPT_DIR}/nvim_dump.lua" \
    '+qall!' 1>&2

python3 "${SCRIPT_DIR}/extract_nvim.py" \
    --config-json "${CONFIG_DUMP}" \
    --clean-json "${CLEAN_DUMP}"
