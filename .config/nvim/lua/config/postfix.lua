-- 式の後ろに .if や .var と打つと、`if (式) {}` や `auto 名前 = 式;` に置き換える補完の候補
--
-- 性質は lua/config/examples/postfix.lua の P1〜P11。scripts/nvim-postfix-test.lua が検査する。ひな形の表は plugins/lang/*.lua の postfix にある
--
-- LuaSnip の treesitter_postfix は使わない。スニペットのエンジンが変わり、blink.cmp の Tab と次の欄への移動も変わる
local syntax = require("config.syntax")

local M = {}

---@class Postfix
---@field member string メンバーの参照（`式.名前`）を表す、構文木のノード
---@field types string[] 型の名前になりうる式のノード
---@field templates table<string, PostfixTemplate> 打つ名前ごとのひな形

---@class PostfixTemplate
---@field [1] string 置き換えた後のスニペット。<expr> は式（外側の括弧は外す）、<operand> は単項演算子や . が付けられる形の式
---@field statement? true 文を作るか。文になる式の全体を受け取る。無ければ、. の結び付く最も小さい式を受け取る
---@field type? true 型の名前だけを受け取るか

local NAME = "postfix_receiver_" -- 構文解析のあいだだけ、. の後に置く名前

---@return Postfix?
local function spec()
  return require("config.lang").all().postfix[vim.bo.filetype]
end

---@class PostfixReceiver
---@field from { [1]: integer, [2]: integer } 式の始まりの行と桁（0 始まり）
---@field expr string
---@field operand string
---@field type? boolean 型の名前になりうるか

--- row 行の . の左にある式を、式の始まりの位置から作る。行をまたぐ字下げを保てないときは nil
---@return PostfixReceiver?
local function receiver(from, row, dot, binds, parenthesized)
  local lines = vim.api.nvim_buf_get_text(0, from[1], from[2], row, dot - 1, {})
  local indent = vim.api.nvim_buf_get_lines(0, from[1], from[1] + 1, false)[1]:match("^%s*")
  for i = 2, #lines do
    -- vim.snippet は、2 行目から後ろに今の行の字下げを加える
    if not vim.startswith(lines[i], indent) then
      return nil
    end
    lines[i] = lines[i]:sub(#indent + 1)
  end
  local text = vim.trim(table.concat(lines, "\n"))
  return {
    from = from,
    expr = parenthesized and vim.trim(text:sub(2, -2)) or text,
    operand = binds and text or "(" .. text .. ")",
  }
end

--- dot 桁の . が、数値の直後にあるか。`0.if` は、空白を挟まないと 1 つの数値として読まれる
local function after_number(line, dot)
  return line:sub(1, dot - 1):find("%f[%w_]%d[%w_']*$") ~= nil
end

--- row 行の dot 桁（1 始まり）にある . の左の式。stop 桁までが . の後の名前
---@param lang Postfix
---@return PostfixReceiver? smallest . の結び付く最も小さい式
---@return PostfixReceiver? whole 文になる式の全体。文になる場所でなければ nil
local function receivers(lang, row, dot, stop)
  local parser = vim.treesitter.language.get_lang(vim.bo.filetype) or vim.bo.filetype
  local opener = syntax.enclosing(row, dot - 1)
  local text, start = syntax.excerpt(opener, row, stop)
  local line_text = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  local rest = line_text:sub(stop + 1)
  local semicolon = rest:match("^%s*;")
  local ends = semicolon or rest:find("^%s*$") or rest:find("^%s*}") or rest:find("^%s*/[/*]")
  local in_block = opener(1) ~= nil and opener(1).char == "{"

  local before = syntax.neutral(text:sub(1, start + dot - 1)) .. (after_number(line_text, dot) and " ." or ".")
  local after = (ends and in_block and not semicolon and ";" or "") .. text:sub(start + stop + 1)
  local _, root = syntax.parse(parser, before .. NAME .. after)
  local _, line = before:gsub("\n", "")
  local col = #before:match("[^\n]*$")
  local name = root and root:descendant_for_range(line, col, line, col + #NAME)
  local member = name and name:parent()
  if not member or member:type() ~= lang.member then
    return nil
  end

  --- ノードの始まりの、バッファでの位置
  local function position(node)
    local r, c = node:start()
    return { row - line + r, c }
  end
  local object = member:child(0)
  local inner = object and object:type() == "parenthesized_expression" and object:named_child(0)
  -- カンマ式の括弧を外すと、引数や宣言の区切りになる
  local parenthesized = inner and inner:type() ~= "comma_expression"
  local smallest = receiver(position(member), row, dot, true, parenthesized)
  if smallest then
    smallest.type = object ~= nil and vim.list_contains(lang.types, object:type())
  end

  local whole = member
  local _, _, end_byte = name:end_()
  while whole:parent() and select(3, whole:parent():end_()) == end_byte do
    whole = whole:parent()
  end
  local kind, from = whole:type(), position(whole)
  if
    not ends
    or kind:find("assignment", 1, true)
    or kind:find("declarat", 1, true)
    or kind == "comma_expression"
    or not syntax.stands_alone(parser, opener, from, { row, stop + #(semicolon or "") })
  then
    return smallest, nil
  end
  local binds = vim.deep_equal(from, position(member))
  return smallest, receiver(from, row, dot, binds, binds and parenthesized)
end

--- text を、スニペットの中でそのままの文字として扱われるようにする
local function escape(text)
  return (text:gsub("[\\$}]", "\\%0"))
end

--- ほかの欄の文字を繰り返す $1 などに、その欄の既定の文字を入れる
local function with_defaults(body)
  local defaults = {}
  for index, text in body:gmatch("%${(%d):([^}]*)}") do
    defaults[index] = text
  end
  return (body:gsub("%$(%d)", defaults))
end

--- スニペットを展開した後の、欄を除いたテキスト
local function plain(snippet)
  return tostring(vim.lsp._snippet_grammar.parse(snippet))
end

--- カーソルの位置で使えるひな形の候補
---@param ctx { line: string, cursor: integer[], bounds: { start_col: integer, length: integer } }
---@return blink.cmp.CompletionItem[]
function M.items(ctx)
  local lang, dot = spec(), ctx.bounds.start_col - 1
  if not lang or ctx.line:sub(dot, dot) ~= "." or require("config.completion").in_prose() then
    return {}
  end
  if after_number(ctx.line, dot) and ctx.bounds.length < 2 then
    return {} -- 0.f の f を打ったところで Enter を押すと、ひな形に置き換わってしまう
  end
  local row, stop = ctx.cursor[1] - 1, dot + ctx.bounds.length
  local smallest, whole = receivers(lang, row, dot, stop)
  local items = {}
  for name, template in pairs(lang.templates) do
    local target = smallest
    if template.statement then
      target = whole
    end
    if target and (target.type or not template.type) then
      local function fill(body, values)
        return (body:gsub("<(%l+)>", values))
      end
      local values = { expr = escape(target.expr), operand = escape(target.operand) }
      local preview = with_defaults(template[1])
      local summary = plain(fill(preview, { expr = "expr", operand = "expr" })):match("^[^\n]*"):gsub("%s*{$", "")
      table.insert(items, {
        label = name,
        labelDetails = { description = summary },
        detail = plain(fill(preview, values)),
        kind = vim.lsp.protocol.CompletionItemKind.Snippet,
        insertTextFormat = vim.lsp.protocol.InsertTextFormat.Snippet,
        textEdit = {
          newText = fill(template[1], values),
          range = { start = { line = row, character = dot }, ["end"] = { line = row, character = stop } },
        },
        postfix = { from = target.from, statement = template.statement == true },
      })
    end
  end
  return items
end

--- 言語サーバーの候補に、ひな形の候補を加えて返す。別々に返すと、遅いサーバーのメンバーより先にひな形だけが並ぶ
function M.get_completions(source, ctx, callback)
  local ok, items = pcall(M.items, ctx)
  if not ok then
    -- ここで止まると、サーバーの候補まで出なくなる
    vim.notify_once("Postfix templates failed: " .. items, vim.log.levels.ERROR)
    items = {}
  end
  local number = after_number(ctx.line, ctx.bounds.start_col - 1)
  return source:get_completions(ctx, function(response)
    vim.list_extend(response.items, items)
    -- 数値の後では、次の文字でもう一度ここを呼ばせる
    response.is_incomplete_forward = response.is_incomplete_forward or number
    callback(response)
  end)
end

--- 確定する候補に、式と . を消す編集を加える。直後の ; は、ひな形の ; と重なるので一緒に置き換える
---@param item blink.cmp.CompletionItem textEdit の範囲は、バイト単位に直してあること
---@return blink.cmp.CompletionItem
function M.finish(item)
  local range, from = item.textEdit.range, item.postfix.from
  item.additionalTextEdits = {
    { newText = "", range = { start = { line = from[1], character = from[2] }, ["end"] = vim.deepcopy(range.start) } },
  }
  if item.postfix.statement then
    local line = vim.api.nvim_buf_get_lines(0, range["end"].line, range["end"].line + 1, false)[1]
    local semicolon = line:sub(range["end"].character + 1):match("^%s*;")
    range["end"].character = range["end"].character + #(semicolon or "")
  end
  return item
end

--- 候補の並べ方。. の後では、メンバーとひな形を名前の一致で並べる
---@return (string|fun(a: blink.cmp.CompletionItem, b: blink.cmp.CompletionItem): boolean?)[]
function M.sorts()
  local by_score = { "score", "sort_text" }
  local before = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
  local typed = vim.api.nvim_get_mode().mode ~= "c" and spec() and before:match("%.([%w_]*)$")
  if not typed then
    return by_score -- Lua の関数を混ぜると、並べ替えが Rust で行われない
  end
  --- 小さいほど前に並べる
  local function rank(item)
    local name = item.filterText or item.label
    if item.postfix then
      return name == typed and 2 or vim.startswith(name, typed) and 4 or 5
    elseif item.source_id ~= "lsp" then
      return 5
    end
    return vim.startswith(name, typed) and 1 or vim.startswith(name:lower(), typed:lower()) and 3 or 5
  end
  return vim.list_extend({
    function(a, b)
      local left, right = rank(a), rank(b)
      if left ~= right then
        return left < right
      end
    end,
  }, by_score)
end

return M
