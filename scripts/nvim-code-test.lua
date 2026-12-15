-- コード操作のキー（<leader>c、Alt+Enter、]h など）の性質を確かめる。実行: nvim -l scripts/nvim-code-test.lua
--
-- 性質（<leader>ci。名前は、エラーの診断が付いた識別子）
--   I1 import の候補が 1 つの名前には、それを加える
--   I2 候補が 2 つ以上の名前は vim.ui.select で選ばせる。選ばなければ加えない
--   I3 候補が無い名前と、import 以外の操作しか無い名前では、バッファを変えない
--   I4 同じ import は 1 回だけ加える。import のほかの行は変わらず、カーソルは同じ文字の上にある
--   I5 u の 1 回で、加える前に戻る
--   I6 応答を待つ間も入力を受け付ける。その間にバッファが変わったら、加えずに止める
--   I7 応答しないサーバーがあっても、名前の数によらず 8 秒以内に止まり、次の <leader>ci は動く
-- 性質（ほかのキー）
--   C1 <leader>ca と Alt+Enter は、操作の一覧を出す。ビジュアルモードでは、選択範囲を渡す
--   C2 <leader>co と <leader>cf は、整理と一括修正の操作を、選ばせずに実行する
--   C3 言語サーバーが無いバッファでは、どのキーもエラーを出さず、バッファを変えない
--   C4 <leader>ch は clangd のバッファだけにあり、ヘッダーとソースを切り替える。相手が無ければ知らせる
--   I1 と C4 は、設定での名前が clangd でなくても、サーバーが clangd と名乗れば成り立つ
--   H1 ]h と [h は次と前の git の変更へ移る。<leader>gr はカーソル下の変更を取り消す
--   H2 git 管理のファイルでも、g] g[ gu gp gh は上書きされない
--   H3 <leader>gb は Git blame を開く。<leader>b は Git blame ではない
--   B1 <leader>b はブレークポイントを置き、もう一度押すと外す。nvim-dap を読み込む前でも動く
-- 性質（表示）
--   N1 行番号は絶対の番号だけを出す。相対の行番号で保存したセッションを開いても同じ
--
-- 前提: プラグインは導入済み。言語サーバーの代わりに、プロセス内の模擬サーバーを使う
local WAIT_MS = 8000
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))

local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "w"))
  file:write(text)
  file:close()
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
local function wait(what, predicate)
  assert(vim.wait(WAIT_MS, predicate, 20), "timeout: " .. what)
end
local function lines()
  return req("nvim_buf_get_lines", 0, 0, -1, false)
end
local function same(got, want, what)
  assert(vim.deep_equal(got, want), ("%s: expected %s, got %s"):format(what, vim.inspect(want), vim.inspect(got)))
end

