-- 開いているファイルを jev-lint で判定し、指摘を診断に出す。<leader>cj から呼ぶ（割り当ては plugins/lsp.lua）
--
-- 不変条件
--   * ソースを外部（GitHub Copilot）へ送るのは、キーを押し、そのリポジトリで送ってよいと答えたときだけ
--   * ファイルの中身のほかに送る場所の情報は、ファイル名だけ
--   * 「指摘なし」と知らせるのは、対象の関数をすべて判定できたときだけ
local M = {}

local TIMEOUT_MS = 60 * 1000
-- 使うルールと同じ言語だけ。ルールは jev/.jev-lint/rules/ にある
local FILETYPES = { cpp = true }

local ns = vim.api.nvim_create_namespace("jev")
local allowed = {} ---@type table<string, true> 送ってよいと答えたリポジトリ。nvim を閉じるまで覚える
local running = {} ---@type table<integer, true> 判定中のバッファ
local cli ---@type string?

local function notify(message, level)
  vim.notify("jev-lint: " .. message, level or vim.log.levels.INFO)
end

--- フォークの cli.js。PATH の jev-lint は使わない。npm の版は copilot: のモデルを知らず、ソースを別の提供元へ送る
---@return string?
local function find_cli()
  if not cli and vim.fn.executable("ghq") == 1 and vim.fn.executable("node") == 1 then
    local out = vim.system({ "ghq", "list", "--full-path", "--exact", "bigdra50/jev-lint" }, { text = true }):wait(5000)
    local path = vim.fs.joinpath(vim.split(out.stdout or "", "\n")[1], "dist", "cli.js")
    cli = vim.uv.fs_stat(path) and path or nil
  end
  return cli
end

---@param file string
---@return boolean
local function may_send(file)
  local root = vim.fs.root(file, ".git") or vim.fs.dirname(file)
  if not allowed[root] then
    local question = ("Send C++ files in %s to GitHub Copilot for review?"):format(vim.fn.fnamemodify(root, ":~"))
    allowed[root] = vim.fn.confirm(question, "&Yes\n&No", 2) == 1 or nil
  end
  return allowed[root] == true
end

--- 判定できなかった理由。すべて判定できていれば nil
---@param result table? jev-lint の JSON
---@param stderr string
---@return string?
local function failure(result, stderr)
  if not result then
    local lines = vim.split(vim.trim(stderr), "\n")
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

---@param buf integer
---@param out vim.SystemCompleted
local function report(buf, out)
  local ok, result = pcall(vim.json.decode, out.stdout, { luanil = { object = true } })
  result = ok and type(result) == "table" and result or nil
  if result then
    show(buf, result.findings)
  end
  local reason = out.signal ~= 0 and "timed out" or failure(result, out.stderr)
  if reason then
    notify("check incomplete: " .. reason, vim.log.levels.WARN)
  elseif result.stats.subjects == 0 then
    notify("No functions to check", vim.log.levels.WARN)
  elseif #result.findings == 0 then
    notify(("No findings in %d functions"):format(result.stats.subjects))
  else
    notify(("%d finding(s) in %d functions"):format(#result.findings, result.stats.subjects))
  end
end

function M.check()
  local buf, file = vim.api.nvim_get_current_buf(), vim.api.nvim_buf_get_name(0)
  if not FILETYPES[vim.bo.filetype] then
    return notify("No jev-lint rule for this filetype", vim.log.levels.WARN)
  end
  if file == "" or vim.bo.modified or not vim.uv.fs_stat(file) then
    return notify("Save the file first", vim.log.levels.WARN)
  end
  if running[buf] then
    return notify("Already checking this file")
  end
  local command = find_cli()
  if not command then
    return notify("bigdra50/jev-lint is not found or not built (ghq, node)", vim.log.levels.WARN)
  end
  if not may_send(file) then
    return
  end

  local tick = vim.api.nvim_buf_get_changedtick(buf)
  running[buf] = true
  notify("Checking " .. vim.fs.basename(file))
  vim.system({
    "node",
    command,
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
      running[buf] = nil
      if not vim.api.nvim_buf_is_loaded(buf) then
        return
      end
      -- 行がずれたまま付けると、別の関数への指摘に見える
      if vim.api.nvim_buf_get_changedtick(buf) ~= tick then
        return notify("The buffer changed during the check. Save and run it again", vim.log.levels.WARN)
      end
      report(buf, out)
    end)
  end)
end

return M
