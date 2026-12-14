-- カーソルのまわりの文だけを抜き出して構文解析する。編集の途中のテキストは閉じていない括弧などを含み、
-- バッファの構文木からは、式や文の範囲が決まらない
local M = {}

local SCAN_LINES = 200 -- 対応する開き括弧を、さかのぼって探す行数
M.CLOSER = { ["("] = ")", ["["] = "]", ["{"] = "}" }

--- row 行 col 列（0 始まり）の文字が、文字列かコメントの中か
function M.in_literal(row, col)
  local ok, node = pcall(vim.treesitter.get_node, { pos = { row, math.max(col, 0) } })
  node = ok and node or nil
  while node do
    local kind = node:type()
    if kind:find("interpolation", 1, true) or kind == "template_substitution" then
      return false
    elseif kind:find("comment", 1, true) or kind:find("string", 1, true) or kind:find("^char") then
      return true
    end
    node = node:parent()
  end
  return false
end

---@class Opener
---@field row integer
---@field col integer 0 始まり
---@field char string

--- カーソルを囲む開き括弧のうち、内側から i 番目を返す関数を作る。SCAN_LINES の中に無ければ nil を返す
---@return fun(i: integer): Opener?
function M.enclosing(row, col)
  local first = math.max(row - SCAN_LINES, 0)
  local lines = vim.api.nvim_buf_get_lines(0, first, row + 1, false)
  local r, c, depth, found = row, col, 0, {}
  local function search()
    while r >= first do
      local line = lines[r - first + 1]
      while c > 0 do
        local char = line:sub(c, c)
        c = c - 1
        if char:find("[%(%)%[%]{}]") and not M.in_literal(r, c) then
          if not M.CLOSER[char] then
            depth = depth + 1
          elseif depth > 0 then
            depth = depth - 1
          else
            return { row = r, col = c, char = char }
          end
        end
      end
      r = r - 1
      c = r >= first and #lines[r - first + 1] or 0
    end
  end
  return function(i)
    while #found < i do
      local opener = search()
      if not opener then
        return nil
      end
      table.insert(found, opener)
    end
    return found[i]
  end
end

--- text を構文解析し、誤りの数と根のノードを返す。パーサーが無ければ根は nil
---@return number errors
---@return TSNode? root
function M.parse(lang, text)
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, lang)
  if not ok then
    return math.huge, nil
  end
  local root, errors = parser:parse()[1]:root(), 0
  local function count(node)
    if node:type() == "ERROR" or node:missing() then
      errors = errors + 1
    end
    for child in node:iter_children() do
      if child:has_error() or child:missing() then
        count(child)
      end
    end
  end
  count(root)
  return errors, root
end

--- カーソルを囲む括弧の先頭の宣言から、カーソルの行までを抜き出し、残りの括弧を閉じたもの。
--- ファイル全体を構文解析すると、5000 行で 0.3 秒かかる
---@return string text
---@return integer start text の中での、カーソルの行の始まり（0 始まり）
function M.excerpt(opener, row, col)
  local open, first = {}, row
  while opener(#open + 1) do
    table.insert(open, opener(#open + 1))
    first = open[#open].row
  end
  local lines = vim.api.nvim_buf_get_lines(0, 0, row + 1, false)
  while
    first > 0
    and lines[first]:find("%S")
    and not lines[first]:find("[;{}]%s*$")
    and not lines[first]:find("^%s*[#/]")
  do
    first = first - 1 -- 宣言が { より前の行から始まるとき
  end
  local closers = {}
  for i = #open, 1, -1 do
    table.insert(closers, M.CLOSER[open[i].char])
  end
  for at, char in lines[row + 1]:sub(col + 1):gmatch("()([%(%)%[%]{}])") do
    if not M.in_literal(row, col + at - 1) then
      if M.CLOSER[char] then
        table.insert(closers, M.CLOSER[char])
      else
        table.remove(closers)
      end
    end
  end
  local head = table.concat(lines, "\n", first + 1, row + 1)
  return head .. "\n" .. table.concat(closers):reverse(), #head - #lines[row + 1]
end

--- カーソルの行で切ると閉じない #if と try を、行と桁を変えずに、閉じなくてよい形へ置き換える
function M.neutral(text)
  return (
    ("\n" .. text)
      :gsub("(\n[ \t]*)#[^\n]*", "%1")
      :gsub("%f[%w_]try(%s*{)", "   %1")
      :gsub("%f[%w_]catch[ \t]*%b()", function(clause)
        return "if(1)" .. (" "):rep(#clause - 5)
      end)
      :sub(2)
  )
end

-- 関数の外で、式だけの文を受け取る親のノード。マクロの呼び出しなどが並ぶ
local OUTSIDE_FUNCTIONS = { "compilation_unit", "declaration_list", "global_statement", "translation_unit" }

--- row 行 col 列より前にある、空白を除いた直前の文字列。行頭なら前の行を見る
function M.text_before(row, col)
  local text = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]:sub(1, col)
  while not text:find("%S") and row > 0 do
    row = row - 1
    text = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  end
  return vim.trim(text)
end

--- from から to まで（行と桁。0 始まり、to は含まない）を関数の呼び出しに置き換えると、それだけで 1 つの文になるか
---@param opener fun(i: integer): Opener? enclosing の返したもの
---@param from { [1]: integer, [2]: integer }
---@param to { [1]: integer, [2]: integer }
---@return boolean
function M.stands_alone(lang, opener, from, to)
  local inner = opener(1)
  if not inner or inner.char ~= "{" then
    return false
  end
  local text, start = M.excerpt(opener, to[1], to[2])
  local skipped = from[1] < to[1] and vim.api.nvim_buf_get_lines(0, from[1], to[1], false) or {}
  local above = #skipped > 0 and #table.concat(skipped, "\n") + 1 or 0
  local before, after = M.neutral(text:sub(1, start - above + from[2])), text:sub(start + to[2] + 1)
  local errors, root = M.parse(lang, before .. "f();" .. after)
  local without = M.parse(lang, before .. "f()" .. after)
  -- 初期化子の `T t{f()}` も、; を入れると関数の本体と読まれる。; が無いときの誤りの数と比べて見分ける。
  -- C# のパーサーは、ラムダの { f() } も誤りにしない
  local lambda = M.text_before(inner.row, inner.col):find("=>$") ~= nil
  if not root or errors > without or (errors == without and not lambda) then
    return false
  end
  local _, line = before:gsub("\n", "")
  local col = #before:match("[^\n]*$")
  local call = root:descendant_for_range(line, col, line, col + #"f()")
  local statement = call and call:parent()
  return statement ~= nil
    and statement:type() == "expression_statement"
    and not vim.list_contains(OUTSIDE_FUNCTIONS, statement:parent():type())
end

return M
