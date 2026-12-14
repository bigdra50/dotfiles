-- 言語ごとの設定の性質を確かめる。実行: nvim -l scripts/nvim-lang-test.lua
--
-- 性質
--   P1 引数なしで起動したとき、言語専用プラグインと言語サーバーの数は 0。起動後の先読みが終わっても変わらない
--   P2 ある言語のファイルを開いたとき、ほかの言語の専用プラグインは読み込まれない
--   P3 attach する言語サーバーは、期待する集合に等しい。実行ファイルが無いものは期待から外す
--   P4 外部ツールが PATH に 1 つも無くても、WARN 以上の通知とエラーは出ない。Mason のツールだけがある場合も、それも無い場合も成り立つ
--   P5 設定ファイルの無いプロジェクトでは、Web 系、データ、C++、シェルのファイルを保存しても内容は変わらない
--   P6 filetype は期待どおりに決まる
--   P7 Biome の設定があるプロジェクトで選ぶフォーマッタは、Biome が対応する filetype では biome、ほかでは prettier
--   P8 上の階層に .venv があるプロジェクトでは、basedpyright に .venv の Python を渡す。無ければ渡さない
--   P9 フローティングウィンドウの枠と中身の背景は、どのプラグインでも同じ不透明な色
--   P10 C# の字下げは 4 文字。.editorconfig に幅があればその値。filetype を付け直した後と、2 文字で保存したセッションを開いた後も変わらない
--
-- 前提: プラグインは導入済み。言語サーバーは WAIT_MS 以内に attach する
local WAIT_MS = tonumber(vim.env.NVIM_LANG_TEST_WAIT or "15000")
local CONFIG = vim.env.XDG_CONFIG_HOME and vim.env.XDG_CONFIG_HOME .. "/nvim" or vim.fn.expand("~/.config/nvim")

-- 専用プラグインの持ち主。設定の書き方に依らず判定できるよう、名前で持つ
local OWNER = {
  ["crates.nvim"] = "rust",
  ["go.nvim"] = "go",
  ["guihua.lua"] = "go",
  ["haskell-tools.nvim"] = "haskell",
  ["markdown-preview.nvim"] = "markdown",
  ["roslyn.nvim"] = "cs",
  ["rustaceanvim"] = "rust",
  ["vim-pug"] = "pug",
  ["vivify.vim"] = "markdown",
  ["xcodebuild.nvim"] = "swift",
}

---@class Case
---@field file string
---@field text string
---@field ft string
---@field lang? string 専用プラグインの持ち主
---@field lsp? table<string, string> サーバー名 → 要る実行ファイル
---@field extra? table<string, string> 一緒に置くファイル
---@field python? string|false P8 で期待する Python。プロジェクトからの相対パスで、false は渡さないこと
---@field fmt? string[] P7 で期待するフォーマッタ
---@field indent? integer P10 で期待する字下げの幅
---@field unformatted? boolean P5 の対象。text は整形すると変わる内容にする

