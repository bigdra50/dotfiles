-- 折りたたみ（nvim-ufo）とキー一覧（key-menu.nvim）の性質を確かめる。実行: nvim -l scripts/nvim-fold-test.lua
--
-- 性質
--   F1 ファイルを開いたとき、関数などの範囲が折りたため、どれも閉じていない
--   F2 zM はすべて閉じ、zR はすべて開く
--   F3 閉じた行の K は、折りたたんだ中身を窓に出す
--   F4 閉じた状態は、セッションの保存と復元で変わらない
--   F5 foldlevel=0 を持つセッションを開いても、折りたたみは閉じない
--   M1 <leader> を押して timeoutlen だけ待つと一覧が出る。全言語に共通のキーには、どれも説明かグループがある
--   M2 続きのキーをすぐに打つと、一覧を出さずに実行する
--   M3 一覧から続きのキーを打つと実行する。<BS> は 1 つ前の一覧へ戻り、<Esc> は閉じる
--   M4 <leader>d だけのキーマップは無い（デバッガーのキーの前半なので）
--
-- 前提: プラグインと、下の言語のパーサーは導入済み
local WAIT_MS = 5000

local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))

--- 折りたためる範囲が 2 つ以上ある、言語ごとの例
local SOURCES = {
  lua = "local function f()\n  return 1\nend\n\nlocal function g()\n  return f()\nend\n",
  py = "def f():\n    a = 1\n    return a\n\n\ndef g():\n    a = 2\n    return a\n",
  ts = "function f() {\n  return 1\n}\n\nfunction g() {\n  return 2\n}\n",
  cs = "class C\n{\n    int F()\n    {\n        return 1;\n    }\n}\n",
  md = "# a\n\ntext\n\n# b\n\ntext\n",
  json = '{\n  "a": [\n    1,\n    2\n  ]\n}\n',
}

local Nvim = {}
Nvim.__index = Nvim

---@param args string[]
function Nvim.start(args)
  local chan = vim.fn.jobstart(
    vim.list_extend(
      { vim.v.progpath, "--embed", "-n", "-i", "NONE", "--cmd", "let g:auto_session_enabled = v:false" },
      args
    ),
    {
      rpc = true,
      cwd = tmp,
      env = {
        XDG_STATE_HOME = tmp .. "/state",
        MISE_STATE_DIR = vim.env.MISE_STATE_DIR
          or (vim.env.XDG_STATE_HOME or vim.fn.expand("~/.local/state")) .. "/mise",
      },
    }
  )
  local self = setmetatable({ chan = chan }, Nvim)
  vim.rpcrequest(chan, "nvim_ui_attach", 120, 40, { rgb = true })
  return self
end

function Nvim:lua(code, ...)
  return vim.rpcrequest(self.chan, "nvim_exec_lua", code, { ... })
end

function Nvim:input(keys)
  vim.rpcrequest(self.chan, "nvim_input", keys)
  vim.wait(150)
end

--- code が真を返すまで待つ。待っても真にならなければ失敗にする
function Nvim:wait(what, code, ...)
  local args = { ... }
  assert(
    vim.wait(WAIT_MS, function()
      return self:lua(code, unpack(args))
    end, 20),
    "timeout: " .. what
  )
end

--- 閉じている折りたたみの数
function Nvim:closed()
  return self:lua([[
    local n = 0
    for lnum = 1, vim.api.nvim_buf_line_count(0) do
      n = n + (vim.fn.foldclosed(lnum) == lnum and 1 or 0)
    end
    return n
  ]])
end

function Nvim:wait_folds()
  self:wait(
    "folds",
    "return vim.iter(vim.fn.range(1, vim.fn.line('$'))):any(function(l) return vim.fn.foldlevel(l) > 0 end)"
  )
end

--- キーを打ち、閉じた折りたたみが want 個になるまで待つ
function Nvim:input_until_closed(keys, want)
  self:input(keys)
  local ok = vim.wait(WAIT_MS, function()
    return self:closed() == want
  end, 20)
  assert(ok, ("closed folds after %s: expected %d, got %d"):format(keys, want, self:closed()))
end

