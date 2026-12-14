-- jev-lint での判定（<leader>cj）の性質を確かめる。実行: nvim -l scripts/nvim-jev-test.lua
--
-- 性質
--   J1 指摘は、その行の診断になる。もう一度判定すると、前の指摘と入れ替わる
--   J2 判定を起動するのはキーを押したときだけ。開く、保存するだけでは起動しない
--   J3 リポジトリごとに 1 回、送信してよいかを尋ねる。断れば起動せず、次に押したときにまた尋ねる
--   J4 渡すのはファイル名だけで、絶対パスは渡さない
--   J5 未保存の変更があるバッファ、C++ でないバッファ、ファイルの無いバッファでは起動せず、理由を知らせる
--   J6 待っている間も編集できる。その間に変わったバッファには、結果を付けずに知らせる
--   J7 判定中のバッファでもう一度押しても、2 つ目は起動しない
--   J8 指摘なしと知らせるのは、すべての関数を判定できたときだけ。対象が無い、一部が失敗、出力が壊れた場合は、そう知らせる
--   J9 jev-lint の無いマシンでは、エラーを出さずに知らせる
--
-- 前提: プラグインは導入済み。ghq と jev-lint は偽物に置き換えるので、通信しない
local WAIT_MS = 8000
local tmp = assert(vim.uv.fs_realpath(vim.fs.dirname(vim.fn.tempname())))

local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "w"))
  file:write(text)
  file:close()
end

-- 偽の jev-lint。呼ばれ方を calls に残し、reply の内容を返す。hold がある間は待つ
write(
  tmp .. "/fork/dist/cli.js",
  ([[
const fs = require("fs"), dir = %q;
fs.appendFileSync(dir + "/calls", JSON.stringify({ cwd: process.cwd(), args: process.argv.slice(2) }) + "\n");
(function answer() {
  if (fs.existsSync(dir + "/hold")) return setTimeout(answer, 20);
  const r = JSON.parse(fs.readFileSync(dir + "/reply", "utf8"));
  process.stderr.write(r.err || "");
  process.stdout.write(typeof r.out === "string" ? r.out : JSON.stringify(r.out));
  process.exitCode = r.code;
})();
]]):format(tmp)
)
write(tmp .. "/bin/ghq", "#!/bin/sh\n[ -f '" .. tmp .. "/no-fork' ] || echo '" .. tmp .. "/fork'\n")
vim.uv.fs_chmod(tmp .. "/bin/ghq", 493)