local cargo = '[package]\nname = "s"\nversion = "0.1.0"\nedition = "2021"\n'
local venv_python = vim.fn.has("win32") == 1 and ".venv/Scripts/python.exe" or ".venv/bin/python"
---@type table<string, Case>
local CASES = {
  ts = { file = "a.ts", text = "const   a = {b:1}\n", ft = "typescript", lsp = { tsc = "tsc" }, unformatted = true },
  tsx = {
    file = "a.tsx",
    text = "const   a = <p/>\n",
    ft = "typescriptreact",
    lsp = { tsc = "tsc" },
    unformatted = true,
  },
  js = { file = "a.js", text = "const   a = {b:1}\n", ft = "javascript", lsp = { tsc = "tsc" }, unformatted = true },
  html = {
    file = "a.html",
    text = "<p>a</p>\n\n\n<p>b</p>\n",
    ft = "html",
    lsp = { html = "vscode-html-language-server" },
    unformatted = true,
  },
  css = {
    file = "a.css",
    text = "a{color:red}\n",
    ft = "css",
    lsp = { cssls = "vscode-css-language-server" },
    unformatted = true,
  },
  json = {
    file = "a.json",
    text = '{"a":1,\n\n"b":2}\n',
    ft = "json",
    lsp = { jsonls = "vscode-json-language-server" },
    unformatted = true,
  },
  upm = {
    file = "Packages/manifest.json",
    text = '{"dependencies":{}}\n',
    ft = "json",
    lsp = { jsonls = "vscode-json-language-server", upm_lsp = "npx" },
  },
  yaml = {
    file = "a.yaml",
    text = "a:   1\nb:     [1,2]\n",
    ft = "yaml",
    lsp = { yamlls = "yaml-language-server" },
    unformatted = true,
  },
  toml = { file = "a.toml", text = "a   =   1\n", ft = "toml", lsp = { tombi = "tombi" }, unformatted = true },
  xml = { file = "a.xml", text = "<a><b>1</b></a>\n", ft = "xml", lsp = { lemminx = "lemminx" }, unformatted = true },
  md = {
    file = "a.md",
    text = "# a\n\n* b\n",
    ft = "markdown",
    lang = "markdown",
    lsp = { marksman = "marksman" },
    unformatted = true,
  },
  sh = {
    file = "a.sh",
    text = "#!/bin/bash\nif true; then\necho a\nfi\n",
    ft = "sh",
    lsp = { bashls = "bash-language-server" },
    unformatted = true,
  },
  py = {
    file = "a.py",
    text = "import os\n",
    ft = "python",
    lsp = { basedpyright = "basedpyright-langserver", ruff = "ruff" },
    python = false,
  },
  -- uv のワークスペース。basedpyright の root は packages/a、.venv はその上にある
  py_venv = {
    file = "packages/a/a.py",
    text = "import os\n",
    ft = "python",
    lsp = { basedpyright = "basedpyright-langserver", ruff = "ruff" },
    extra = {
      ["packages/a/pyproject.toml"] = '[project]\nname = "a"\nversion = "0"\n',
      [venv_python] = "",
    },
    python = venv_python,
  },
  lua = { file = "a.lua", text = "local a = 1\n", ft = "lua", lsp = { lua_ls = "lua-language-server" } },
  go = {
    file = "a.go",
    text = "package main\n",
    ft = "go",
    lang = "go",
    lsp = { gopls = "gopls" },
    extra = { ["go.mod"] = "module s\n" },
  },
  cpp = { file = "a.cpp", text = "int  main( ){}\n", ft = "cpp", lsp = { clangd = "clangd" }, unformatted = true },
  cmake = {
    file = "CMakeLists.txt",
    text = "project(  s )\n",
    ft = "cmake",
    lsp = { neocmake = "neocmakelsp" },
    unformatted = true,
  },
  docker = { file = "Dockerfile", text = "FROM alpine\n", ft = "dockerfile", lsp = { dockerls = "docker-langserver" } },
  rust = {
    file = "src/main.rs",
    text = "fn main() {}\n",
    ft = "rust",
    lang = "rust",
    lsp = { ["rust-analyzer"] = "rust-analyzer" },
    extra = { ["Cargo.toml"] = cargo },
  },
  haskell = {
    file = "Main.hs",
    text = "main :: IO ()\nmain = pure ()\n",
    ft = "haskell",
    lang = "haskell",
    lsp = { ["haskell-tools.nvim"] = "haskell-language-server-wrapper" },
  },
  swift = {
    file = "a.swift",
    text = "let a = 1\n",
    ft = "swift",
    lang = "swift",
    lsp = { sourcekit = "sourcekit-lsp" },
  },
  cs = {
    file = "a.cs",
    text = "class A { }\n",
    ft = "cs",
    lang = "cs",
    lsp = { roslyn = "roslyn-language-server" },
    extra = { ["a.csproj"] = '<Project Sdk="Microsoft.NET.Sdk"></Project>\n' },
    indent = 4,
  },
  cs_editorconfig = {
    file = "a.cs",
    text = "class A { }\n",
    ft = "cs",
    lang = "cs",
    lsp = { roslyn = "roslyn-language-server" },
    extra = {
      ["a.csproj"] = '<Project Sdk="Microsoft.NET.Sdk"></Project>\n',
      [".editorconfig"] = "root = true\n[*.cs]\nindent_style = space\nindent_size = 3\n",
    },
    indent = 3,
  },
  scad = { file = "a.scad", text = "cube(1);\n", ft = "openscad", lsp = { openscad_lsp = "openscad-lsp" } },
  shader = { file = "a.shader", text = 'Shader "A" {}\n', ft = "shaderlab" },
  godot = { file = "a.shader", text = "shader_type spatial;\n", ft = "gdshader", extra = { ["project.godot"] = "" } },
  cginc = { file = "a.cginc", text = "float a;\n", ft = "hlsl" },
  uxml = { file = "a.uxml", text = "<a/>\n", ft = "xml", lsp = { lemminx = "lemminx" } },
  uss = { file = "a.uss", text = ".a { color: red; }\n", ft = "uss", lsp = { cssls = "vscode-css-language-server" } },
  -- TypeScript 5 以前のプロジェクトには、そのプロジェクトの版で動くサーバーが attach する
  ts5 = {
    file = "a.ts",
    text = "const a = 1\n",
    ft = "typescript",
    lsp = { vtsls = "vtsls" },
    extra = { ["node_modules/typescript/package.json"] = '{"name": "typescript", "version": "5.9.3"}\n' },
  },
  -- Tailwind を使うプロジェクトでは、そのサーバーも attach する
  tailwind = {
    file = "src/a.tsx",
    text = "const a = <p className='p-2' />\n",
    ft = "typescriptreact",
    lsp = { tsc = "tsc", tailwindcss = "tailwindcss-language-server" },
    extra = { ["package.json"] = '{"devDependencies":{"tailwindcss":"^4"}}\n' },
  },
  -- biome の設定があるのに実行ファイルが無いプロジェクト。tsc だけが attach し、エラーは出ない
  biome_missing = {
    file = "a.ts",
    text = "const a = 1\n",
    ft = "typescript",
    lsp = { tsc = "tsc" },
    extra = { ["biome.json"] = "{}\n" },
    fmt = { "biome" },
  },
  biome_html = {
    file = "a.html",
    text = "<p>a</p>\n",
    ft = "html",
    lsp = { html = "vscode-html-language-server" },
    extra = { ["biome.json"] = "{}\n" },
    fmt = { "prettier" },
  },
  biome_less = {
    file = "a.less",
    text = "a{color:red}\n",
    ft = "less",
    lsp = { cssls = "vscode-css-language-server" },
    extra = { ["biome.json"] = "{}\n" },
    fmt = { "prettier" },
  },
}

