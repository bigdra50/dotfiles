-- 未解決の名前に import（include、using、use）を加える。性質は scripts/nvim-code-test.lua の I1〜I7
local M = {}

local REQUEST_MS = 5000 -- 応答を待つ上限。超えたサーバーには、その回はもう聞かない

-- import を加える操作の題名。操作の種類は quickfix としか返らないので、題名で見分ける
local TITLES = {
  '^Include ["<]', -- clangd
  "^#include ", -- clangd
  "^using [%w_.]+;$", -- roslyn
  "^Add import", -- gopls、tsc、vtsls
  "^Update import", -- tsc、vtsls（同じモジュールの import に名前を加える）
  "^Import `", -- rust-analyzer
  "^from %S+ import ", -- basedpyright
  "^import %S", -- basedpyright、haskell-language-server
}

---@return vim.lsp.Client?
local function clangd(buf)
  return vim.iter(vim.lsp.get_clients({ bufnr = buf })):find(function(client)
    return require("config.lsp").server_name(client) == "clangd"
  end)
end

---@class ImportRun
---@field buf integer
---@field tick integer 最後に自分が編集した時点の changedtick
---@field added integer 加えた import の数
---@field silent table<integer, true> 応答が時間切れになったサーバー

---@class ImportCandidate
---@field title string
---@field edit fun(): fun()? バッファを編集する関数を用意する。コルーチンの中で呼ぶ

---@class UnresolvedName
---@field name string C++ では `std::vector` のような修飾を含む
---@field mark integer 名前の先頭に置いた extmark
---@field row integer 診断を受け取った時点の行（0 始まり）
---@field diagnostics lsp.Diagnostic[]

local ns = vim.api.nvim_create_namespace("missing_imports")
local running = {} ---@type table<integer, true>
local STOPPED = {} -- 待つ間にバッファが変わったことを、add_all の呼び出し元へ伝えるエラー値

--- start が done を呼ぶか、ms がたつまで、コルーチンを止める
---@param ms? integer 省くと上限なし
---@param start fun(done: fun(value: any))
---@return any value 時間切れは nil
---@return boolean timed_out
local function await(ms, start)
  local co, finished = coroutine.running(), false
  local function resume(value, timed_out)
    if finished then
      return
    end
    finished = true
    -- start の中で done が呼ばれても、下の yield の後に再開する
    vim.schedule(function()
      assert(coroutine.resume(co, value, timed_out))
    end)
  end
  start(function(value)
    resume(value, false)
  end)
  if ms then
    vim.defer_fn(function()
      resume(nil, true)
    end, ms)
  end
  return coroutine.yield()
end

--- 待った後に呼ぶ。位置も候補も古くなっているので、バッファが変わっていれば全体を止める
---@param run ImportRun
local function stop_if_changed(run)
  if not vim.api.nvim_buf_is_valid(run.buf) or vim.api.nvim_buf_get_changedtick(run.buf) ~= run.tick then
    error(STOPPED)
  end
end

---@param run ImportRun
---@return any result 失敗と時間切れは nil
local function request(run, client, method, params)
  if run.silent[client.id] then
    return nil
  end
  local result, timed_out = await(REQUEST_MS, function(done)
    local sent = client:request(method, params, function(_, result)
      done(result)
    end, run.buf)
    if not sent then
      done()
    end
  end)
  run.silent[client.id] = timed_out or nil
  stop_if_changed(run)
  return result
end

