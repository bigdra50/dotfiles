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

---@type Lang
return {
  dap = setup_dap,
  servers = {
    clangd = { ft = { "c", "cpp", "objc", "objcpp", "cuda" }, exe = "clangd" },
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
}
