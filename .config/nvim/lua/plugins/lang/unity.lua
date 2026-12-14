-- Unity のアセットとシェーダー。C# は cs.lua
vim.filetype.add({
  extension = {
    asmdef = "json",
    asmref = "json",
    cginc = "hlsl",
    compute = "hlsl",
    uxml = "xml",
    uss = "uss",
    tss = "uss",
    -- 本体は .shader をすべて Godot のものとして扱う。Godot のプロジェクトの外では ShaderLab にする
    shader = function(path)
      return vim.fs.root(path, "project.godot") and "gdshader" or "shaderlab"
    end,
  },
})
-- ShaderLab のパーサーは無い。中身の大半を占める HLSL のパーサーで色を付ける
vim.treesitter.language.register("hlsl", "shaderlab")
vim.treesitter.language.register("css", "uss")

---@type Lang
return {
  servers = {
    -- Unity Package Manager の manifest.json。npx の起動が重いので、ほかの JSON では起動しない
    upm_lsp = {
      ft = { "json" },
      exe = "npx",
      config = {
        cmd = { "npx", "--yes", "github:bigdra50/upm-lsp", "--stdio" },
        root_dir = function(bufnr, on_dir)
          local file = vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr))
          local root = file:match("^(.*)/Packages/manifest%.json$")
          if root then
            on_dir(root)
          end
        end,
      },
    },
  },
}
