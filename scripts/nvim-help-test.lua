-- <leader>? が出す説明（lua/config/help.lua）と <leader>fk の性質を確かめる。実行: nvim -l scripts/nvim-help-test.lua
--
-- 性質
--   H1 <leader>? は、今のバッファについて組み立てた説明を小窓に出す。もう一度押すか q で閉じ、元の窓へ戻る。説明のバッファは残らない
--   H2 出るキーは、今のバッファで登録されていて、同じ desc を持つ。desc を持つキーは、Neovim の既定と <Plug> を除いて、
--      キーかまとまりの名前のどちらかで出る。バッファだけのキーには buffer が付く
--   H3 出る例は、共用の表（lua/config/examples）の要素で、filetype が今のバッファと同じ。今の filetype の例を持つ性質はすべて出る。
--      例は、性質ごとに表の順で先頭から 3 件まで。変わらない前後の行と、共通の字下げは省く
--   H4 表示に、テスト用の記法（<MENU>、<IDLE>、<WAIT>、<lt>、␤）と制御文字は出ない
--   H5 言語サーバー、filetype、.clang-format、ひな形の表が無くても、エラーを出さずに、その節を省く
--   H6 開いても、プラグインを新しく読み込まず、言語サーバーを起動しない
--   H7 表示は、バッファの今の状態から読む。保存時の整形は config.format の判定と、字下げの幅は cinoptions と、
--      言語サーバーは起動中のものと、ひな形は言語ごとの表と一致する
--   H8 <leader>? と <leader>fk は desc を持ち、<leader>fk は Snacks のキーの一覧を開く
--
-- 前提: プラグインと、cpp、c_sharp、lua のパーサーは導入済み
local MAX_EXAMPLES = 3
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))
local config = vim.fn.stdpath("config")
local TABLES = {
  pairs = dofile(config .. "/lua/config/examples/pairs.lua"),
  postfix = dofile(config .. "/lua/config/examples/postfix.lua"),
}
-- ament_clang_format の幅
local STYLE = { "BasedOnStyle: Google", "ConstructorInitializerIndentWidth: 0", "ContinuationIndentWidth: 2" }

local chan = vim.fn.jobstart(
  { vim.v.progpath, "--embed", "-n", "-i", "NONE", "--cmd", "let g:auto_session_enabled = v:false" },
  {
    rpc = true,
    cwd = tmp,
    env = {
      XDG_STATE_HOME = tmp .. "/state",
      MISE_STATE_DIR = vim.env.MISE_STATE_DIR or (vim.env.XDG_STATE_HOME or vim.fn.expand("~/.local/state")) .. "/mise",
    },
  }
)
local function req(...)
  return vim.rpcrequest(chan, ...)
end
local function lua(code, ...)
  return req("nvim_exec_lua", code, { ... })
end

local passed, failed = 0, 0
local function check(name, got, want)
  if vim.deep_equal(got, want) then
    passed = passed + 1
  else
    failed = failed + 1
    io.write(("FAIL %s\n  want %s\n  got  %s\n"):format(name, vim.inspect(want), vim.inspect(got)))
  end
end

assert(lua("return vim.fn.stdpath('config')") == config, "examples come from another config")
lua([[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end } -- ツールを入れ始めないようにする
  package.loaded["config.csharpier"] = { warm = function() end, formatter = {} } -- 整形のプロセスを常駐させない
  vim.lsp.enable = function() end -- 本物の言語サーバーは使わない
]])
req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500) -- VeryLazy の後まで

local files = {
  styled = tmp .. "/styled/src/a.cpp",
  plain = tmp .. "/plain/b.cpp",
  lua = tmp .. "/plain/c.lua",
  cs = tmp .. "/plain/d.cs",
}
vim.fn.mkdir(tmp .. "/styled/src", "p")
vim.fn.mkdir(tmp .. "/plain", "p")
vim.fn.writefile(STYLE, tmp .. "/styled/.clang-format")
vim.fn.writefile({ "int main() {", "  return 0;", "}" }, files.styled)
vim.fn.writefile({ "int main() {}" }, files.plain)
vim.fn.writefile({ "local a = 1" }, files.lua)
vim.fn.writefile({ "class A {}" }, files.cs)