--- エラーの診断が付いた名前を、出てくる順に重複なく集める
---@return UnresolvedName[]
local function unresolved(buf)
  local is_cpp = clangd(buf) ~= nil
  local diagnostics = vim.diagnostic.get(buf, { severity = vim.diagnostic.severity.ERROR })
  table.sort(diagnostics, function(a, b)
    return a.lnum < b.lnum or (a.lnum == b.lnum and a.col < b.col)
  end)
  local names, by_name = {}, {}
  for _, d in ipairs(diagnostics) do
    local line = vim.api.nvim_buf_get_lines(buf, d.lnum, d.lnum + 1, false)[1] or ""
    local name = line:match("^[%w_\128-\255]+", d.col + 1)
    -- clangd の診断は、std::vector の std だけを指すことがある
    while name and is_cpp and line:find("^::[%w_]", d.col + #name + 1) do
      name = name .. line:match("^::[%w_]+", d.col + #name + 1)
    end
    local lsp = vim.tbl_get(d, "user_data", "lsp")
    if name and lsp then
      local entry = by_name[name]
      if not entry then
        local mark = vim.api.nvim_buf_set_extmark(buf, ns, d.lnum, d.col, {})
        entry = { name = name, mark = mark, row = d.lnum, diagnostics = {} }
        by_name[name] = entry
        names[#names + 1] = entry
      end
      if entry.row == d.lnum then
        table.insert(entry.diagnostics, lsp)
      end
    end
  end
  return names
end

---@param run ImportRun
---@param name UnresolvedName
---@return ImportCandidate[]
local function from_actions(run, name)
  local buf = run.buf
  local row, col = unpack(vim.api.nvim_buf_get_extmark_by_id(buf, ns, name.mark, {}))
  -- import を加えると下の行がずれる。受け取った診断も同じだけずらす
  local diagnostics = vim.tbl_map(function(d)
    d = vim.deepcopy(d)
    d.range.start.line = d.range.start.line + row - name.row
    d.range["end"].line = d.range["end"].line + row - name.row
    return d
  end, name.diagnostics)
  local found, seen = {}, {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf, method = "textDocument/codeAction" })) do
    local params = vim.lsp.util.make_given_range_params(
      { row + 1, col },
      { row + 1, col + #name.name - 1 },
      buf,
      client.offset_encoding
    )
    params.context = { diagnostics = diagnostics, triggerKind = vim.lsp.protocol.CodeActionTriggerKind.Invoked }
    local actions = request(run, client, "textDocument/codeAction", params) or {}
    if #actions == 0 then
      -- basedpyright と clangd は、変更の直後の要求に 1 回だけ空を返す
      actions = request(run, client, "textDocument/codeAction", params) or {}
    end
    for _, action in ipairs(actions) do
      local matches = vim.iter(TITLES):any(function(title)
        return action.title:find(title) ~= nil
      end)
      if matches and not seen[action.title] then
        seen[action.title] = true
        found[#found + 1] = {
          title = action.title,
          edit = function()
            if not action.edit then
              action = request(run, client, "codeAction/resolve", action) or action
            end
            return action.edit
              and function()
                vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
              end
          end,
        }
      end
    end
  end
  return found
end

--- clangd は、標準ライブラリのヘッダーを加える操作を返さない。補完の候補に付く編集から取る
---@param run ImportRun
---@param name UnresolvedName
---@return ImportCandidate[]
local function from_clangd_completion(run, name)
  local buf = run.buf
  local client = clangd(buf)
  local text = name.name
  -- std::string::npos は、std::string まで短くすると見つかる
  while client and text ~= "" do
    local row, col = unpack(vim.api.nvim_buf_get_extmark_by_id(buf, ns, name.mark, {}))
    local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
    local result = request(run, client, "textDocument/completion", {
      textDocument = vim.lsp.util.make_text_document_params(buf),
      position = { line = row, character = vim.str_utfindex(line, client.offset_encoding, col + #text) },
      context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
    }) or {}
    local word, found, seen = text:match("[^:]+$"), {}, {}
    for _, item in ipairs(result.items or result) do
      local edits = item.additionalTextEdits or {}
      local title = edits[1] and vim.trim(edits[1].newText)
      if title and not seen[title] and (item.filterText or item.label:gsub("^[^%w_]+", "")) == word then
        seen[title] = true
        found[#found + 1] = {
          title = title,
          edit = function()
            return function()
              vim.lsp.util.apply_text_edits(edits, buf, client.offset_encoding)
            end
          end,
        }
      end
    end
    if #found > 0 then
      return found
    end
    text = text:match("^(.+)::[^:]*$") or ""
  end
  return {}
end

---@param run ImportRun
---@param name UnresolvedName
---@param candidates ImportCandidate[]
---@return ImportCandidate? 選ばなければ nil
local function choose(run, name, candidates)
  if #candidates < 2 then
    return candidates[1]
  end
  local choice = await(nil, function(done)
    vim.ui.select(candidates, {
      prompt = ("Import for %s:"):format(name.name),
      format_item = function(candidate)
        return candidate.title
      end,
    }, done)
  end)
  stop_if_changed(run)
  return choice
end

---@param run ImportRun
local function add_all(run)
  for _, name in ipairs(unresolved(run.buf)) do
    local candidates = from_actions(run, name)
    if #candidates == 0 then
      candidates = from_clangd_completion(run, name)
    end
    local choice = choose(run, name, candidates)
    local edit = choice and choice.edit()
    if edit then
      vim.api.nvim_buf_call(run.buf, function()
        if run.added > 0 then
          vim.cmd.undojoin() -- まとめて 1 回の u で戻せるようにする
        end
        edit()
      end)
      run.added = run.added + 1
      run.tick = vim.api.nvim_buf_get_changedtick(run.buf)
    end
  end
end

--- 開いているファイルの未解決の名前すべてに、import を加える
function M.add_missing()
  local buf = vim.api.nvim_get_current_buf()
  if #vim.lsp.get_clients({ bufnr = buf, method = "textDocument/codeAction" }) == 0 then
    vim.notify("No language server attached", vim.log.levels.WARN)
    return
  end
  if running[buf] then
    return
  end
  running[buf] = true
  coroutine.wrap(function()
    local run = { buf = buf, tick = vim.api.nvim_buf_get_changedtick(buf), added = 0, silent = {} } ---@type ImportRun
    local ok, err = pcall(add_all, run)
    running[buf] = nil
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
    if not ok and err ~= STOPPED then
      error(err)
    end
    local count = run.added == 0 and "No imports added"
      or ("Added %d import%s"):format(run.added, run.added == 1 and "" or "s")
    vim.notify(count .. (ok and "" or " (stopped: buffer changed)"), vim.log.levels.INFO)
  end)()
end

return M
