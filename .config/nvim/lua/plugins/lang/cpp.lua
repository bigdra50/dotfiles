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

local STYLE_FILES = { ".clang-format", "_clang-format" }

--- .clang-format に書いてある、続きの行と初期化子の並びの字下げの幅。書いていなければ LLVM と同じ 4
---@param lines string[]
---@return integer continuation, integer initializer
local function widths(lines)
  local found, applies = {}, true
  for _, line in ipairs(lines) do
    local key, value = line:match("^(%w+):%s*['\"]?([%w-]+)")
    if line:find("^%-%-%-") then
      applies = true -- 次の言語の設定が始まる
    elseif key == "Language" then
      applies = value == "Cpp" or value == "C"
    elseif key and applies then
      found[key] = value
    end
  end
  local default = found.BasedOnStyle == "Mozilla" and 2 or 4 -- ほかの組み込みの書式は、どれも 4
  return tonumber(found.ContinuationIndentWidth) or default,
    tonumber(found.ConstructorInitializerIndentWidth) or default
end

--- clang-format と同じ字下げ。.clang-format の無い場所でも、Enter で続きの行がそろう。
--- Treesitter の字下げは、書きかけの呼び出しで構文木が壊れると、引数の行が浅くなる
---@param buf integer
---@return string
local function cinoptions(buf)
  local file = require("config.format").find_up(buf, STYLE_FILES)
  local ok, lines = pcall(vim.fn.readfile, file or "")
  local continuation, initializer = widths(ok and lines or {})
  return table.concat({
    "g0,N-s,:0,l1", -- アクセス指定子、namespace の中身、case、case の { }
    ("+%d,p%d,W%d"):format(continuation, initializer, continuation), -- 式の続き、関数の宣言の次の行の初期化子、( で終わる行の次
    "(0,m1,j1", -- ( の中、) だけの行、ラムダ
    "L0", -- 既定では std: まで打つと、goto のラベルとして行頭へ動く
  }, ",")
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

-- ReSharper C++ の一覧にあるもののうち、標準の C++ で使うもの
---@type table<string, PostfixTemplate>
local POSTFIX = {
  ["if"] = { "if (<expr>) {\n\t$0\n}", statement = true },
  ["else"] = { "if (!<operand>) {\n\t$0\n}", statement = true },
  ["while"] = { "while (<expr>) {\n\t$0\n}", statement = true },
  ["do"] = { "do {\n\t$0\n} while (<expr>);", statement = true },
  switch = { "switch (<expr>) {\n\t$0\n}", statement = true },
  foreach = { "for (${1:auto &&}${2:item} : <expr>) {\n\t$0\n}", statement = true },
  var = { "auto ${1:value} = <expr>;$0", statement = true },
  ["return"] = { "return <expr>;$0", statement = true },
  co_return = { "co_return <expr>;$0", statement = true },
  co_yield = { "co_yield <expr>;$0", statement = true },
  co_await = { "co_await <operand>$0" },
  static_cast = { "static_cast<${1:T}>(<expr>)$0" },
  dynamic_cast = { "dynamic_cast<${1:T}>(<expr>)$0" },
  const_cast = { "const_cast<${1:T}>(<expr>)$0" },
  reinterpret_cast = { "reinterpret_cast<${1:T}>(<expr>)$0" },
  forward = { "std::forward<${1:T}>(<expr>)$0" },
  beg = { "<operand>.begin(), <operand>.end()$0" },
  cbeg = { "<operand>.cbegin(), <operand>.cend()$0" },
  new = { "new <expr>($1)$0", type = true },
  make_unique = { "std::make_unique<<expr>>($1)$0", type = true },
  make_shared = { "std::make_shared<<expr>>($1)$0", type = true },
}

---@param names string[]
---@return Postfix
local function postfix(names)
  local templates = {}
  for _, name in ipairs(names) do
    templates[name] = assert(POSTFIX[name])
  end
  return {
    member = "field_expression",
    types = { "identifier", "qualified_identifier", "template_function" },
    templates = templates,
  }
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
    c = STYLE_FILES,
    cpp = STYLE_FILES,
    cmake = { ".gersemirc" },
  },
  on_type = { c = true, cpp = true },
  cinoptions = { c = cinoptions, cpp = cinoptions },
  postfix = {
    c = postfix({ "if", "else", "while", "do", "switch", "return" }),
    cpp = postfix(vim.tbl_keys(POSTFIX)),
  },
}
