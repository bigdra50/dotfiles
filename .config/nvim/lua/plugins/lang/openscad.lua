-- openscad-lsp は Mason では入れない。入れ方: cargo install openscad-lsp
---@type Lang
return {
  servers = {
    openscad_lsp = { ft = { "openscad" }, exe = "openscad-lsp" },
  },
  save = { openscad = true },
}