--- path を開く。server があれば、その名前の模擬サーバーを付ける。path が無ければ、名前の無い空のバッファ
local function open(path, server)
  lua(
    [[
    local path, server = ...
    for _, client in ipairs(vim.lsp.get_clients()) do
      client:stop(true)
    end
    if path == "" then
      vim.cmd("enew!")
    else
      vim.cmd.edit(path)
    end
    if server ~= "" then
      vim.lsp.start({
        name = server,
        cmd = function(dispatchers)
          return {
            request = function(method, _, callback)
              local capabilities = {
                documentFormattingProvider = true,
                documentOnTypeFormattingProvider = { firstTriggerCharacter = "\n", moreTriggerCharacter = { "}" } },
              }
              callback(nil, method == "initialize" and { capabilities = capabilities } or nil)
              return true, 1
            end,
            notify = function() return true end,
            is_closing = function() return false end,
            terminate = function() dispatchers.on_exit(0, 15) end,
          }
        end,
      })
    end
  ]],
    path or "",
    server or ""
  )
  vim.wait(3000, function()
    return lua("return #vim.lsp.get_clients({ bufnr = 0 })") == (server and 1 or 0)
  end, 20)
  if path then
    -- 字下げの設定は、Treesitter の開始と一緒に、少し遅れて入る（config/treesitter.lua）。
    -- 新しいバッファは前のバッファの indentexpr を引き継ぐので、色付けが始まったかで待つ
    vim.wait(3000, function()
      return lua("return vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil")
    end, 20)
  end
  vim.wait(100)
end

local function facts()
  return lua("return require('config.help').collect(0)")
end
local function render(f)
  return lua("return require('config.help').render(...)", f)
end

-- テストの記法を、表示の形にする
local function shown_keys(keys)
  local out = keys:gsub("<MENU>", ""):gsub("<IDLE>", ""):gsub("<WAIT>", ""):gsub("<lt>", "<")
  return (out:gsub("\r", "<CR>"):gsub("\b", "<BS>"))
end
local POSTFIX_FT = { ["a.cpp"] = "cpp", ["a.c"] = "c", ["a.cs"] = "cs", ["a.lua"] = "lua" }

--- 表の例の、filetype、打つ前、打つキー、打った後
local function parts(file, kind, case)
  if kind == "typed" then
    return case[1], case[2], case[3], case[4]
  elseif kind == "completed" then
    return case.ft or "cpp", case[2], case[3] .. case[4], case[5]
  elseif kind == "styled" then
    return case[3], case[4], case[5], case[6]
  elseif kind == "expanded" then
    return POSTFIX_FT[case[2]], case[3], case[4], case[5]
  end
  return POSTFIX_FT[case[2]], case[3], "", nil
end

local function trimmed_lines(text)
  return vim.tbl_map(vim.trim, vim.split(text, "␤", { plain = true }))
end

