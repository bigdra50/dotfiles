-- 補完の候補を、最初から選んでおくか、Enter で確定するかの判定
local M = {}

local PROSE = { "gitcommit", "markdown", "text" }

--- 閉じていない /* の中にいるか。パーサーは、閉じるまでコメントとして扱わない
---@return boolean
local function in_open_comment()
  -- HLSL は comments が空で、commentstring だけがある
  if not (vim.bo.comments:find(":/*", 1, true) or vim.startswith(vim.bo.commentstring, "//")) then
    return false
  end
  local top = math.max(vim.fn.line(".") - 100, 1) -- 一覧を出すたびに呼ばれるので、探す範囲を限る
  local row, col = unpack(vim.fn.searchpos([[/\*\|\*/]], "bnW", top))
  if row == 0 or vim.fn.getline(row):sub(col, col + 1) ~= "/*" then
    return false
  end
  -- 文字列と行コメントの中の /* は、コメントの始まりではない
  local ok, node = pcall(vim.treesitter.get_node, { pos = { row - 1, col - 1 } })
  local kind = ok and node and node:type() or ""
  return not (kind:find("string", 1, true) or kind:find("str_text", 1, true) or kind:find("comment", 1, true))
end

--- 文章（PROSE の filetype とコメント）の中にいるか
---@return boolean
function M.in_prose()
  if vim.list_contains(PROSE, vim.bo.filetype) then
    return true
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- 行末ではカーソルの下に文字が無いので、直前の文字で調べる
  local ok, node = pcall(vim.treesitter.get_node, { pos = { row - 1, math.max(col - 1, 0) } })
  return ok and node ~= nil and node:type():find("comment", 1, true) ~= nil or in_open_comment()
end

--- 先頭の候補を最初から選んでおくか
---@return boolean
function M.preselect()
  -- 文章の中で選んでおくと、改行のつもりの Enter で、打った単語が別の単語に置き換わる
  -- スニペットの入力中に選んでおくと、Tab で次の欄へ移れない
  return not require("blink.cmp").snippet_active() and not M.in_prose()
end

--- import の編集を後から（completionItem/resolve で）返すサーバーの、候補に付く目印
---@type table<string, fun(details: lsp.CompletionItemLabelDetails): boolean>
local LAZY_IMPORT = {
  -- description は、import の要らない候補にも型の名前が入る
  ["rust-analyzer"] = function(details)
    return vim.startswith(details.detail or "", "(use ")
  end,
}
for _, server in ipairs({ "roslyn", "tsc", "vtsls" }) do
  LAZY_IMPORT[server] = function(details)
    return details.description ~= nil
  end
end

--- 確定すると、import の行も加わる候補か
---@param item blink.cmp.CompletionItem
---@return boolean
local function adds_import(item)
  if item.additionalTextEdits and #item.additionalTextEdits > 0 then
    return true
  end
  local lazy = LAZY_IMPORT[item.client_name]
  return lazy ~= nil and item.labelDetails ~= nil and lazy(item.labelDetails)
end

--- 打っている単語が、. や -> や :: の後にあるか
---@param ctx blink.cmp.Context
---@return boolean
function M.after_member_access(ctx)
  local before = ctx.line:sub(1, ctx.bounds.start_col - 1)
  return before:find("[^%.]%.$") ~= nil or before:find("%->$") ~= nil or before:find("::$") ~= nil
end

--- 入力した単語。ctx.get_keyword() は、C-n で仮に挿入された文字を返すので、候補を出した時点の行から取る
---@param ctx blink.cmp.Context
---@return string
local function typed_word(ctx)
  return ctx.line:sub(ctx.bounds.start_col, ctx.bounds.start_col + ctx.bounds.length - 1)
end

---@param item blink.cmp.CompletionItem
---@return string?
local function new_text(item)
  return item.textEdit and item.textEdit.newText or item.insertText
end

--- 確定しても何も変わらない候補か（打ち終えた `end` など）
---@param cmp blink.cmp.API
---@return boolean
function M.typed_out(cmp)
  local ctx, item = cmp.get_context(), cmp.get_selected_item()
  if not ctx or not item or item.postfix or adds_import(item) then
    return false
  end
  local typed = typed_word(ctx)
  return typed == item.label or typed == new_text(item)
end

--- 選んだ候補が、打ち終えたキーワードや単語そのものなら、同じ名前のスニペットの番号を返す。
--- C# の roslyn は `for` をただの単語として返し、スニペットより先に並べる
---@param cmp blink.cmp.API
---@return integer?
function M.same_name_snippet(cmp)
  local ctx, item = cmp.get_context(), cmp.get_selected_item()
  local kind = vim.lsp.protocol.CompletionItemKind
  -- 関数などは、確定すると括弧が付く
  if not ctx or not item or (item.kind ~= kind.Keyword and item.kind ~= kind.Text) or adds_import(item) then
    return nil
  end
  local typed = typed_word(ctx)
  if (new_text(item) or item.label) ~= typed then
    return nil
  end
  for index, other in ipairs(cmp.get_items()) do
    if other.source_id == "snippets" and other.label == typed then
      return index
    end
  end
end

--- スニペットの次（direction が 1）か前（-1）の欄へ移る。同じ番号の欄を、先に今の欄の文字にそろえる。
--- 仮の文字を 1 文字目で置き換えたとき、本体は TextChangedI を発行せず、ほかの欄が古いまま残る
---@param direction 1|-1
function M.jump_snippet(direction)
  if vim.snippet.active() then
    -- グループの名前は公開されていない。変わった版でも、欄の移動は続ける
    pcall(vim.api.nvim_exec_autocmds, "TextChangedI", { group = "nvim.snippet", buffer = 0 })
  end
  vim.snippet.jump(direction)
end

return M
