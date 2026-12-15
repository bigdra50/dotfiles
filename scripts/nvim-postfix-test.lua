-- 式の後ろに .if や .var と打って、文や式に変える候補（lua/config/postfix.lua）の性質を確かめる。
-- 実行: nvim -l scripts/nvim-postfix-test.lua
--
-- 性質と、それを示す例は lua/config/examples/postfix.lua にある。ここでは、その例をすべて流す。
-- 加えて、例の無い性質（P9、P11）と、サーバーの応答が遅いときの P5 を確かめる
--
-- 前提: プラグインと、c、cpp、c_sharp のパーサーは導入済み
local WAIT_MS = 5000
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))

-- 検査する設定と同じ場所から読む。子の nvim も同じ XDG_CONFIG_HOME を受け継ぐ
local examples = dofile(vim.fn.stdpath("config") .. "/lua/config/examples/postfix.lua")
local CASES, OFFERED = {}, {}
for _, rule in ipairs(examples.rules) do
  for kind, list in pairs({ expanded = CASES, offered = OFFERED }) do
    for _, case in ipairs(rule[kind] or {}) do
      local copy = vim.deepcopy(case)
      copy[1] = rule[1] .. " " .. case[1]
      table.insert(list, copy)
    end
  end
end

-- P9 で組み合わせる式と、式を置く場所。S は文を作るひな形、E は式を包むひな形を使う場所
-- stylua: ignore
local GRAMMAR = {
  ["a.cpp"] = {
    expressions = {
      "a", "a.b", "a->b()", "a[1]", "*p", "!a", "-a", "a + b", "a * b", "a == b && c", "a < b", "a ? b : c", "(a)", "(a + b)",
      "g(a, b)", "std::max(a, b)", "A{1}", "[](int x) { return x; }(1)", '"s"', "co_await a", "std::vector<int>(1)", "a, b",
    },
    S = { "void f() { @ }", "void f() {␤  @␤}", "void f() {␤  if (z)␤    @␤}", "void f() {␤  @;␤  z();␤}", "struct A {␤  void f() {␤    for (;;) {␤      @␤    }␤  }␤};" },
    E = { "void f() { z(@); }", "void f() {␤  auto z = @;␤}", "int z = @;", "void f() { return @; }", "void f() { z = y + @; }" },
  },
  ["a.c"] = {
    expressions = { "a", "a.b", "a->b()", "a[1]", "*p", "!a", "a + b", "a * b", "a == b && c", "(a + b)", "g(a, b)" },
    S = { "void f(void) { @ }", "void f(void) {␤  if (z)␤    @␤}", "void f(void) {␤  @;␤  z();␤}" },
  },
  ["a.cs"] = {
    expressions = {
      "a", "a.b", "a.b()", "a?.b", "a[1]", "!a", "a + b", "a == b && c", "a ?? b", "(a)", "(a + b)", "G(a, b)", "G<int>(a)", "new A(1)",
      '"s"', '$"{a}"', "this.a", "await a", "a is B",
    },
    S = { "class A { void F() { @ } }", "class A {␤    void F() {␤        @␤        Z();␤    }␤}", "class A { void F() { @; } }", "class A { void F() { if (z) @ } }" },
    E = { "class A { void F() { Z(@); } }", "class A { void F() { var z = @; } }", "class A { void F() { return @; } }" },
  },
}

local chan = vim.fn.jobstart({
  vim.v.progpath,
  "--embed",
  "-n",
  "-i",
  "NONE",
  "--cmd",
  "let g:auto_session_enabled = v:false",
}, {
  rpc = true,
  cwd = tmp,
  env = {
    XDG_STATE_HOME = tmp .. "/state", -- blink.cmp の記録を、普段の記録に混ぜない
    MISE_STATE_DIR = vim.env.MISE_STATE_DIR or (vim.env.XDG_STATE_HOME or vim.fn.expand("~/.local/state")) .. "/mise",
  },
})

local function req(...)
  return vim.rpcrequest(chan, ...)
end

local function lua(code, ...)
  return req("nvim_exec_lua", code, { ... })
end

