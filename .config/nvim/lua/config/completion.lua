-- 補完の候補を、最初から選んでおくか、Enter で確定するかの判定
local M = {}

local PROSE = { "gitcommit", "markdown", "text" }

--- 文章（PROSE の filetype とコメント）の中にいるか
---@return boolean
function M.in_prose()
  if vim.list_contains(PROSE, vim.bo.filetype) then
    return true
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- 行末ではカーソルの下に文字が無いので、直前の文字で調べる
  local ok, node = pcall(vim.treesitter.get_node, { pos = { row - 1, math.max(col - 1, 0) } })
  return ok and node ~= nil and node:type():find("comment", 1, true) ~= nil
end

--- 先頭の候補を最初から選んでおくか
---@return boolean
function M.preselect()
  -- 文章の中で選んでおくと、改行のつもりの Enter で、打った単語が別の単語に置き換わる
  -- スニペットの入力中に選んでおくと、Tab で次の欄へ移れない
  return not require("blink.cmp").snippet_active() and not M.in_prose()
end

--- 選んだ候補の名前が、入力した単語と同じか（打ち終えた `end` など）
---@param cmp blink.cmp.API
---@return boolean
function M.typed_out(cmp)
  local ctx, item = cmp.get_context(), cmp.get_selected_item()
  if not ctx or not item then
    return false
  end
  -- ctx.get_keyword() は、C-n で仮に挿入された文字を返す。入力した文字は、候補を出した時点の行から取る
  local typed = ctx.line:sub(ctx.bounds.start_col, ctx.bounds.start_col + ctx.bounds.length - 1)
  return typed == item.label or typed == (item.textEdit and item.textEdit.newText or item.insertText)
end

return M