local chan = vim.fn.jobstart(
  { vim.v.progpath, "--embed", "-n", "-i", "NONE", "--cmd", "let g:auto_session_enabled = v:false" },
  {
    rpc = true,
    cwd = tmp,
    env = {
      PATH = tmp .. "/bin:" .. vim.env.PATH,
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
local function same(got, want, what)
  assert(vim.deep_equal(got, want), ("%s: expected %s, got %s"):format(what, vim.inspect(want), vim.inspect(got)))
end
local function calls()
  local file = io.open(tmp .. "/calls")
  if not file then
    return {}
  end
  local text = file:read("*a")
  file:close()
  return vim.tbl_map(vim.json.decode, vim.split(text, "\n", { trimempty = true }))
end
local function reply(spec)
  write(tmp .. "/reply", vim.json.encode(spec))
end
local function result(findings, stats, errors)
  return {
    findings = findings,
    stats = vim.tbl_extend("force", { subjects = 2, missing = 0 }, stats or {}),
    errors = errors or vim.empty_dict(),
  }
end
local function finding(line)
  return { rule = "cpp-fn-name-promises", line = line, value = 0.9, message = "wrong name" }
end

lua([==[
  package.loaded["mason-tool-installer"] = { run_on_start = function() end }
  _G.T = { notes = {}, answer = 1, asked = 0 }
  function T.stub()
    vim.notify = function(msg) table.insert(T.notes, msg) end
    vim.fn.confirm = function() T.asked = T.asked + 1 return T.answer end
  end
]==])
req("nvim_ui_attach", 120, 40, {})
wait("startup", function()
  return lua("return vim.v.vim_did_enter == 1")
end)
vim.wait(300)
lua("T.stub()")

local function open(path, text)
  req("nvim_command", "silent! %bwipeout!") -- 未保存のまま残ったバッファがあると、開き直すときに確認を求められて止まる
  write(path, text)
  req("nvim_command", "silent edit! " .. path)
  lua("T.stub(); T.notes = {}")
end
local function press()
  req("nvim_input", "<Space>cj")
end
local function noted(pattern)
  wait("notification " .. pattern, function()
    return lua("local p = ... return vim.iter(T.notes):any(function(n) return n:find(p) ~= nil end)", pattern)
  end)
  lua("T.notes = {}")
end
local function found()
  return lua([[return vim.tbl_map(function(d) return { d.lnum + 1, d.source, d.code } end,
    vim.tbl_filter(function(d) return d.source == "jev" end, vim.diagnostic.get(0)))]])
end

local SOURCE = "int one() { return 1; }\nint two() { return 3; }\n"
local a = tmp .. "/repo-a/src/a.cpp"
vim.fn.mkdir(tmp .. "/repo-a/.git", "p")
vim.fn.mkdir(tmp .. "/repo-b/.git", "p")

local cases = {
  {
    "J2 opening and saving do not start a check",
    function()
      reply({ code = 1, out = result({ finding(2) }) })
      open(a, SOURCE)
      req("nvim_command", "silent write")
      vim.wait(500)
      same(calls(), {}, "calls")
    end,
  },
  {
    "J3 declining sends nothing and asks again",
    function()
      lua("T.answer = 2")
      press()
      wait("question", function()
        return lua("return T.asked") == 1
      end)
      vim.wait(300)
      same(calls(), {}, "calls")
      lua("T.answer = 1")
    end,
  },
  {
    "J1 J4 a finding becomes a diagnostic, and only the file name is passed",
    function()
      press()
      noted("1 finding")
      same(found(), { { 2, "jev", "cpp-fn-name-promises" } }, "diagnostics")
      local call = calls()[1]
      same(call.cwd, tmp .. "/repo-a/src", "cwd")
      assert(vim.list_contains(call.args, "./a.cpp"), "file name is missing")
      assert(not vim.iter(call.args):any(function(x)
        return x:find("repo-a", 1, true) ~= nil
      end), "a path was passed")
    end,
  },
  {
    "J1 J3 the next check replaces the findings without asking",
    function()
      reply({ code = 0, out = result({}) })
      press()
      noted("No findings")
      same(found(), {}, "diagnostics")
      same(lua("return T.asked"), 2, "questions")
    end,
  },
  {
    "J3 another repository asks again",
    function()
      open(tmp .. "/repo-b/b.cpp", SOURCE)
      press()
      noted("No findings")
      same(lua("return T.asked"), 3, "questions")
    end,
  },
  {
    "J5 unsaved, other filetypes and unnamed buffers start nothing",
    function()
      local before = #calls()
      open(a, SOURCE)
      req("nvim_buf_set_lines", 0, 0, 0, false, { "// edit" })
      press()
      noted("[Ss]ave")
      open(tmp .. "/repo-a/x.txt", "x\n")
      press()
      noted("No jev%-lint rule")
      req("nvim_command", "enew! | setfiletype cpp")
      press()
      noted("[Ss]ave")
      same(#calls(), before, "calls")
    end,
  },
  {
    "J6 J7 the buffer stays editable, a second press starts nothing, and a stale result is dropped",
    function()
      reply({ code = 1, out = result({ finding(2) }) })
      write(tmp .. "/hold", "")
      open(a, SOURCE)
      local before = #calls()
      press()
      wait("start", function()
        return #calls() == before + 1
      end)
      press()
      noted("[Aa]lready")
      req("nvim_buf_set_lines", 0, 0, 0, false, { "// edit" })
      same(req("nvim_buf_get_lines", 0, 0, 1, false), { "// edit" }, "first line")
      os.remove(tmp .. "/hold")
      noted("changed")
      same(found(), {}, "diagnostics")
      same(#calls(), before + 1, "calls")
    end,
  },
  {
    "J8 an incomplete check never reads as clean",
    function()
      open(a, SOURCE)
      for _, c in ipairs({
        { { code = 0, out = result({}, { subjects = 0 }) }, "No functions" },
        { { code = 3, out = result({}, { missing = 1 }) }, "1 of 2" },
        { { code = 3, out = result({}, { missing = 2 }, { { error = "copilot: not signed in" } }) }, "not signed in" },
        { { code = 2, out = "", err = "using x\nmodel error: broken\n" }, "model error: broken" },
      }) do
        reply(c[1])
        press()
        noted(c[2])
        same(lua("return #T.notes"), 0, "notifications")
      end
    end,
  },
  {
    "J9 a machine without jev-lint is told so",
    function()
      write(tmp .. "/no-fork", "")
      lua('package.loaded["config.jev"] = nil')
      press()
      noted("not found")
    end,
  },
}

local failed = 0
for _, case in ipairs(cases) do
  local ok, err = pcall(case[2])
  io.stdout:write((ok and "ok   " or "FAIL ") .. case[1] .. (ok and "" or "\n     " .. tostring(err)) .. "\n")
  failed = failed + (ok and 0 or 1)
end
vim.fn.jobstop(chan)
print(("%d passed, %d failed"):format(#cases - failed, failed))
os.exit(failed == 0 and 0 or 1)