lua([[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end } -- ツールを入れ始めないようにする
  package.loaded["config.csharpier"] = { warm = function() end, formatter = {} } -- 整形のプロセスを常駐させない
  vim.lsp.enable = function() end -- 本物のサーバーを使わない
]])
assert(lua("return vim.fn.stdpath('config')") == vim.fn.stdpath("config"), "examples come from another config")
req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500)
lua([[
  require("lazy").load({ plugins = { "blink.cmp", "nvim-autopairs" } })
  require("blink.cmp.config").fuzzy.frecency.enabled = false

  --- . の後でだけ、メンバーを返すサーバー
  local function complete()
    local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
    if not before:find("%.%w*$") then
      return { isIncomplete = false, items = {} }
    end
    return {
      isIncomplete = false,
      items = vim.tbl_map(function(name)
        return { label = " " .. name, filterText = name, insertText = name, sortText = name, kind = 5 }
      end, _G.members),
    }
  end

  function _G.open(file, lines, row, col, members, delay)
    for _, client in ipairs(vim.lsp.get_clients()) do
      client:stop(true)
    end
    vim.cmd("silent! %bwipeout!")
    _G.members, _G.delay = members, delay
    vim.cmd.edit(file)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    -- テキストを置いたことは、u で戻らないようにする
    local levels = vim.bo.undolevels
    vim.bo.undolevels = -1
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { lines[1] })
    vim.bo.undolevels = levels
    vim.treesitter.get_parser(0):parse()
    vim.api.nvim_win_set_cursor(0, { row, col })
    vim.lsp.start({
      name = "mock",
      cmd = function(dispatchers)
        return {
          request = function(method, params, callback)
            local result
            if method == "initialize" then
              result = { capabilities = { completionProvider = { triggerCharacters = { "." } } } }
            elseif method == "textDocument/completion" then
              result = complete()
            end
            vim.defer_fn(function() callback(nil, result) end, method:find("completion") and _G.delay or 0)
            return true, 1
          end,
          notify = function() return true end,
          is_closing = function() return false end,
          terminate = function() dispatchers.on_exit(0, 15) end,
        }
      end,
    })
  end

  --- カーソルの位置で出る、ひな形の候補
  function _G.offered()
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    return require("config.postfix").items({
      line = vim.api.nvim_get_current_line(),
      cursor = { row, col },
      bounds = { start_col = col + 1, length = 0 },
    })
  end

  --- 今のテキストの、構文の誤りの数
  function _G.errors()
    local parser, count = vim.treesitter.get_parser(0), 0
    local function walk(node)
      if node:type() == "ERROR" or node:missing() then
        count = count + 1
      end
      for child in node:iter_children() do
        walk(child)
      end
    end
    walk(parser:parse(true)[1]:root())
    return count
  end

  --- 場所と式とひな形のすべての組み合わせで、構文の誤りが生じたものを返す
  function _G.grammar(expressions, frames, kind)
    local broken, count = {}, 0
    for _, frame in ipairs(frames) do
      for _, expression in ipairs(expressions) do
        --- @ を 式. に置き換え、その直後の行と桁を返す
        local function put()
          local before, after = frame:match("^(.-)@(.*)$")
          before = before:gsub("␤", "\n") .. expression .. "."
          vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(before .. after:gsub("␤", "\n"), "\n"))
          local _, row = before:gsub("\n", "")
          return row + 1, #before:match("[^\n]*$")
        end
        local row, col = put()
        vim.api.nvim_win_set_cursor(0, { row, math.min(col, #vim.api.nvim_get_current_line() - 1) })
        local items = require("config.postfix").items({
          line = vim.api.nvim_get_current_line(),
          cursor = { row, col },
          bounds = { start_col = col + 1, length = 0 },
        })
        for _, item in ipairs(items) do
          local fits = item.postfix.statement == (kind == "S")
            and not (expression == "a is B" and kind == "E") -- . の左は、値ではなく型
            and not (item.label == "var" and frame:find("if (z)", 1, true))
            and not (item.label:find("^c?beg$") and not frame:find("z(@)", 1, true))
          if fits then
            count = count + 1
            put()
            local done = require("config.postfix").finish(vim.deepcopy(item))
            local edits = vim.list_extend({}, done.additionalTextEdits)
            table.insert(edits, { range = done.textEdit.range, newText = item.detail })
            vim.lsp.util.apply_text_edits(edits, vim.api.nvim_get_current_buf(), "utf-8")
            if _G.errors() > 0 then
              table.insert(broken, expression .. "." .. item.label .. " => " .. table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "␤"))
            end
          end
        end
      end
    end
    return broken, count
  end
]])

---@param text string
---@return string[] lines, integer row, integer col
local function parse(text)
  local lines = vim.split(text, "␤", { plain = true })
  for row, line in ipairs(lines) do
    local col = line:find("|", 1, true)
    if col then
      lines[row] = line:sub(1, col - 1) .. line:sub(col + 1)
      return lines, row, col - 1
    end
  end
  error("no cursor: " .. text)
end

--- 行とカーソルを、例と同じ書き方で返す
local function state()
  local lines = req("nvim_buf_get_lines", 0, 0, -1, false)
  local row, col = unpack(req("nvim_win_get_cursor", 0))
  lines[row] = lines[row]:sub(1, col) .. "|" .. lines[row]:sub(col + 1)
  return table.concat(lines, "␤")
