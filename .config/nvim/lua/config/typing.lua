-- 打った文字をきっかけに、言語サーバーの編集を受け取る。入力中の整形と、C# の /// の展開
--
-- 性質は scripts/nvim-typing-test.lua の T1〜T9
--
-- 本体の vim.lsp.on_type_formatting は使わない。サーバーごとにしか切り替えられず、.clang-format の無い場所や、
-- 補完を確定した Enter、マクロの記録中を除けない
local M = {}

local ns = vim.api.nvim_create_namespace("config.typing")

---@class typing.Action
---@field method string
---@field label string <leader>? の説明に出す名前
---@field triggers fun(client: vim.lsp.Client): string[] きっかけになる文字
---@field applies fun(buf: integer): boolean このバッファで求めるか。カーソルの位置には依らない
---@field wanted fun(buf: integer): boolean この場所で求めるか
---@field params fun(client: vim.lsp.Client, ch: string): table
---@field apply fun(client: vim.lsp.Client, buf: integer, result: table)

--- 入力中に整形する filetype で、保存時にも整形する場所か
---@param buf integer
---@return boolean
local function formats_on_type(buf)
  return require("config.lang").all().on_type[vim.bo[buf].filetype] == true and require("config.format").on_save(buf)
end

---@type typing.Action
local FORMAT = {
  method = "textDocument/onTypeFormatting",
  label = "整形",
  triggers = function(client)
    local provider = client.server_capabilities.documentOnTypeFormattingProvider
    if type(provider) ~= "table" then
      return {}
    end
    local more = provider.moreTriggerCharacter
    return vim.list_extend({ provider.firstTriggerCharacter }, type(more) == "table" and more or {})
  end,
  applies = formats_on_type,
  wanted = function(buf)
    -- 閉じていない /* の中で Enter を押すと、clangd は次の行の頭に入った * を消す
    return formats_on_type(buf) and not require("config.completion").in_prose()
  end,
  params = function(client, ch)
    local position = vim.lsp.util.make_position_params(0, client.offset_encoding)
    return vim.tbl_extend("error", position, { ch = ch, options = vim.lsp.util.make_formatting_params().options })
  end,
  apply = function(client, buf, edits)
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    -- clangd は、前の行の末尾からカーソルまでを 1 つの編集で置き換える。字下げが深くなると、カーソルが途中に残る
    local mark = vim.api.nvim_buf_set_extmark(buf, ns, row - 1, col, {})
    vim.lsp.util.apply_text_edits(edits, buf, client.offset_encoding)
    local pos = vim.api.nvim_buf_get_extmark_by_id(buf, ns, mark, {})
    vim.api.nvim_buf_del_extmark(buf, ns, mark)
    vim.api.nvim_win_set_cursor(0, { pos[1] + 1, pos[2] })
  end,
}

local SNIPPET = 2 -- InsertTextFormat.Snippet

--- roslyn の独自の機能。/// の下の宣言から、<summary> や <param> のひな形を作る
---@type typing.Action
local DOC_COMMENT = {
  method = "textDocument/_vs_onAutoInsert",
  label = "/// の展開",
  triggers = function(client)
    -- 改行や引用符にも応えるが、括弧と改行は nvim-autopairs が受け持つ
    return client.server_capabilities._vs_onAutoInsertProvider and { "/" } or {}
  end,
  applies = function()
    return true
  end,
  wanted = function()
    return vim.api.nvim_get_current_line():find("^%s*///$") ~= nil
  end,
  params = function(client, ch)
    local position = vim.lsp.util.make_position_params(0, client.offset_encoding)
    return {
      _vs_textDocument = position.textDocument,
      _vs_position = position.position,
      _vs_ch = ch,
      _vs_options = vim.lsp.util.make_formatting_params().options,
    }
  end,
  apply = function(_, _, result)
    if result._vs_textEditFormat ~= SNIPPET then
      return
    end
    -- 2 行目からは字下げも付いて届く。vim.snippet も同じ字下げを付けるので、外しておく
    local indent = vim.api.nvim_get_current_line():match("^%s*")
    local text = result._vs_textEdit.newText:gsub("\r\n", "\n"):gsub("\n" .. indent, "\n")
    vim.snippet.expand(text)
  end,
}

local ACTIONS = { FORMAT, DOC_COMMENT }

---@param action typing.Action
---@param client vim.lsp.Client
---@param buf integer
---@param ch string
local function ask(action, client, buf, ch)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  client:request(action.method, action.params(client, ch), function(err, result)
    -- 待つ間に打った文字があると、編集の位置がずれる
    if
      err
      or not result
      or vim.api.nvim_get_current_buf() ~= buf
      or vim.api.nvim_buf_get_changedtick(buf) ~= tick
      or vim.api.nvim_get_mode().mode ~= "i"
    then
      return
    end
    action.apply(client, buf, result)
  end, buf)
end

local KEYS = { ["\r"] = "\n", [";"] = ";", ["}"] = "}", ["/"] = "/" }

---@param typed string 割り当てで置き換わる前の、打ったキー
local function on_key(_, typed)
  local ch = KEYS[typed]
  if not ch or vim.api.nvim_get_mode().mode ~= "i" then
    return
  end
  -- 再生では typed が空になる。記録中だけ編集を受け取ると、再生の結果が記録と変わる
  if vim.fn.reg_recording() ~= "" then
    return
  end
  local buf, row = vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)[1]
  local completion = require("config.completion")
  local accepted = completion.accepted
  -- ここはまだ、文字がバッファに入る前
  vim.schedule(function()
    if vim.api.nvim_get_current_buf() ~= buf or vim.api.nvim_get_mode().mode ~= "i" then
      return
    end
    -- 改行しなかった Enter。複数行の候補を確定すると、行は増える
    if ch == "\n" and (completion.accepted ~= accepted or vim.api.nvim_win_get_cursor(0)[1] <= row) then
      return
    end
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
      for _, action in ipairs(ACTIONS) do
        if vim.list_contains(action.triggers(client), ch) and action.wanted(buf) then
          ask(action, client, buf, ch)
        end
      end
    end
  end)
end

--- buf で、打つと言語サーバーへ編集を求める文字。<leader>? の説明が使う
---@param buf integer
---@return { label: string, server: string, chars: string[] }[]
function M.triggers(buf)
  local watched = vim.tbl_values(KEYS)
  local found = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
    for _, action in ipairs(ACTIONS) do
      local chars = vim.tbl_filter(function(ch)
        return vim.list_contains(watched, ch)
      end, action.triggers(client))
      if #chars > 0 and action.applies(buf) then
        table.insert(found, { label = action.label, server = client.name, chars = chars })
      end
    end
  end
  return found
end

--- client がきっかけになる文字を持っていれば、打つ文字を見張り始める
---@param client vim.lsp.Client
function M.attach(client)
  for _, action in ipairs(ACTIONS) do
    if #action.triggers(client) > 0 then
      vim.on_key(on_key, ns) -- 同じ ns なので、2 回目からは置き換わるだけ
      return
    end
  end
end

return M