local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
end

local PROBE = [==[
local out, want, wait, save = vim.env.PROBE_OUT, vim.json.decode(vim.env.PROBE_LSP), tonumber(vim.env.PROBE_WAIT), vim.env.PROBE_SAVE
local notes = {}
local notify = vim.notify
local function record(msg, level)
  if (level or vim.log.levels.INFO) >= vim.log.levels.WARN then notes[#notes + 1] = tostring(msg) end
end
vim.notify = function(msg, level, ...) record(msg, level) end
-- autocmd やタイマーの中のエラーは通知にならず、:messages だけに残る
local function errors()
  return vim.tbl_filter(function(line)
    return line:find("^E%d+:") or line:find("^Error") or line:find("stack traceback", 1, true)
  end, vim.split(vim.fn.execute("messages"), "\n"))
end
vim.schedule(function()
  if save == "1" then vim.bo.modified = true; vim.cmd("silent write") end
  local function names()
    local t = {}
    for _, c in ipairs(vim.lsp.get_clients()) do if next(c.attached_buffers) then t[#t + 1] = c.name end end
    table.sort(t); return t
  end
  vim.wait(wait, function() return #want > 0 and #names() >= #want end, 50)
  vim.wait(#want > 0 and 1500 or 800, function() return false end) -- 期待より多く attach しないことを見る
  local loaded = {}
  for name, p in pairs(require("lazy.core.config").plugins) do if p._.loaded then loaded[#loaded + 1] = name end end
  local fmt = {}
  if vim.env.PROBE_FMT == "1" then
    fmt = vim.tbl_map(function(f) return f.name or f end, require("conform").list_formatters_for_buffer(0))
  end
  local pyright = vim.lsp.get_clients({ name = "basedpyright" })[1]
  local python = pyright and vim.tbl_get(pyright.settings, "python", "pythonPath") or false
  local lsp, indent = names(), {} -- 下の %bwipeout は、サーバーも外す
  if vim.env.PROBE_INDENT == "1" then
    local function note(when) indent[when] = { vim.fn.shiftwidth(), vim.bo.tabstop } end
    note("opened")
    vim.bo.filetype = vim.bo.filetype
    note("filetype set again")
    vim.bo.shiftwidth, vim.bo.tabstop = 2, 2
    local session = vim.fn.getcwd() .. "/.session.vim"
    vim.cmd("mksession! " .. session .. " | silent %bwipeout! | silent source " .. session)
    note("session restored")
  end
  vim.fn.writefile({ vim.json.encode({ indent = indent, fmt = fmt, python = python, errors = errors(), ft = vim.bo.filetype, lsp = lsp, loaded = loaded, notes = notes, err = vim.v.errmsg }) }, out)
  vim.cmd("qall!")
end)
]==]

local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))
write(tmp .. "/probe.lua", PROBE)

--- mise の shim は、XDG の変数を変えると信頼済みの設定を見失う。元の場所を渡す
local function home(var, xdg, default)
  return vim.env[var] or (vim.env[xdg] or vim.fn.expand(default)) .. "/mise"
end

--- 子の nvim で開き、状態を返す
---@param name string
---@param case? Case nil なら引数なしで起動する
---@param opts? { path?: string, data?: string, save?: boolean, lsp?: string[] }
local function probe(name, case, opts)
  opts = opts or {}
  local dir = ("%s/%s-%d"):format(tmp, name, vim.uv.hrtime())
  vim.fn.mkdir(dir .. "/.git", "p")
  local args = { vim.v.progpath, "--headless", "-i", "NONE", "--cmd", "let g:auto_session_enabled = v:false" }
  if case then
    write(dir .. "/" .. case.file, case.text)
    for path, text in pairs(case.extra or {}) do
      write(dir .. "/" .. path, text)
    end
    table.insert(args, case.file)
  end
  vim.list_extend(args, { "-c", "luafile " .. tmp .. "/probe.lua" })
  local out = dir .. "/.probe.json"
  local job = vim.system(args, {
    cwd = dir,
    text = true,
    timeout = WAIT_MS + 30000,
    env = {
      PROBE_OUT = out,
      PROBE_LSP = vim.json.encode(opts.lsp or {}),
      PROBE_WAIT = tostring(WAIT_MS),
      PROBE_SAVE = opts.save and "1" or "0",
      PROBE_FMT = case and case.fmt and "1" or "0",
      PROBE_INDENT = case and case.indent and "1" or "0",
      PATH = opts.path,
      XDG_DATA_HOME = opts.data,
      -- 並列に起動した nvim が、普段のキャッシュと状態を書き合わないようにする
      XDG_CACHE_HOME = dir .. "/.cache",
      XDG_STATE_HOME = dir .. "/.state",
      MISE_CACHE_DIR = home("MISE_CACHE_DIR", "XDG_CACHE_HOME", "~/.cache"),
      MISE_STATE_DIR = home("MISE_STATE_DIR", "XDG_STATE_HOME", "~/.local/state"),
    },
  })
  -- 並列に待てるよう、呼び出し側のコルーチンへ制御を返す
  while not job:is_closing() do
    coroutine.yield()
  end
  local res = job:wait()
  local ok, lines = pcall(vim.fn.readfile, out)
  assert(ok, ("%s: no result from nvim (exit %d)\n%s"):format(name, res.code, res.stderr))
  local state = vim.json.decode(lines[1])
  state.dir = dir
  state.text = case and table.concat(vim.fn.readfile(dir .. "/" .. case.file), "\n") .. "\n"
  return state
end

local FLOATS = {
  "NormalFloat",
  "FloatBorder",
  "FloatTitle",
  "Pmenu",
  "BlinkCmpMenu",
  "BlinkCmpMenuBorder",
  "BlinkCmpDoc",
  "BlinkCmpDocBorder",
  "BlinkCmpSignatureHelp",
  "BlinkCmpSignatureHelpBorder",
  "KeyMenuNormal",
  "KeyMenuFloatBorder",
  "SnacksPicker",
  "SnacksPickerBorder",
  "SnacksPickerTitle",
  "SnacksNotifierInfo",
  "SnacksNotifierBorderInfo",
  "SnacksNotifierBorderWarn",
  "SnacksNotifierBorderError",
}

-- 先読みが終わり、Mason のツールの確認（起動の 3 秒後）がまだ始まらない時点
local WARM_MS = 2200

--- 端末をつないだときと同じ経路で開き、先読みの後の状態を返す。headless では UIEnter が来ず、先読みが動かない
---@param name string
---@param case? Case
local function probe_ui(name, case)
  local dir = ("%s/ui-%s-%d"):format(tmp, name, vim.uv.hrtime())
  vim.fn.mkdir(dir .. "/.git", "p")
  local args = { vim.v.progpath, "--embed", "-i", "NONE", "--cmd", "let g:auto_session_enabled = v:false" }
  if case then
    write(dir .. "/" .. case.file, case.text)
    table.insert(args, case.file)
  end
  local chan = vim.fn.jobstart(args, {
    rpc = true,
    cwd = dir,
    env = {
      XDG_STATE_HOME = dir .. "/.state",
      MISE_STATE_DIR = home("MISE_STATE_DIR", "XDG_STATE_HOME", "~/.local/state"),
    },
  })
  vim.rpcrequest(chan, "nvim_ui_attach", 120, 40, { rgb = true })
  local start = vim.uv.now()
  while vim.uv.now() - start < WARM_MS do
    coroutine.yield()
  end
  local state = vim.rpcrequest(
    chan,
    "nvim_exec_lua",
    [[
    local loaded, lsp = {}, {}
    for name, p in pairs(require("lazy.core.config").plugins) do if p._.loaded then loaded[#loaded + 1] = name end end
    for _, c in ipairs(vim.lsp.get_clients()) do lsp[#lsp + 1] = c.name end
    local messages = vim.fn.execute("messages")
    vim.cmd.new() -- ダッシュボードの窓では、その窓だけの色の割り当てが返る
    local float_bg = {}
    for _, name in ipairs(...) do
      float_bg[name] = vim.api.nvim_get_hl(0, { name = name, link = false }).bg or "none"
    end
    return { loaded = loaded, lsp = lsp, float_bg = float_bg, messages = messages }
    ]],
    { FLOATS }
  )
  vim.fn.jobstop(chan)
  return state
end

local failed, passed = 0, 0
local function check(id, ok, detail)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    io.write(("FAIL %s: %s\n"):format(id, detail))
  end
end

local function foreign(loaded, lang)
  return vim.tbl_filter(function(name)
    return OWNER[name] ~= nil and OWNER[name] ~= lang
  end, loaded)
end

-- Mason のツールは設定が PATH に加えるので、判定にも含める
local mason = vim.fn.stdpath("data") .. "/mason/bin"
vim.env.PATH = mason .. (vim.fn.has("win32") == 1 and ";" or ":") .. vim.env.PATH

local only = vim.env.NVIM_LANG_TEST_ONLY and vim.split(vim.env.NVIM_LANG_TEST_ONLY, ",")

-- nvim 自身と git、シェルだけが見える PATH。言語のツールは 1 つも無い
local bin = tmp .. "/bin"
vim.fn.mkdir(bin, "p")
for _, exe in ipairs({ "git", "sh", "bash", "uname" }) do
  vim.uv.fs_symlink(vim.fn.exepath(exe), bin .. "/" .. exe)
end

-- プラグインとパーサーだけがあり、Mason のツールが無い data ディレクトリ
local data = tmp .. "/data"
vim.fn.mkdir(data .. "/nvim", "p")
for _, name in ipairs({ "lazy", "site" }) do
  vim.uv.fs_symlink(vim.fn.stdpath("data") .. "/" .. name, data .. "/nvim/" .. name)
end

---@param name string
local function run(name)
  if name == "bare" then
    local state = probe(name)
    local langs = foreign(state.loaded)
    check("P1 plugins", #langs == 0, "loaded at startup: " .. table.concat(langs, ", "))
    check("P1 servers", #state.lsp == 0, table.concat(state.lsp, ", "))
    local ui = probe_ui(name)
    langs = foreign(ui.loaded)
    check("P1 plugins (after warmup)", #langs == 0, "loaded: " .. table.concat(langs, ", "))
    check("P1 servers (after warmup)", #ui.lsp == 0, table.concat(ui.lsp, ", "))
    check("P1 errors (after warmup)", not ui.messages:find("Error", 1, true), ui.messages)
    local want = ui.float_bg.NormalFloat
    local odd = vim.tbl_filter(function(group)
      return ui.float_bg[group] == "none" or ui.float_bg[group] ~= want
    end, FLOATS)
    check("P9 float background", #odd == 0, table.concat(odd, ", "))
    check("warmup ran", vim.list_contains(ui.loaded, "blink.cmp"), "blink.cmp is not loaded")
    return
  end
  local case = CASES[name]
  local want = {}
  for server, exe in pairs(case.lsp or {}) do
    if vim.fn.executable(exe) == 1 then
      want[#want + 1] = server
    end
  end
  table.sort(want)
  local state = probe(name, case, { lsp = want, save = case.unformatted })
  local others = foreign(state.loaded, case.lang)
  check("P2 " .. name, #others == 0, "also loaded: " .. table.concat(others, ", "))
  check(
    "P3 " .. name,
    vim.deep_equal(state.lsp, want),
    ("expected {%s}, got {%s}"):format(table.concat(want, ", "), table.concat(state.lsp, ", "))
  )
  check("P6 " .. name, state.ft == case.ft, ("expected %s, got %s"):format(case.ft, state.ft))
  check("notify " .. name, #state.notes == 0, table.concat(state.notes, " | "))
  check("errors " .. name, #state.errors == 0, table.concat(state.errors, " | "))
  if case.lang then
    local after = foreign(probe_ui(name, case).loaded, case.lang)
    check(("P2 %s (after warmup)"):format(name), #after == 0, "also loaded: " .. table.concat(after, ", "))
  end
  if case.python ~= nil and vim.list_contains(state.lsp, "basedpyright") then
    local python = case.python and state.dir .. "/" .. case.python
    check("P8 " .. name, state.python == python, ("expected %s, got %s"):format(python, state.python))
  end
  for when, got in pairs(case.indent and state.indent or {}) do
    check(("P10 %s (%s)"):format(name, when), vim.deep_equal(got, { case.indent, case.indent }), vim.inspect(got))
  end
  if case.fmt then
    check("P7 " .. name, vim.deep_equal(state.fmt, case.fmt), "chose " .. table.concat(state.fmt, ", "))
  end
  if case.unformatted then
    check("P5 " .. name, state.text == case.text, "rewritten on save:\n" .. state.text)
  end
  if vim.fn.has("win32") == 0 then
    for label, data_home in pairs({ ["Mason only"] = false, ["no tools"] = data }) do
      local empty = probe(name, case, { path = bin, data = data_home or nil, save = case.unformatted })
      local problems = vim.list_extend(empty.notes, empty.errors)
      check(("P4 %s (%s)"):format(name, label), #problems == 0, table.concat(problems, " | "))
    end
  end
end

-- 多すぎると言語サーバーの起動が競合し、待ち時間に収まらない
local PARALLEL = 4
local queue = vim.tbl_filter(function(name)
  return not only or vim.tbl_contains(only, name)
end, vim.list_extend({ "bare" }, vim.fn.sort(vim.tbl_keys(CASES))))
local running = {}
while #queue > 0 or next(running) do
  while #queue > 0 and vim.tbl_count(running) < PARALLEL do
    local name = table.remove(queue, 1)
    running[name] = coroutine.create(run)
  end
  for name, co in pairs(running) do
    local ok, err = coroutine.resume(co, name)
    if not ok then
      check("run " .. name, false, tostring(err))
    end
    if coroutine.status(co) == "dead" then
      running[name] = nil
    end
  end
  vim.wait(20)
end

vim.fn.delete(tmp, "rf")
io.write(("%d passed, %d failed (%s)\n"):format(passed, failed, CONFIG))
os.exit(failed == 0 and 0 or 1)