end

local function menu()
  return lua([[return require("blink.cmp").is_menu_visible()]])
end

local function type_keys(keys)
  local i = 1
  while i <= #keys do
    local key = keys:match("^<%w+>", i) or keys:sub(i, i)
    if key == "<MENU>" then
      assert(vim.wait(WAIT_MS, menu, 20), "no menu")
      vim.wait(150)
    elseif key == "<IDLE>" then
      vim.wait(800)
    else
      req("nvim_input", key)
      vim.wait(key:find("^<") and 150 or 30)
    end
    i = i + #key
  end
  vim.wait(200)
end

local function open(file, text, members, delay)
  req("nvim_input", "<Esc><Esc>") -- 後で抜けると、置いたカーソルが 1 つ左へずれる
  vim.wait(50)
  local lines, row, col = parse(text)
  lua("_G.open(...)", tmp .. "/" .. file, lines, row, col, members or {}, delay or 0)
  assert(
    vim.wait(WAIT_MS, function()
      return lua([[return #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/completion" })]]) > 0
    end, 20),
    "no server"
  )
end

local passed, failed = 0, 0
local function check(name, got, want)
  if vim.deep_equal(got, want) then
    passed = passed + 1
  else
    failed = failed + 1
    io.write(("FAIL %s\n  expected %s\n  got      %s\n"):format(name, vim.inspect(want), vim.inspect(got)))
  end
end

local function test(name, run)
  local ok, err = pcall(run)
  if not ok then
    failed = failed + 1
    io.write(("FAIL %s: %s\n"):format(name, err))
  end
end

for _, case in ipairs(CASES) do
  local name, file, before, keys, after = unpack(case)
  test(name, function()
    open(file, before, case.members)
    req("nvim_input", "a")
    vim.wait(50)
    lua("vim.api.nvim_win_set_cursor(0, { ... })", select(2, parse(before)))
    type_keys(keys)
    check(name, after:find("|", 1, true) and state() or (state():gsub("|", "")), after)
  end)
end

for _, case in ipairs(OFFERED) do
  local name, file, text, want = unpack(case)
  test(name, function()
    open(file, text)
    req("nvim_input", "a")
    vim.wait(50)
    lua("vim.api.nvim_win_set_cursor(0, { ... })", select(2, parse(text)))
    local found = {}
    for _, label in ipairs(lua([[return vim.tbl_map(function(item) return item.label end, _G.offered())]])) do
      found[label] = true
    end
    local wraps = found[file == "a.cs" and "par" or "static_cast"]
    check(name, (found["if"] and "S" or "") .. (wraps and "E" or ""), want)
  end)
end

local function labels(filter)
  return lua(
    [[
    local ids, items = ..., {}
    for _, item in ipairs(require("blink.cmp").get_items()) do
      if ids == "postfix" and item.postfix or item.source_id == ids then
        table.insert(items, item.label)
      end
    end
    return items
  ]],
    filter
  )
end

test("P5 slow server", function()
  open("a.cpp", "void f() {␤  |␤}", { "resize" }, 800)
  req("nvim_input", "a")
  type_keys("v.re")
  check("P5 nothing before the answer", labels("postfix"), {})
  vim.wait(1200)
  check("P5 after the answer", vim.list_contains(labels("postfix"), "return"), true)
end)

test("P11", function()
  open("a.cpp", "void f() {␤  |␤}")
  req("nvim_input", "a")
  type_keys("ok.<MENU>wh")
  check("P11 after a dot", labels("snippets"), {})
  type_keys("<Esc>occ<BS><BS>wh<MENU>")
  check("P11 elsewhere", vim.list_contains(labels("snippets"), "while"), true)
end)

for file, grammar in pairs(GRAMMAR) do
  for _, kind in ipairs(grammar.E and { "S", "E" } or { "S" }) do
    test("P9 " .. file .. " " .. kind, function()
      open(file, "|")
      local broken, count = unpack(lua("return { _G.grammar(...) }", grammar.expressions, grammar[kind], kind))
      check(("P9 %s %s"):format(file, kind), broken, {})
      -- 1 つも試していないのに通ったことにしない
      check(("P9 %s %s: tried"):format(file, kind), count >= #grammar.expressions * #grammar[kind], true)
    end)
  end
end

local messages = lua([[return vim.fn.execute("messages")]])
check("no errors", messages:match("E%d+:[^\n]*") or messages:match("Error[^\n]*"), nil)

vim.fn.jobstop(chan)
vim.fn.delete(tmp, "rf")
io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
