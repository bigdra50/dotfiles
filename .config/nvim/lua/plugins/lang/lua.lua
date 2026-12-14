---@type Lang
return {
  servers = {
    lua_ls = {
      ft = { "lua" },
      exe = "lua-language-server",
      config = {
        on_init = function(client)
          -- .luarc.json があるプロジェクトは、その設定に任せる
          local root = client.workspace_folders and client.workspace_folders[1].name
          if root and (vim.uv.fs_stat(root .. "/.luarc.json") or vim.uv.fs_stat(root .. "/.luarc.jsonc")) then
            return
          end
          -- vim.* の型は、Neovim の設定とプラグインを開いたときだけ読む
          local file = vim.api.nvim_buf_get_name(0)
          if file:find("nvim", 1, true) or (root and vim.uv.fs_stat(root .. "/lua")) then
            client.settings = vim.tbl_deep_extend("force", client.settings, {
              Lua = {
                runtime = { version = "LuaJIT", path = { "lua/?.lua", "lua/?/init.lua" } },
                workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME } },
              },
            })
          end
        end,
      },
    },
  },
  tools = { "lua-language-server", "stylua" },
  formatters = { lua = { "stylua" } },
  save = { lua = true },
}
