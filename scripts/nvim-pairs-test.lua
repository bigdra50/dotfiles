-- 対になる括弧と ; の自動入力（lua/config/pairs.lua）の性質を確かめる。実行: nvim -l scripts/nvim-pairs-test.lua
--
-- 性質と、それを示す例は lua/config/examples/pairs.lua にある。ここでは、その例をすべて流す。
-- 加えて、乱数で作った例と、例の無い性質（S6、E2）、u で戻ることを確かめる
--
-- 前提: プラグインと、下の言語のパーサーは導入済み。V の候補は、プロセス内の模擬サーバーが clangd と同じ形で返す
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))
-- 検査する設定と同じ場所から読む。子の nvim も同じ XDG_CONFIG_HOME を受け継ぐ
local examples = dofile(vim.fn.stdpath("config") .. "/lua/config/examples/pairs.lua")
local body = examples.body
local CASES, COMPLETED, STYLED = {}, {}, {}
for _, rule in ipairs(examples.rules) do
  for kind, list in pairs({ typed = CASES, completed = COMPLETED, styled = STYLED }) do
    for _, case in ipairs(rule[kind] or {}) do
      local copy = vim.deepcopy(case)
      copy.id = rule[1]
      table.insert(list, copy)
    end
  end
end

-- 乱数で作った入れ子の式。閉じ括弧で終わる
math.randomseed(20261214)
local function pick(list)
  return list[math.random(#list)]
end
--- @param depth integer 呼ぶたびに減るので、必ず止まる
local function expression(depth)
  if depth == 0 then
    return pick({ "a", "1", '"s;)"', "b.c", "x + 1" })
  end
  local inner = expression(depth - 1)
  return pick({ "f(%s)", "g(1, %s)", "v[%s]", "T{%s}", "T{1, %s}", "h({%s, 2})", "std::max(%s, 3)" }):gsub(
    "%%s",
    function()
      return inner
    end
  )
end
for i = 1, 60 do
  local value = expression(math.random(1, 4))
  while not value:find("^[%w_:]*[%(%[{]") do
    value = expression(math.random(1, 4))
  end
  local open, close = value:match("^(.-)([%)%]}]*)$")
  local id, before, after = unpack(({
    { "S1", "void f() {␤  auto x = ", "␤  int y;␤}" },
    { "S2", "void f() {␤  run([this] { auto x = ", " })␤  int y;␤}" },
    { "S1", "struct S {␤  int x = ", "␤  int y;␤};" },
  })[i % 3 + 1])
  table.insert(
    CASES,
    { id = id, "cpp", before .. open .. "|" .. close .. after, ";", before .. value .. ";|" .. after }
  )
end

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

--- text の mark の位置にカーソルを置いて、挿入モードにする。items があれば、それを補完の候補に出す。path はバッファの名前
local function open(ft, text, mark, items, path)
  lua(
    [[
    local ft, text, mark, items, path = ...
    vim.snippet.stop()
    vim.cmd("enew!")
    if path then
      vim.api.nvim_buf_set_name(0, path)
    end
    vim.bo.bufhidden = "wipe" -- 数百個たまると、描画が遅れる
    vim.bo.filetype = ft
    vim.bo.shiftwidth, vim.bo.expandtab = 2, true
    vim.b.completion = items ~= false
    vim.v.errmsg = ""
    local lines, pos = vim.split(text, "␤"), nil
    for i, line in ipairs(lines) do
      local at = line:find(mark, 1, true)
      if at and not pos then
        lines[i], pos = line:sub(1, at - 1) .. line:sub(at + #mark), { i, at - 1 }
      end
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    if items then
      _G.serve(items) -- t. の直後で挿入モードに入ると、blink.cmp はすぐに候補を集めるので、その前に付ける
    end
    vim.cmd.startinsert()
    vim.api.nvim_win_set_cursor(0, pos)
  ]],
    ft,
    text,
    mark,
    items or false, -- 途中の nil は、RPC を通ると vim.NIL になる
    path
  )
  vim.wait(60)
end

local KEYS = { ["<"] = "<lt>", ["\r"] = "<CR>", ["\b"] = "<BS>" }
local function typed(text)
  for char in text:gmatch(".") do
    req("nvim_input", KEYS[char] or char)
    vim.wait(12)
  end
  vim.wait(40)
end

local function buffer(mark)
  local lines, pos = req("nvim_buf_get_lines", 0, 0, -1, false), req("nvim_win_get_cursor", 0)
  if mark then
    local line = lines[pos[1]]
    lines[pos[1]] = line:sub(1, pos[2]) .. mark .. line:sub(pos[2] + 1)
  end
  return table.concat(lines, "␤")
end

local passed, failed = 0, 0
local function check(name, want, got)
  if want == got then
    passed = passed + 1
  else
    failed = failed + 1
    io.write(("FAIL %s\n  want %s\n  got  %s\n"):format(name, want, got))
  end
end

lua([[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end } -- ツールを入れ始めないようにする
  vim.lsp.enable = function() end -- 本物の言語サーバーは使わない
]])
assert(lua("return vim.fn.stdpath('config')") == vim.fn.stdpath("config"), "examples come from another config")
req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500) -- VeryLazy の後まで
req("nvim_input", "i<Esc>")
vim.wait(800) -- InsertEnter で読むプラグインを待つ

for _, case in ipairs(CASES) do
  local ft, before, keys, after = unpack(case)
  local mark = before:find("¦", 1, true) and "¦" or "|"
  open(ft, before, mark)
  typed(keys)
  local name = ("%s %s: %s + %s"):format(case.id, ft, before, vim.inspect(keys))
  check(name, after, buffer(mark) .. req("nvim_get_vvar", "errmsg"))
  req("nvim_input", "<Esc>")
  vim.wait(20)
end

for i, case in ipairs(STYLED) do
  local file, style, ft, before, keys, after = unpack(case)
  local dir = ("%s/style%d"):format(tmp, i)
  vim.fn.mkdir(dir .. "/src", "p")
  vim.fn.writefile(style, dir .. "/" .. file)
  open(ft, before, "|", nil, dir .. "/src/a." .. ft)
  -- 幅は、Treesitter の開始と一緒に、少し遅れて入る（config/treesitter.lua）。それより先に打つと、前の例の幅で字下げする
  vim.wait(3000, function()
    return lua("return vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] ~= nil")
  end, 20)
  typed(keys)
  check(("E6 %s: %s + %s"):format(table.concat(style, ", "), before, vim.inspect(keys)), after, buffer("|"))
  req("nvim_input", "<Esc>")
  vim.wait(20)
end

-- S6
open("cpp", "|␤", "|")
typed("foo(1;")
req("nvim_input", "<Esc>j0.")
vim.wait(200)
check("S6 dot", "foo(1);␤foo(1);", buffer())
req("nvim_input", "u")
vim.wait(200)
check("S6 undo", "foo(1);␤", buffer())
open("cpp", "foo(1|)", "|")
req("nvim_input", "<C-v>;")
vim.wait(100)
check("S6 literal semicolon", "foo(1;|)", buffer("|"))
req("nvim_input", "<Esc>")
vim.wait(20)

-- E2
open("cpp", "a(); // b|", "|")
req("nvim_input", "<Esc>ox")
vim.wait(100)
check("E2 after a statement", "a(); // b␤x|", buffer("|"))
open("cpp", "// b|", "|")
req("nvim_input", "<Esc>ox")
vim.wait(100)
check("E2 comment line", "// b␤// x|", buffer("|"))
req("nvim_input", "<Esc>")
vim.wait(20)

-- V1〜V6
lua([[
  require("blink.cmp.config").fuzzy.frecency.enabled = false -- 前の例で確定した候補が、先頭に来ないようにする

  --- items を返すサーバーだけを、カレントバッファに付ける
  function _G.serve(items)
    for _, client in ipairs(vim.lsp.get_clients()) do
      client:stop(true)
    end
    local results = {
      initialize = { capabilities = { completionProvider = { triggerCharacters = { ".", ":", ">" } } } },
      ["textDocument/completion"] = { isIncomplete = false, items = items },
      ["textDocument/signatureHelp"] = { signatures = items[1].signatures or {} },
    }
    vim.lsp.start({
      name = "clangd",
      cmd = function(dispatchers)
        return {
          request = function(method, _, callback)
            if method == "initialize" then
              callback(nil, results[method])
            else
              local delay = method == "textDocument/signatureHelp" and items[1].delay or 0
              vim.defer_fn(function() callback(nil, results[method]) end, delay)
            end
            return true, 1
          end,
          notify = function() return true end,
          is_closing = function() return false end,
          terminate = function() dispatchers.on_exit(0, 15) end,
        }
      end,
    }, { reuse_client = function() return false end })
  end
]])
local function wait_menu()
  return vim.wait(5000, function()
    return lua([[return require("blink.cmp").is_menu_visible()]])
  end, 20)
end
for _, case in ipairs(COMPLETED) do
  local items, before, word, keys, after = unpack(case)
  open(case.ft or "cpp", before, "|", items)
  if before:find("[.:>]|") then
    wait_menu() -- . と : で始めた要求の応答より先に次の文字を打つと、blink.cmp は届いた候補を捨てることがある
  end
  typed(word)
  local shown = wait_menu()
  vim.wait(150) -- 候補の並びが決まるまで
  for key in keys:gsub("<[%w-]+>", "\0%0\0"):gmatch("%Z+") do
    if key == "<WAIT>" then
      vim.wait(500)
    elseif key:find("^<") then
      req("nvim_input", key)
      vim.wait(150)
    else
      typed(key)
    end
  end
  local name = ("%s %s: %s + %s%s"):format(case.id, case.ft or "cpp", before, word, keys)
  check(name, after, shown and buffer("|") .. req("nvim_get_vvar", "errmsg") or "no menu")
  req("nvim_input", "<Esc>")
  vim.wait(20)
end

-- V1 で入った ; は、関数の名前と一緒に u の 1 回で消える
open("cpp", body("|"), "|", { examples.items.STOP })
typed("sto")
wait_menu()
vim.wait(150)
req("nvim_input", "<CR>")
vim.wait(150)
check("V1 before undo", body("stop();|"), buffer("|"))
req("nvim_input", "<Esc>u")
vim.wait(200)
check("V1 undo", body(""), buffer())

-- V6 でも同じ
open("cpp", body("|"), "|", { examples.items.POST })
typed("pos")
wait_menu()
vim.wait(150)
req("nvim_input", "<CR>")
vim.wait(150)
typed("a")
check("V6 before undo", body("post(a|);"), buffer("|"))
req("nvim_input", "<Esc>u")
vim.wait(200)
check("V6 undo", body(""), buffer())

vim.fn.jobstop(chan)
io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