--- key-menu の窓の行。窓が無ければ空
function Nvim:menu()
  return self:lua([[
    if vim.bo.filetype ~= "key-menu" then
      return {}
    end
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  ]])
end

local function file(name, text)
  vim.fn.writefile(vim.split(text, "\n"), tmp .. "/" .. name)
  return tmp .. "/" .. name
end

local passed, failed = 0, 0
--- nvim を 1 つ起動して fn を実行する
---@param name string
---@param args string[]
---@param fn fun(nvim: table)
local function test(name, args, fn)
  local nvim = Nvim.start(args)
  local ok, err = pcall(fn, nvim)
  vim.fn.jobstop(nvim.chan)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    io.write(("FAIL %s: %s\n"):format(name, err))
  end
end

local function equal(got, want, what)
  assert(vim.deep_equal(got, want), ("%s: expected %s, got %s"):format(what, vim.inspect(want), vim.inspect(got)))
end

for ext, text in vim.spairs(SOURCES) do
  test("F1 " .. ext, { file("a." .. ext, text) }, function(nvim)
    nvim:wait_folds()
    equal(nvim:closed(), 0, "closed folds")
  end)
end

test("F2 F3", { file("a.lua", SOURCES.lua) }, function(nvim)
  nvim:wait_folds()
  nvim:input_until_closed("zM", 2)
  nvim:input("ggK")
  local float = [[
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, 3, false)
        if lines[1] == "local function f()" then
          return lines
        end
      end
    end
  ]]
  nvim:wait("K on a closed fold", float .. " return false")
  equal(nvim:lua(float), { "local function f()", "  return 1", "end" }, "K on a closed fold")
  nvim:input_until_closed("zR", 0)
end)

local session = tmp .. "/session.vim"
test("F4 save", { tmp .. "/a.lua" }, function(nvim)
  nvim:wait_folds()
  nvim:input_until_closed("ggzc", 1)
  nvim:lua("vim.cmd.mksession({ ..., bang = true })", session)
end)
test("F4 restore", { "-S", session }, function(nvim)
  nvim:wait_folds()
  vim.wait(1000) -- ufo が範囲を更新し終えるまで
  equal(nvim:closed(), 1, "closed folds")
end)

-- 折りたたみを使わずに保存したセッションと同じ形
local old = file("old.vim", "edit a.lua\nsetlocal foldlevel=0\ndoautoall SessionLoadPost")
test("F5", { "-S", old }, function(nvim)
  nvim:wait_folds()
  vim.wait(1000)
  equal(nvim:closed(), 0, "closed folds")
end)

test("M1 M2 M3 M4", { tmp .. "/a.lua" }, function(nvim)
  nvim:wait("key-menu", [[return package.loaded["key-menu"] ~= nil]])
  local picker = [[return #Snacks.picker.get() > 0]]
  nvim:input("<Space>ff")
  nvim:wait("picker without the menu", picker)
  nvim:input("<Esc><Esc>")
  nvim:wait("picker closed", "return #Snacks.picker.get() == 0")

  local is_menu = [[return vim.bo.filetype == "key-menu"]]
  local function wait_menu(what, want)
    assert(
      vim.wait(WAIT_MS, function()
        return want(nvim:menu())
      end, 20),
      "timeout: " .. what
    )
  end
  nvim:input("<Space>")
  nvim:wait("menu", is_menu)
  local top = nvim:menu()
  for _, line in ipairs(vim.list_slice(top, 3)) do
    assert(not line:find("→ …") and not line:find("(Callback)", 1, true), "no description: " .. line)
  end
  nvim:input("g")
  wait_menu("next menu", function(lines)
    return #lines > 0 and not vim.deep_equal(lines, top)
  end)
  nvim:input("<BS>")
  wait_menu("menu after <BS>", function(lines)
    return vim.deep_equal(lines, top)
  end)
  nvim:input("<Esc>")
  wait_menu("no menu after <Esc>", function(lines)
    return #lines == 0
  end)

  nvim:input("<Space>")
  nvim:wait("menu", is_menu)
  nvim:input("f")
  nvim:input("f")
  nvim:wait("picker from the menu", picker)
  assert(nvim:lua([[return vim.fn.maparg("<leader>d", "n") == ""]]), "<leader>d is mapped")
end)

io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
