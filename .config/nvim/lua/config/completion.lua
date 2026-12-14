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

--- 単語を打ち終えていて、Enter では確定せずに改行する候補か（打ち終えた `end` など）
---@param cmp blink.cmp.API
---@return boolean
local function typed_out(cmp)
  local ctx, item = cmp.get_context(), cmp.get_selected_item()
  if not ctx or not item or item.postfix then
    return false
  end
  local typed = typed_word(ctx)
  if item.source_id == "buffer" and not vim.startswith(item.label:lower(), typed:lower()) then
    -- 言語サーバーの準備ができる前は、途中が一致しただけの単語が先頭に来る
    return not require("blink.cmp.completion.list").is_explicitly_selected
  end
  -- clangd は、ほかのヘッダー経由で使える名前にも、include の追加を付ける
  if adds_import(item) and not vim.list_contains({ "c", "cpp" }, vim.bo.filetype) then
    return false
  end
  return typed == item.label or typed == new_text(item)
end

--- 選んだ候補が、打ち終えたキーワードや単語そのものなら、同じ名前のスニペットの番号を返す。
--- C# の roslyn は `for` をただの単語として返し、スニペットより先に並べる
---@param cmp blink.cmp.API
---@return integer?
local function same_name_snippet(cmp)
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

-- 確定は、blink.cmp の cmp.accept を使わずに、終わるまで待つ。cmp.accept は後で確定し、単語の始まりから
-- その時点のカーソルまでを置き換えるので、間に打った文字が消える。性質は scripts/nvim-race-test.lua の R1〜R3

local REBUILD_MS = 500 -- 候補の作り直しを待つ上限。言語サーバーへ問い合わせ直す候補では、応答が要る
local ACCEPT_MS = 1000 -- 確定を待つ上限。blink.cmp は、completionItem/resolve を 100 ms で打ち切って確定する

M.accepted = 0 -- 確定を始めた回数

--- 出ている候補が、今の行から作られたものか。続けて届いたキーの間では、候補は作り直されない
---@return boolean
local function is_current()
  local list = require("blink.cmp.completion.list")
  local col = vim.api.nvim_win_get_cursor(0)[2]
  if list.is_explicitly_selected and list.preview_undo then
    return list.preview_undo.cursor_after[2] == col -- C-n で選んだ候補は、仮に挿入されている
  end
  return list.context ~= nil and list.context.line == vim.api.nvim_get_current_line() and list.context.cursor[2] == col
end

--- index 番目の候補を確定し、終わるまで待つ。待つ間に届いたキーは、その後で処理される
---@param index integer
local function accept(index)
  M.accepted = M.accepted + 1
  local done = false
  local started = require("blink.cmp.completion.list").accept({
    index = index,
    callback = function()
      done = true
    end,
  })
  if started then
    vim.wait(ACCEPT_MS, function()
      return done
    end, 1)
  end
end

--- <CR> の割り当てが返した <Cmd> から呼ぶ
function M.accept_enter()
  accept(require("blink.cmp.completion.list").selected_item_idx)
end

--- <Tab> の割り当てが返した <Cmd> から呼ぶ
function M.accept_tab()
  local cmp, list = require("blink.cmp"), require("blink.cmp.completion.list")
  if not is_current() then
    require("blink.cmp.completion.trigger").show({ trigger_kind = "keyword" })
    vim.wait(REBUILD_MS, function()
      return list.context == nil or is_current()
    end, 1)
  end
  local index = list.selected_item_idx
  if not cmp.snippet_active() then
    index = same_name_snippet(cmp) or index or 1
  end
  if is_current() and list.items[index] then
    return accept(index)
  end
  -- 合う候補が無かった。一覧を閉じてから送り直すので、Tab の割り当ては次の処理へ進む
  list.hide()
  vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "im", false)
end

--- Enter の割り当てが返すキー。<Cmd> は、続けて届いたキーより先に走る
---@param cmp blink.cmp.API
---@return string? 改行するなら nil
function M.enter(cmp)
  if cmp.is_visible() and cmp.get_selected_item() and is_current() and not typed_out(cmp) then
    return vim.keycode("<Cmd>lua require('config.completion').accept_enter()<CR>")
  end
end

--- Tab の割り当てが返すキー
---@param cmp blink.cmp.API
---@return string? 確定しないなら nil
function M.tab(cmp)
  -- スニペットの入力中に先頭を確定すると、次の欄へ移れない
  if cmp.is_visible() and (cmp.get_selected_item() or not cmp.snippet_active()) then
    return vim.keycode("<Cmd>lua require('config.completion').accept_tab()<CR>")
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