--- 表から、ft の例を持つ性質と、その例の位置（表の順）
local function expected(file, ft)
  local rules = {}
  for _, rule in ipairs(TABLES[file].rules) do
    local found = {}
    for _, kind in ipairs({ "typed", "completed", "styled", "expanded", "offered" }) do
      for index, case in ipairs(rule[kind] or {}) do
        if parts(file, kind, case) == ft then
          table.insert(found, kind .. index)
        end
      end
    end
    if #found > 0 then
      table.insert(rules, { id = rule[1], first = vim.list_slice(found, 1, MAX_EXAMPLES), total = #found })
    end
  end
  return rules
end

local function rule_of(file, id)
  for _, rule in ipairs(TABLES[file].rules) do
    if rule[1] == id then
      return rule
    end
  end
  error("no rule " .. id)
end

--- H3 と H4。f の例が表と合うか
local function check_examples(label, f, lines)
  for _, file in ipairs({ "pairs", "postfix" }) do
    local want, got = expected(file, f.ft), {}
    for _, rule in ipairs(f.rules[file] or {}) do
      local first = {}
      for _, example in ipairs(rule.examples) do
        local source = example.source
        table.insert(first, source.kind .. source.index)
        local case = rule_of(file, rule.id)[source.kind][source.index]
        local ft, before, keys, after = parts(file, source.kind, case)
        local where = ("%s %s %s %s%d"):format(label, file, rule.id, source.kind, source.index)
        check(where .. " filetype", ft, f.ft)
        check(where .. " keys", example.keys, shown_keys(keys))
        local lines_before, lines_after = trimmed_lines(before), after and trimmed_lines(after) or {}
        for _, line in ipairs(example.before) do
          check(where .. " before line " .. line, vim.list_contains(lines_before, vim.trim(line)), true)
        end
        for _, line in ipairs(example.after) do
          check(where .. " after line " .. line, vim.list_contains(lines_after, vim.trim(line)), true)
        end
      end
      table.insert(got, { id = rule.id, first = first, total = rule.total })
    end
    check(label .. " " .. file .. " rules", got, want)
  end
  -- キーの節は除く。<lt> などはキーの表記として正しい
  local examples = {}
  for _, line in ipairs(lines) do
    if line == "## このバッファだけのキー" or line:find("^## キー") then
      break
    end
    table.insert(examples, line)
  end
  local text = table.concat(examples, "\n")
  for _, notation in ipairs({ "<MENU>", "<IDLE>", "<WAIT>", "<lt>", "␤" }) do
    check(label .. " no " .. notation, text:find(notation, 1, true), nil)
  end
  check(label .. " no control characters", text:find("[%z\1-\9\11-\31\127]"), nil)
end

-- 例を具体的に。変わらない前後の行と、共通の字下げを省く
open(files.styled, "mock-clangd")
local f = facts()
local function first_example(file, id)
  for _, rule in ipairs(f.rules[file]) do
    if rule.id == id then
      return { before = rule.examples[1].before, keys = rule.examples[1].keys, after = rule.examples[1].after }
    end
  end
end
check(
  "E1 first",
  first_example("pairs", "E1"),
  { before = { "a(); // b|" }, keys = "<CR>x", after = { "a(); // b", "x|" } }
)
check("V1 first", first_example("pairs", "V1"), { before = { "|" }, keys = "sto<CR>", after = { "stop();|" } })
check(
  "P1 first",
  first_example("postfix", "P1"),
  { before = { "|" }, keys = "ok.if<Tab>x", after = { "if (ok) {", "  x|", "}" } }
)

-- H7
check("H7 file", f.name, "a.cpp")
check("H7 filetype", f.ft, "cpp")
check(
  "H7 servers",
  vim.tbl_map(function(s)
    return s.name
  end, f.servers),
  { "mock-clangd" }
)
check("H7 save", f.save.on, lua("return require('config.format').on_save(0)"))
check("H7 save file", f.save.found, tmp .. "/styled/.clang-format")
check("H7 typing", f.typing, { { label = "整形", server = "mock-clangd", chars = { "\n", "}" } } })
local cinoptions = lua("return vim.bo.cinoptions")
check("H7 cinoptions", { cinoptions:match("%+(%d+)"), cinoptions:match("p(%d+)") }, { "2", "0" })
check("H7 indent", { f.indent.continuation, f.indent.initializer }, { 2, 0 })
check(
  "H7 postfix",
  vim.tbl_map(function(p)
    return p.name
  end, f.postfix),
  lua([[
    local names = vim.tbl_keys(require("config.lang").all().postfix.cpp.templates)
    table.sort(names)
    return names
  ]])
)
check_examples("cpp", f, render(f))
for _, rule in ipairs(f.rules.postfix) do
  if rule.id == "P3" then
    check(
      "P3 placements",
      vim.tbl_map(function(example)
        return example.before
      end, rule.examples),
      { { "ok.|" }, { "switch (a) {", "case 1:", "  ok.|", "}" }, { "if (a)", "  ok.|" } }
    )
  end
end
local function template(list, name)
  for _, p in ipairs(list) do
    if p.name == name then
      return p.text
    end
  end
end
check("H7 postfix text", template(f.postfix, "foreach"), "for (auto &&item : expr) { }")

-- H2
lua([[
  vim.keymap.set("n", "<leader>zz", "<Nop>", { desc = "zz global" })
  vim.keymap.set("n", "<leader>zy", "<Nop>", { buffer = true, desc = "zz local" })
  vim.keymap.set("n", "<leader>zx", "<Nop>")
]])
req("nvim_input", "i<Esc>") -- 補完のキーは、挿入モードに入ったときに入る
vim.wait(300)
f = facts()
local function find_key(lhs)
  for _, key in ipairs(f.keys) do
    if key.lhs == lhs then
      return { desc = key.desc, buffer = key.buffer }
    end
  end
end
check("H2 global", find_key("<leader>zz"), { desc = "zz global", buffer = false })
check("H2 buffer", find_key("<leader>zy"), { desc = "zz local", buffer = true })
check("H2 no desc", find_key("<leader>zx"), nil)
local problems = lua(
  [[
  local keys, groups = ...
  local problems = {}
  local function registered(key)
    local list = key.buffer and vim.api.nvim_buf_get_keymap(0, key.mode) or vim.api.nvim_get_keymap(key.mode)
    for _, map in ipairs(list) do
      if map.lhs == key.raw and map.desc == key.desc then
        return map
      end
    end
  end
  local runtime = vim.env.VIMRUNTIME
  local function is_default(map)
    -- 本体の Lua の既定は、出どころが @vim/ で始まる
    local source = map.callback and debug.getinfo(map.callback, "S").source or ""
    return (map.desc or ""):find("^:help .+%-default$") or source:find("^@vim/") or source:find(runtime, 1, true)
  end
  local shown = {}
  for _, key in ipairs(keys) do
    local map = registered(key)
    if not map then
      table.insert(problems, "not registered: " .. key.mode .. " " .. key.raw)
    elseif key.raw:find("^<Plug>") or is_default(map) then
      table.insert(problems, "default shown: " .. key.mode .. " " .. key.raw)
    end
    shown[key.mode .. key.raw .. tostring(key.buffer)] = true
  end
  for _, group in ipairs(groups) do
    shown["n" .. group.raw .. "false"] = true
  end
  for _, buffer in ipairs({ false, true }) do
    for _, mode in ipairs({ "n", "x", "s", "o", "i", "t", "c" }) do
      local list = buffer and vim.api.nvim_buf_get_keymap(0, mode) or vim.api.nvim_get_keymap(mode)
      for _, map in ipairs(list) do
        local default = is_default(map)
        if map.desc and not default and not map.lhs:find("^<Plug>") and not shown[mode .. map.lhs .. tostring(buffer)] then
          table.insert(problems, "missing: " .. mode .. " " .. map.lhs .. " " .. map.desc)
        end
      end
    end
  end
  return problems
]],
  f.keys,
  f.groups
)
check("H2 keys", problems, {})
check("H2 leader shown as <leader>", find_key("<leader>zz") ~= nil, true)
check("H2 leader alone", find_key("<leader>") ~= nil, true)
check("H2 leader twice", find_key("<leader><leader>") ~= nil, true)

-- H2 表示。同じ lhs と desc のキーは、モードが違っても 1 行にまとまる
local lines = render(f)
local count = {}
for _, key in ipairs(f.keys) do
  local id = key.lhs .. "\0" .. key.desc
  if not count[id] then
    count[id] = { want = {}, got = 0 }
    for _, line in ipairs(lines) do
      local shown = key.lhs:find("`", 1, true) and "`` " .. key.lhs .. " ``" or "`" .. key.lhs .. "`"
      if line:find(shown, 1, true) and line:find(key.desc, 1, true) then
        count[id].got = count[id].got + 1
      end
    end
  end
  count[id].want[tostring(key.buffer)] = true
end
local wrong = {}
for id, c in pairs(count) do
  if c.got ~= vim.tbl_count(c.want) then
    table.insert(wrong, ("%s: %d lines"):format(id:gsub("%z", " "), c.got))
  end
end
check("H2 each key on one line", wrong, {})
check("H2 buffer section", vim.list_contains(lines, "## このバッファだけのキー"), true)

-- H5 と、ほかの filetype の H3、H4
for _, case in ipairs({
  { "plain", files.plain, "mock-clangd" },
  { "lua", files.lua },
  { "cs", files.cs },
  { "empty" },
}) do
  local label, path, server = unpack(case)
  open(path, server)
  local ok, result = pcall(facts)
  check(label .. " H5 collect", ok, true)
  if ok then
    local lines = render(result)
    check(label .. " H5 render", type(lines), "table")
    check_examples(label, result, lines)
    local text = table.concat(lines, "\n")
    if not server then
      check(label .. " H5 no servers", result.servers, {})
    end
    if label == "plain" then
      check("plain H5 save off", result.save.on, false)
      check("plain H7 no typing", result.typing, {})
      check("plain H5 save files", result.save.files, { ".clang-format", "_clang-format" })
      check("plain H5 indent", { result.indent.continuation, result.indent.initializer }, { 4, 4 })
    elseif label == "cs" then
      -- 同じ番号の欄は、最初の欄と同じ文字になる
      check("cs H7 postfix text", template(result.postfix, "for"), "for (var i = 0; i < expr.Length; i++) { }")
    elseif label == "lua" or label == "empty" then
      check(label .. " H5 no postfix", result.postfix, {})
      check(label .. " H5 no save file", result.save.files, nil)
    end
    check(label .. " H5 heading", text:find(result.name, 1, true) ~= nil, true)
  end
end

-- H1 と H6
open(files.styled, "mock-clangd")
local before = lua([[
  local loaded = vim.tbl_filter(function(p) return p._.loaded ~= nil end, require("lazy").plugins())
  return { win = vim.api.nvim_get_current_win(), plugins = #loaded, clients = #vim.lsp.get_clients() }
]])
local function floating()
  return lua("return vim.api.nvim_win_get_config(0).relative") ~= ""
end
--- <leader>? を押し、小窓が開くか閉じるまで待つ。開いたら説明のバッファを返す
local function press(opens)
  req("nvim_input", " ?")
  vim.wait(2000, function()
    return floating() == opens
  end, 20)
  return opens and lua("return vim.api.nvim_get_current_buf()") or nil
end
--- 一覧が出た後に ? だけを押す
local function press_rest(opens)
  req("nvim_input", "?")
  vim.wait(2000, function()
    return floating() == opens
  end, 20)
  return lua("return vim.api.nvim_get_current_buf()")
end
local function gone(buf)
  return not lua("return vim.api.nvim_buf_is_valid(...)", buf)
end
local want = render(facts())
req("nvim_input", "<Esc>")
local help = press(true)
check("H1 float", lua("return vim.api.nvim_win_get_config(0).relative"), "editor")
check("H1 lines", lua("return vim.api.nvim_buf_get_lines(0, 0, -1, false)"), want)
check("H1 not modifiable", lua("return vim.bo.modifiable"), false)
local after = lua([[
  local loaded = vim.tbl_filter(function(p) return p._.loaded ~= nil end, require("lazy").plugins())
  return { plugins = #loaded, clients = #vim.lsp.get_clients() }
]])
check("H6 plugins", after.plugins, before.plugins)
check("H6 clients", after.clients, before.clients)
--- 説明の中で key を押し、閉じたかを返す。閉じなければ閉じておく
local function close_by(key)
  req("nvim_input", key)
  vim.wait(300)
  -- 割り当ての無い q は次のキーを待ち、その間 nvim は RPC の要求に応えない。nvim_get_mode だけは応える
  local waiting = req("nvim_get_mode").blocking
  if waiting then
    req("nvim_input", "<Esc>")
  end
  vim.wait(2000, function()
    return waiting or not floating()
  end, 20)
  local closed = not waiting and not floating()
  if floating() then
    lua("pcall(vim.api.nvim_win_close, 0, true)")
  end
  return closed
end
check("H1 q closes", close_by("q"), true)
check("H1 q returns", lua("return vim.api.nvim_get_current_win()"), before.win)
check("H1 q leaves no buffer", gone(help), true)
help = press(true)
check("H1 <Esc> closes", close_by("<Esc>"), true)
check("H1 <Esc> leaves no buffer", gone(help), true)
req("nvim_input", " ")
vim.wait(600) -- timeoutlen の後に、key-menu の一覧が出る
help = press_rest(true)
press(false)
check("H1 toggle returns", lua("return vim.api.nvim_get_current_win()"), before.win)
check("H1 toggle leaves no buffer", gone(help), true)

-- H8
local descs = lua([[
  return { vim.fn.maparg("<leader>?", "n", false, true).desc, vim.fn.maparg("<leader>fk", "n", false, true).desc }
]])
check(
  "H8 desc",
  vim.tbl_map(function(d)
    return type(d) == "string" and d ~= ""
  end, descs),
  { true, true }
)
lua([[
  _G.picked = false
  Snacks.picker.keymaps = function() _G.picked = true end
]])
req("nvim_input", " fk")
vim.wait(500, function()
  return lua("return _G.picked")
end, 20)
check("H8 keymaps picker", lua("return _G.picked"), true)

local messages = lua([[return vim.fn.execute("messages")]])
check("no errors", messages:match("E%d+:[^\n]*") or messages:match("Error[^\n]*"), nil)

vim.fn.jobstop(chan)
io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
