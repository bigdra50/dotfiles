local PYTHON = vim.fn.has("win32") == 1 and ".venv/Scripts/python.exe" or ".venv/bin/python"

--- uv が作る .venv の Python。uv のワークスペースでは、開いたパッケージより上の階層にある
---@param dir string
---@return string?
local function venv_python(dir)
  local root = vim.fs.root(dir, function(name, path)
    return name == ".venv" and vim.uv.fs_stat(vim.fs.joinpath(path, PYTHON)) ~= nil
  end)
  return root and vim.fs.joinpath(root, PYTHON)
end

---@type Lang
return {
  servers = {
    pyright = {
      ft = { "python" },
      exe = { "node", "pyright-langserver" },
      config = {
        -- pyright は .venv を自分では探さない。渡さないと、入れたパッケージの import がすべてエラーになる
        before_init = function(_, config)
          local python = config.root_dir and venv_python(config.root_dir)
          if python then
            config.settings = vim.tbl_deep_extend("force", config.settings, { python = { pythonPath = python } })
          end
        end,
      },
    },
    ruff = { ft = { "python" }, exe = "ruff" },
  },
  tools = { "pyright", "ruff" },
  formatters = { python = { "ruff_format", "ruff_organize_imports" } },
  save = { python = true },
}
