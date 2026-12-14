-- C、C++、CMake
-- clangd の名前は変えない。C++ の一部のプロジェクトを受け持つ別リポジトリのプラグインが、この名前で探して外す
local function setup_dap(dap)
  dap.adapters.codelldb = dap.adapters.codelldb
    or { type = "server", port = "${port}", executable = { command = "codelldb", args = { "--port", "${port}" } } }
  local launch = {
    name = "codelldb: launch executable",
    type = "codelldb",
    request = "launch",
    program = function()
      return vim.fn.input({ prompt = "Executable: ", default = vim.fn.getcwd() .. "/", completion = "file" })
    end,
    cwd = "${workspaceFolder}",
    stopOnEntry = false,
  }
  dap.configurations.cpp = dap.configurations.cpp or { launch }
  dap.configurations.c = dap.configurations.c or dap.configurations.cpp
end

--- lspconfig の LspClangdSwitchSourceHeader は使わない。設定での名前が clangd のサーバーにしか付かない
---@param bufnr integer
---@param client vim.lsp.Client
local function switch_source_header(bufnr, client)
  local params = vim.lsp.util.make_text_document_params(bufnr)
  client:request("textDocument/switchSourceHeader", params, function(_, uri)
    if uri and uri ~= "" then
      vim.lsp.util.show_document({ uri = uri }, client.offset_encoding, { focus = true })
    else
      vim.notify("No matching header or source", vim.log.levels.INFO)
    end
  end, bufnr)
end

---@type Lang
return {
  dap = setup_dap,
  servers = {
    clangd = {
      ft = { "c", "cpp", "objc", "objcpp", "cuda" },
      exe = "clangd",
      keys = function(bufnr, client)
        vim.keymap.set("n", "<leader>ch", function()
          switch_source_header(bufnr, client)
        end, { buffer = bufnr, desc = "Switch between header and source" })
      end,
    },
    neocmake = { ft = { "cmake" }, exe = "neocmakelsp" },
  },
  tools = vim.list_extend(
    { "neocmakelsp", "gersemi" },
    -- macOS は Xcode、Linux はディストリビューションの clangd を使う
    vim.fn.has("win32") == 1 and { "clangd" } or {}
  ),
  formatters = {
    -- C と C++ は clangd が .clang-format に従って整形する
    cmake = { "gersemi" },
  },
  save = {
    c = { ".clang-format", "_clang-format" },
    cpp = { ".clang-format", "_clang-format" },
    cmake = { ".gersemirc" },
  },
  on_type = { c = true, cpp = true },
}
