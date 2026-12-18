-- C++ のファイルを jev-lint で判定し、指摘を診断に出す。保存したときと <leader>cj で動く（割り当ては plugins/lsp.lua）
--
-- 不変条件
--   * ソースを外部（GitHub Copilot）へ送るのは、送ってよいと答えたリポジトリのファイルだけ
--   * ファイルの中身のほかに送る場所の情報は、ファイル名だけ
--   * 「指摘なし」と知らせるのは、対象の関数をすべて判定できたときだけ
--   * 同時に動く判定は 1 つまで。判定のたびに Copilot CLI が起動し、:wa で並べるとメモリを使い切る
local M = {}

local TIMEOUT_MS = 60 * 1000
-- 使うルールと同じ言語だけ。ルールは jev/.jev-lint/rules/ にある
local FILETYPES = { cpp = true }

---@class JevCheck
---@field buf integer
---@field manual boolean <leader>cj から始めたか。結果を必ず知らせる

local ns = vim.api.nvim_create_namespace("jev")
local active ---@type JevCheck?
local waiting = {} ---@type JevCheck[] 同じバッファは 1 つまで
local last_failure ---@type string? 保存時の判定で最後に知らせた失敗
local cli ---@type string|false|nil false は、探したが無かった

local function notify(message, level)
  vim.notify("jev-lint: " .. message, level or vim.log.levels.INFO)
end

--- フォークの cli.js。PATH の jev-lint は使わない。npm の版は copilot: のモデルを知らず、ソースを別の提供元へ送る
---@param retry boolean 前に見つからなかったときも探し直す
---@return string|false|nil
local function find_cli(retry)
  if (cli == nil or (retry and not cli)) and vim.fn.executable("ghq") == 1 and vim.fn.executable("node") == 1 then
    local out = vim.system({ "ghq", "list", "--full-path", "--exact", "bigdra50/jev-lint" }, { text = true }):wait(5000)
    local path = vim.fs.joinpath(vim.split(out.stdout or "", "\n")[1], "dist", "cli.js")
    cli = vim.uv.fs_stat(path) and path or false
  end
  return cli
end

local function answers_path()
  return vim.fs.joinpath(vim.fn.stdpath("state"), "jev-repositories.json")
end

--- リポジトリごとの答え。別の nvim が書いた答えも使うので、毎回読む
---@return table<string, boolean>
local function read_answers()
  local ok, answers = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(answers_path()), "\n"))
  end)
  return ok and type(answers) == "table" and answers or {}
end

--- 送ってよいか。まだ答えが無ければ尋ねて、答えを残す
---@param file string
---@param ask_again boolean 前に断られていても尋ねる
---@return boolean
local function may_send(file, ask_again)
  -- git で管理しないワークスペースは、書式の設定がある場所を根とみなす
  local root = vim.fs.root(file, ".git") or vim.fs.root(file, ".clang-format") or vim.fs.dirname(file)
  local answer = read_answers()[root]
  if answer == true or (answer == false and not ask_again) then
    return answer
  end
  local question = ("Send C++ files in %s to GitHub Copilot for review on every save?"):format(
    vim.fn.fnamemodify(root, ":~")
  )
  answer = vim.fn.confirm(question, "&Yes\n&No", 2) == 1
  local answers = read_answers()
  answers[root] = answer
  vim.fn.mkdir(vim.fs.dirname(answers_path()), "p")
  vim.fn.writefile({ vim.json.encode(answers) }, answers_path())
  return answer
end