-- 模擬サーバー。spec.names の名前を、import の行が無い間はエラーにする
lua([==[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end } -- ツールを入れ始めないようにする
  _G.T = { notes = {}, picks = {}, asked = {}, seen = {} }
  local function stub()
    vim.notify = function(msg) table.insert(T.notes, msg) end
    -- 選択画面の代わり。T.picks[名前] の番号を選び、無ければ選ばない
    vim.ui.select = function(items, opts, done)
      table.insert(T.asked, opts.prompt)
      local index = T.picks[opts.prompt:match("([%w_]+):$")]
      vim.schedule(function() done(index and items[index], index) end)
    end
  end

  function T.serve(spec)
    local text, version, client_id = {}, 0, nil
    local changed = false -- basedpyright と clangd は、変更の直後の要求に 1 回だけ空を返す
    local function errors()
      local found = {}
      for row, line in ipairs(text) do
        if not line:find("^import ") then
          for col, name in line:gmatch("()([%a_]+)") do
            local import = spec.names[name]
            local resolved = import and vim.iter(import):any(function(i) return vim.list_contains(text, i) end)
            if import and not resolved then
              local start = { line = row - 1, character = col - 1 }
              found[#found + 1] = { name = name, range = { start = start, ["end"] = { line = row - 1, character = col - 1 + #name } }, severity = 1, message = "undefined: " .. name }
            end
          end
        end
      end
      return found
    end
    local function edit(import)
      return { range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } }, newText = import .. "\n" }
    end
    local handlers = {
      initialize = function()
        return { capabilities = { textDocumentSync = 1, codeActionProvider = { resolveProvider = true, codeActionKinds = { "quickfix", "source" } }, completionProvider = {} }, serverInfo = spec.info and { name = spec.info } }
      end,
      ["textDocument/codeAction"] = function(params)
        table.insert(T.seen, params) -- 応答を返す直前に呼ばれる
        if changed then
          changed = false
          return {}
        end
        local only = params.context.only
        if only then
          return vim.tbl_map(function(kind)
            return { title = kind, kind = kind, edit = { changes = { [params.textDocument.uri] = { edit(kind) } } } }
          end, vim.tbl_filter(function(kind) return vim.startswith(kind, only[1]) end, spec.source or {}))
        end
        local out = {}
        for _, e in ipairs(errors()) do
          local hit = vim.iter(params.context.diagnostics):any(function(d)
            return vim.deep_equal(d.range, e.range) and d.message == e.message
          end)
          if hit then
            out[#out + 1] = { title = "Create " .. e.name, kind = "quickfix", edit = { changes = { [params.textDocument.uri] = { edit("created " .. e.name) } } } }
            if spec.via ~= "completion" then
              for _, import in ipairs(spec.names[e.name]) do
                local direct = spec.via == "edit" and { changes = { [spec.uri] = { edit(import) } } } or nil
                out[#out + 1] = { title = import, kind = "quickfix", data = import, edit = direct }
              end
            end
          end
        end
        return out
      end,
      ["codeAction/resolve"] = function(action)
        if action.data then
          action.edit = { changes = { [spec.uri] = { edit(action.data) } } }
        end
        return action
      end,
      ["textDocument/completion"] = function(params)
        local line = text[params.position.line + 1]:sub(1, params.position.character)
        local items = {}
        for _, import in ipairs(spec.names[line:match("[%a_]+$")] or {}) do
          if not vim.list_contains(text, import) then
            items[#items + 1] = { label = "•" .. line:match("[%a_]+$"), additionalTextEdits = { edit(import) } }
          end
        end
        return { isIncomplete = false, items = items }
      end,
      ["textDocument/switchSourceHeader"] = function() return spec.other end,
    }
    spec.uri = vim.uri_from_bufnr(0)
    client_id = vim.lsp.start({
      name = spec.name or "fake",
      on_attach = spec.name and (vim.lsp.config[spec.name] or {}).on_attach,
      cmd = function(dispatchers)
        local closing, id = false, 0
        local function publish()
          version = version + 1
          local current = version
          vim.defer_fn(function()
            if not closing and current == version then
              dispatchers.notification("textDocument/publishDiagnostics", { uri = spec.uri, diagnostics = errors() })
            end
          end, spec.delay or 10)
        end
        return {
          request = function(method, params, callback)
            id = id + 1
            if spec.silent == method then return true, id end
            vim.defer_fn(function()
              callback(nil, handlers[method] and handlers[method](params) or nil)
            end, spec.delay or 10)
            return true, id
          end,
          notify = function(method, params)
            if method == "textDocument/didOpen" then
              text = vim.split(params.textDocument.text, "\n")
              publish()
            elseif method == "textDocument/didChange" then
              text = vim.split(params.contentChanges[1].text, "\n")
              changed = spec.empty_after_change
              publish()
            end
            return true
          end,
          is_closing = function() return closing end,
          terminate = function()
            closing = true
            dispatchers.on_exit(0, 15)
          end,
        }
      end,
    }, {
      reuse_client = function() return false end, -- 同じ名前の本物のサーバーが動いていても使わない
    })
    T.client = client_id
  end

  function T.reset(text)
    stub() -- 起動の後に読み込まれるプラグインも差し替えるので、毎回行う
    if T.client then vim.lsp.get_client_by_id(T.client):stop(true); T.client = nil end
    T.notes, T.picks, T.asked, T.seen = {}, {}, {}, {}
    vim.cmd("silent! only | enew!")
    vim.api.nvim_buf_set_name(0, vim.fn.tempname() .. ".conf")
    local undo = vim.bo.undolevels
    vim.bo.undolevels = -1
    vim.api.nvim_buf_set_lines(0, 0, -1, false, text)
    vim.bo.undolevels = undo
    vim.api.nvim_win_set_cursor(0, { #text, 0 })
  end
]==])

local function open(text, spec)
  req("nvim_input", "<Esc><Esc>")
  vim.wait(30)
  lua("T.reset(...)", text)
  if not spec then
    return
  end
  lua("T.serve(...)", spec)
  wait("server", function()
    return lua([[return #vim.lsp.get_clients({ bufnr = 0, method = "textDocument/codeAction" })]]) > 0
  end)
  wait("diagnostics", function()
    return lua([[return T.client ~= nil and #vim.diagnostic.get(0) > 0]])
      or not vim.iter(spec.names):any(function(name)
        return table.concat(text, " "):find(name) ~= nil
      end)
  end)
end

--- バッファローカルのキーの説明。maparg は、長いキーに対して短いキー（<Space>c など）も返す
---@return string|vim.NIL 割り当てが無ければ vim.NIL
local function buffer_key(lhs)
  return lua(
    [[
    local raw = vim.keycode(...)
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
      if map.lhsraw == raw then
        return map.desc or ""
      end
    end
  ]],
    lhs
  )
end

local function press(keys)
  req("nvim_input", keys)
end

--- キーの結果の通知を待つ。起動直後は、ほかのプラグインの通知も届く
---@return string
local function wait_note()
  local note
  wait("notification", function()
    note = vim.iter(lua("return T.notes")):find(function(text)
      return text:find("^Added ")
        or text:find("^No imports added")
        or text:find("^No matching")
        or text:find("^No language server")
    end)
    return note ~= nil
  end)
  return note
end

local uri = vim.uri and vim.uri.from_fname or vim.uri_from_fname -- nightly は後者を廃止予定にした
local TESTS = {} ---@type { [1]: string, [2]: fun() }[]
local function test(name, fn)
  TESTS[#TESTS + 1] = { name, fn }
end

-- 名前 → 候補。Create だけの名前は、import 以外の操作しか持たない
local NAMES = {
  One = { "import a.One" },
  Two = { "import a.Two", "import b.Two" },
  Three = { "import a.Three", "import b.Three", "import c.Three" },
  Solo = { "import a.Solo" },
  None = {},
}

--- 期待する import の集合
local function expected(body, picks)
  local want, text = {}, " " .. table.concat(body, " ") .. " "
  for name, imports in pairs(NAMES) do
    if text:find("%W" .. name .. "%W") then
      want[#want + 1] = #imports == 1 and imports[1] or imports[picks[name] or 0]
    end
  end
  table.sort(want)
  return want
end

local function check_imports(body, picks, spec)
  open(body, vim.tbl_extend("force", { names = NAMES }, spec or {}))
  lua("T.picks = ...", picks)
  local want = expected(body, picks)
  local under = req("nvim_get_current_line")
  press("<Space>ci")
  wait_note()
  local got = lines()
  local imports = {}
  while got[1] and got[1]:find("^import ") do
    imports[#imports + 1] = table.remove(got, 1)
  end
  table.sort(imports)
  same(imports, want, "I1, I2 imports")
  same(got, body, "I3, I4 other lines")
  same(req("nvim_get_current_line"), under, "I4 cursor line")
  if #want > 0 then
    press("u")
    wait("I5 undo", function()
      return vim.deep_equal(lines(), body)
    end)
  end
end

math.randomseed(1)
local words = vim.tbl_keys(NAMES)
table.sort(words)
for _, via in ipairs({ "edit", "resolve" }) do
  for i = 1, 8 do
    local body = {}
    for _ = 1, math.random(1, 6) do
      local line = { "x" }
      for _ = 1, math.random(0, 3) do
        line[#line + 1] = words[math.random(#words)]
      end
      body[#body + 1] = table.concat(line, " ")
    end
    body[#body + 1] = "last " .. i
    local picks = { Two = math.random(0, 2), Three = math.random(0, 3) }
    test(("I1-I5 random %s %d"):format(via, i), function()
      check_imports(body, picks, { via = via, empty_after_change = i % 2 == 0 })
    end)
  end
end
for _, name in ipairs({ "clangd", "other_clangd" }) do
  test("I1 " .. name .. " without quick fixes falls back to completion", function()
    local spec = { name = name, info = "clangd", via = "completion" }
    check_imports({ "x One", "ns::Solo a", "x Two", "end" }, { Two = 2 }, spec)
    check_imports({ "x ? One:y", "Solo::npos:", "end" }, {}, spec)
  end)
end
test("I3 other servers do not fall back to completion", function()
  open({ "x One", "end" }, { names = NAMES, via = "completion" })
  press("<Space>ci")
  wait_note()
  same(lines(), { "x One", "end" }, "lines")
end)
test("I6 input works while waiting, and an edit stops it", function()
  open({ "x One", "end" }, { names = NAMES, delay = 1000 })
  press("<Space>ci")
  vim.wait(100)
  press("oy<Esc>")
  wait("input", function()
    return vim.deep_equal(lines(), { "x One", "end", "y" })
  end)
  same(lua("return #T.seen"), 0, "answers before the input")
  wait_note()
  vim.wait(1500)
  same(lines(), { "x One", "end", "y" }, "lines")
end)
for what, command in pairs({ closing = "bwipeout!", ["deleting lines in"] = "%delete _" }) do
  test(("I6 %s the buffer while waiting stops it"):format(what), function()
    open({ "x One", "x Solo", "end" }, { names = NAMES, delay = 200, via = "resolve" })
    lua([[vim.v.errmsg = ""]])
    press("<Space>ci")
    vim.wait(100)
    req("nvim_command", command)
    same(wait_note(), "No imports added (stopped: buffer changed)", "note")
    vim.wait(600)
    if what ~= "closing" then
      same(lines(), { "" }, "lines")
    end
    same(lua("return vim.v.errmsg"), "", "errmsg")
  end)
end
test("I4 the edits go to the buffer where it started", function()
  open({ "x One", "x Solo", "end" }, { names = NAMES, delay = 100 })
  local buf = req("nvim_get_current_buf")
  press("<Space>ci")
  vim.wait(50)
  req("nvim_command", "new | call setline(1, 'other')")
  wait_note()
  same(lines(), { "other" }, "other buffer")
  local got = req("nvim_buf_get_lines", buf, 0, -1, false)
  table.sort(got)
  same(got, { "end", "import a.One", "import a.Solo", "x One", "x Solo" }, "lines")
  req("nvim_command", "close!")
  press("u")
  wait("I5 undo", function()
    return vim.deep_equal(lines(), { "x One", "x Solo", "end" })
  end)
end)
test("I7 a silent server does not block the next run", function()
  open({ "One Solo", "end" }, { names = NAMES, silent = "textDocument/codeAction" })
  press("<Space>ci")
  wait_note() -- 名前の数だけ待つと、WAIT_MS を超える
  same(lines(), { "One Solo", "end" }, "lines")
  check_imports({ "x One", "end" }, {})
end)

--- 開いている浮動窓の中身
local function floats()
  return lua([[
    local out = {}
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        vim.list_extend(out, vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false))
      end
    end
    return table.concat(out, "\n")]])
end
for _, key in ipairs({ "<Space>ca", "<M-CR>" }) do
  test("C1 " .. key .. " lists actions", function()
    open({ "One x", "end" }, { names = NAMES })
    press("gg")
    press(key)
    wait("list", function()
      return floats():find("import a.One", 1, true) ~= nil
    end)
    press("q")
  end)
  test("C1 " .. key .. " passes the selected range", function()
    open({ "One x", "One y", "end" }, { names = NAMES })
    press("ggVj")
    press(key)
    wait("request", function()
      return lua("return #T.seen") > 0
    end)
    local range = lua("return T.seen[1].range")
    same({ range.start.line, range["end"].line }, { 0, 1 }, "range")
    press("<Esc>q<Esc>")
  end)
end

for key, kinds in pairs({
  ["<Space>co"] = { "source.organizeImports", "source.fixAll" },
  ["<Space>cf"] = { "source.fixAll", "source.organizeImports" },
}) do
  test("C2 " .. key .. " applies " .. kinds[1], function()
    open({ "x", "end" }, { names = NAMES, source = kinds })
    press(key)
    wait("edit", function()
      return lines()[1] == kinds[1]
    end)
    same(lua("return T.asked"), {}, "asked")
  end)
end
test("C2 <Space>co uses ruff in Python", function()
  open({ "x", "end" }, { names = NAMES, source = { "source.organizeImports", "source.organizeImports.ruff" } })
  lua([[vim.cmd("noautocmd setlocal filetype=python")]])
  press("<Space>co")
  wait("edit", function()
    return lines()[1] == "source.organizeImports.ruff"
  end)
  same(lua("return T.asked"), {}, "asked")
end)

for _, key in ipairs({ "<Space>ca", "<M-CR>", "<Space>ci", "<Space>co", "<Space>cf", "<Space>cr" }) do
  test("C3 " .. key .. " without a server", function()
    open({ "x One", "end" })
    lua([[vim.v.errmsg = ""]])
    press(key)
    wait_note()
    same(lua("return vim.v.errmsg"), "", "errmsg")
    same(lines(), { "x One", "end" }, "lines")
  end)
end

for _, name in ipairs({ "clangd", "other_clangd" }) do
  test("C4 <Space>ch switches between header and source with " .. name, function()
    write(tmp .. "/" .. name .. "/a.h", "int f();\n")
    write(tmp .. "/" .. name .. "/a.cpp", "int f() { return 1; }\n")
    open({ "x" })
    same(buffer_key("<Space>ch"), vim.NIL, "outside C++")
    lua(
      [[require("lazy").load({ plugins = { "nvim-lspconfig" } }); vim.cmd("noautocmd edit " .. ...)]],
      tmp .. "/" .. name .. "/a.cpp"
    )
    lua("T.serve(...)", { name = name, info = "clangd", names = NAMES, other = uri(tmp .. "/" .. name .. "/a.h") })
    wait("mapping", function()
      return buffer_key("<Space>ch") ~= vim.NIL
    end)
    press("<Space>ch")
    wait("header", function()
      return vim.fs.normalize(req("nvim_buf_get_name", 0)) == vim.fs.normalize(tmp .. "/" .. name .. "/a.h")
    end)
  end)
end
test("C4 <Space>ch without a counterpart", function()
  open({ "x One", "end" }, { name = "clangd", info = "clangd", names = NAMES })
  press("<Space>ch")
  same(wait_note(), "No matching header or source", "note")
end)

local function git_in(dir, ...)
  local out = vim.system({ "git", "-c", "user.name=t", "-c", "user.email=t@example.com", ... }, { cwd = dir }):wait()
  assert(out.code == 0, out.stderr)
end
local function git(...)
  git_in(tmp .. "/g", ...)
end
test("H1, H2 git hunks", function()
  local text = {}
  for i = 1, 30 do
    text[i] = "line " .. i
  end
  write(tmp .. "/g/a.conf", table.concat(text, "\n") .. "\n")
  git("init", "-q")
  git("add", ".")
  git("commit", "-qm", "a")
  text[5], text[20] = "changed 5", "changed 20"
  write(tmp .. "/g/a.conf", table.concat(text, "\n") .. "\n")
  open({ "x" })
  lua("vim.cmd.edit(...)", tmp .. "/g/a.conf")
  wait("gitsigns", function()
    return lua([[local s = vim.b.gitsigns_status_dict; return s ~= nil and s.changed == 2]])
  end)
  local function row()
    return req("nvim_win_get_cursor", 0)[1]
  end
  press("gg]h")
  wait("next hunk", function()
    return row() == 5
  end)
  press("]h")
  wait("next hunk", function()
    return row() == 20
  end)
  press("[h")
  wait("previous hunk", function()
    return row() == 5
  end)
  press("<Space>gr")
  wait("reset", function()
    return lines()[5] == "line 5"
  end)
  same(lines()[20], "changed 20", "other hunk")
  for _, lhs in ipairs({ "g]", "g[", "gu", "gp", "gh" }) do
    same(buffer_key(lhs), vim.NIL, lhs)
  end
  for _, lhs in ipairs({ "]h", "[h", "<Space>gr", "<Space>gp", "<Space>gh" }) do
    assert(tostring(buffer_key(lhs)):find("git"), lhs .. " has no desc")
  end
end)

test("H3 <Space>gb opens Git blame", function()
  local dir = tmp .. "/blame"
  write(dir .. "/a.conf", "line 1\n")
  git_in(dir, "init", "-q")
  git_in(dir, "add", ".")
  git_in(dir, "commit", "-qm", "a")
  open({ "x" })
  lua("vim.cmd.edit(...)", dir .. "/a.conf")
  same(lua([[return vim.fn.maparg("<leader>gb", "n", false, true).desc]]), "Git blame", "desc")
  local function blame_windows()
    return lua([[
      return #vim.tbl_filter(function(win)
        return vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "fugitiveblame"
      end, vim.api.nvim_list_wins())
    ]])
  end
  press("<Space>gb")
  wait("blame window", function()
    return blame_windows() == 1
  end)
  -- blame の窓には winfixbuf が付くので、only で残さずに閉じる
  lua([[
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "fugitiveblame" then
        vim.api.nvim_win_close(win, true)
      end
    end
  ]])
end)

test("B1 <Space>b toggles a breakpoint before nvim-dap is loaded", function()
  open({ "a", "b" })
  same(lua([[return package.loaded.dap ~= nil]]), false, "nvim-dap loaded before the key")
  local function count()
    -- require で読み込むと、キーの割り当てが無くても nvim-dap が読み込まれてしまう
    return lua([[
      local breakpoints = package.loaded["dap.breakpoints"]
      return breakpoints and #(breakpoints.get()[vim.api.nvim_get_current_buf()] or {}) or -1
    ]])
  end
  press("<Space>b")
  wait("breakpoint set", function()
    return count() == 1
  end)
  same(lua([[return vim.fn.maparg("<leader>b", "n", false, true).desc]]), "Toggle Breakpoint", "desc")
  press("<Space>b")
  wait("breakpoint removed", function()
    return count() == 0
  end)
end)

-- セッションを読み込むと、ほかのテストのバッファが消えるので、最後に置く
test("N1 absolute line numbers, also from an old session", function()
  open({ "a" })
  same(lua("return { vim.wo.number, vim.wo.relativenumber }"), { true, false }, "number, relativenumber")
  local session = tmp .. "/session.vim"
  lua(
    [[
    vim.cmd("silent! tabonly | silent! only") -- ほかのテストの窓を、セッションに入れない
    vim.bo.modified = false -- 未保存のバッファがあると、セッションの読み込みが止まる
    vim.wo.relativenumber = true
    vim.cmd("mksession! " .. vim.fn.fnameescape(...))
    vim.wo.relativenumber = false
  ]],
    session
  )
  assert(
    table.concat(vim.fn.readfile(session), "\n"):find("setlocal relativenumber"),
    "the session has no relativenumber"
  )
  lua("vim.cmd.source(vim.fn.fnameescape(...))", session)
  same(lua("return vim.wo.relativenumber"), false, "relativenumber after the session")
end)

req("nvim_ui_attach", 120, 40, { rgb = true })
vim.wait(1500) -- VeryLazy の後まで
local only, failed, ran = vim.env.NVIM_CODE_TEST_ONLY, 0, 0
for _, t in ipairs(TESTS) do
  if not only or t[1]:find(only, 1, true) then
    ran = ran + 1
    local ok, err = pcall(t[2])
    if not ok then
      failed = failed + 1
      io.write(("FAIL %s: %s\n"):format(t[1], err))
    end
  end
end
vim.fn.jobstop(chan)
io.write(("%d passed, %d failed\n"):format(ran - failed, failed))
os.exit(failed == 0 and 0 or 1)