--- 判定できなかった理由。すべて判定できていれば nil
---@param out vim.SystemCompleted
---@param result table? jev-lint の JSON
---@return string?
local function failure(out, result)
  if out.signal ~= 0 then
    return "timed out"
  end
  if not result then
    local lines = vim.split(vim.trim(out.stderr), "\n")
    return lines[#lines] ~= "" and lines[#lines] or "no output"
  end
  local first = result.errors[1]
  if first then
    return first.error
  end
  if result.stats.missing > 0 then
    return ("%d of %d functions got no answer"):format(result.stats.missing, result.stats.subjects)
  end
end

---@param buf integer
---@param findings table[]
local function show(buf, findings)
  vim.diagnostic.set(
    ns,
    buf,
    vim.tbl_map(function(f)
      local text = vim.api.nvim_buf_get_lines(buf, f.line - 1, f.line, false)[1] or ""
      return {
        lnum = f.line - 1,
        col = #text:match("^%s*"),
        end_col = #text,
        severity = vim.diagnostic.severity.INFO,
        source = "jev",
        code = f.rule,
        message = ("%s (%.2f)"):format(f.message, f.value),
      }
    end, findings)
  )
end

---@param check JevCheck
---@param out vim.SystemCompleted
local function report(check, out)
  local ok, result = pcall(vim.json.decode, out.stdout, { luanil = { object = true } })
  result = ok and type(result) == "table" and result or nil
  if result then
    show(check.buf, result.findings)
  end
  local reason = failure(out, result)
  if reason then
    -- オフラインのときに、保存のたびに同じ通知を出さない
    if check.manual or reason ~= last_failure then
      notify("check incomplete: " .. reason, vim.log.levels.WARN)
    end
    last_failure = reason
    return
  end
  last_failure = nil
  if not check.manual then
    return
  end
  if result.stats.subjects == 0 then
    notify("No functions to check", vim.log.levels.WARN)
  elseif #result.findings == 0 then
    notify(("No findings in %d functions"):format(result.stats.subjects))
  else
    notify(("%d finding(s) in %d functions"):format(#result.findings, result.stats.subjects))
  end
end

---@param buf integer
---@return boolean ファイルの中身が、バッファと同じか
local function saved(buf)
  local file = vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) or ""
  return file ~= "" and not vim.bo[buf].modified and vim.uv.fs_stat(file) ~= nil
end

--- 待っている判定を 1 つ始める。1 回ごとに waiting が 1 つ減るので、必ず終わる
local function next_check()
  while not active and #waiting > 0 do
    local check = table.remove(waiting, 1) ---@type JevCheck
    -- 未保存の変更があれば飛ばす。次の保存でまた判定する
    if saved(check.buf) then
      active = check
    end
  end
end

local function run()
  next_check()
  local check = active
  if not check then
    return
  end
  local file = vim.api.nvim_buf_get_name(check.buf)
  local tick = vim.api.nvim_buf_get_changedtick(check.buf)
  if check.manual then
    notify("Checking " .. vim.fs.basename(file))
  end
  vim.system({
    "node",
    assert(find_cli(false)),
    "check",
    -- 引数のパスはそのまま送られる。絶対パスを渡すと、ユーザー名まで送ってしまう
    "./" .. vim.fs.basename(file),
    "--json",
    "--config",
    vim.fs.joinpath(vim.fn.stdpath("config"), "jev", ".jev-lint.yaml"),
    "--cache",
    vim.fs.joinpath(vim.fn.stdpath("cache"), "jev-lint", "verdicts"),
  }, { cwd = vim.fs.dirname(file), text = true, timeout = TIMEOUT_MS }, function(out)
    vim.schedule(function()
      active = nil
      if vim.api.nvim_buf_is_loaded(check.buf) then
        if vim.api.nvim_buf_get_changedtick(check.buf) == tick then
          report(check, out)
        elseif check.manual then
          -- 行がずれたまま付けると、別の関数への指摘に見える
          notify("The buffer changed during the check. Save and run it again", vim.log.levels.WARN)
        end
      end
      run()
    end)
  end)
end

---@param buf integer
---@param manual boolean
local function request(buf, manual)
  local queued = vim.iter(waiting):find(function(check)
    return check.buf == buf
  end)
  if queued then
    queued.manual = queued.manual or manual
  else
    table.insert(waiting, { buf = buf, manual = manual })
  end
  if not active then
    run()
  end
end

--- 保存したファイルを判定する
---@param buf integer
function M.on_save(buf)
  if not FILETYPES[vim.bo[buf].filetype] then
    return
  end
  -- 自動保存で、Copilot へ送るかの質問を出さない
  if vim.b[buf].design_time_implicit then
    return
  end
  -- すぐに尋ねると、:wq で終わる前にも質問が出る
  vim.schedule(function()
    if saved(buf) and find_cli(false) and may_send(vim.api.nvim_buf_get_name(buf), false) then
      request(buf, false)
    end
  end)
end

--- 今のファイルを判定し、結果を知らせる
function M.check()
  local buf = vim.api.nvim_get_current_buf()
  if not FILETYPES[vim.bo.filetype] then
    return notify("No jev-lint rule for this filetype", vim.log.levels.WARN)
  end
  if not saved(buf) then
    return notify("Save the file first", vim.log.levels.WARN)
  end
  if active and active.buf == buf then
    active.manual = true
    return notify("Already checking this file")
  end
  if not find_cli(true) then
    return notify("bigdra50/jev-lint is not found or not built (ghq, node)", vim.log.levels.WARN)
  end
  if may_send(vim.api.nvim_buf_get_name(buf), true) then
    request(buf, true)
  end
end

return M
