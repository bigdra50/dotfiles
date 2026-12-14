-- 対になる括弧を入れるかと、; をどこへ入れるかの判定。性質は scripts/nvim-pairs-test.lua の S1〜S6、A1、B1、B2、V1〜V5
local M = {}

local SCAN_LINES = 200 -- 対応する開き括弧を、さかのぼって探す行数
local CLOSER = { ["("] = ")", ["["] = "]", ["{"] = "}" }

-- ; を右の閉じ括弧の外へ出す filetype
local SEMICOLON = { "c", "cpp", "cs", "javascript", "javascriptreact", "rust", "typescript", "typescriptreact" }
-- 中身が文ではなく値の並びになる、波括弧の親のノード
local VALUES = {
  "anonymous_object_creation_expression",
  "enumerator_list",
  "export_clause",
  "field_initializer_list",
  "initializer_expression",
  "initializer_list",
  "named_imports",
  "object",
  "object_pattern",
  "switch_expression",
  "use_list",
  "with_expression",
}

-- typescriptreact は含めない。タグを閉じる nvim-ts-autotag と、> の割り当てが重なる
M.GENERIC = { "c", "cpp", "cs", "rust", "swift", "typescript" }
-- 小文字で始まる名前の後ろでも < を閉じる filetype。ほかは、型の名前が大文字で始まる
local LOWER_GENERIC = { "cpp", "typescript" }

--- row 行 col 列（0 始まり）の文字が、文字列かコメントの中か
local function in_literal(row, col)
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

--- カーソルが文字列かコメントの中にあるか
local function cursor_in_literal(row, col)
  local parser = vim.treesitter.get_parser(0, nil, { error = false })
  if not parser then
    return false
  end
  parser:parse()
  local line = vim.api.nvim_get_current_line()
  return in_literal(row, col - 1) and (col >= #line or in_literal(row, col))
end

---@class Opener
---@field row integer
---@field col integer 0 始まり
---@field char string

--- カーソルを囲む開き括弧のうち、内側から i 番目を返す関数を作る。SCAN_LINES の中に無ければ nil を返す
---@return fun(i: integer): Opener?
local function enclosing(row, col)
  local first = math.max(row - SCAN_LINES, 0)
  local lines = vim.api.nvim_buf_get_lines(0, first, row + 1, false)
  local r, c, depth, found = row, col, 0, {}
  local function search()
    while r >= first do
      local line = lines[r - first + 1]
      while c > 0 do
        local char = line:sub(c, c)
        c = c - 1
        if char:find("[%(%)%[%]{}]") and not in_literal(r, c) then
          if not CLOSER[char] then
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

--- row 行 col 列より前にある、空白を除いた直前の文字列。行頭なら前の行を見る
local function text_before(row, col)
  local text = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]:sub(1, col)
  while not text:find("%S") and row > 0 do
    row = row - 1
    text = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  end
  return vim.trim(text)
end

--- text を構文解析し、誤りの数と根のノードを返す。パーサーが無ければ根は nil
---@return number errors
---@return TSNode? root
local function parse(lang, text)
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

--- at（1 始まりのバイト位置）の前に ; を入れて構文解析し、誤りの数と、brace にある } の親の種類を返す
local function probe(lang, text, at, brace)
  local errors, root = parse(lang, text:sub(1, at - 1) .. ";" .. text:sub(at))
  if not root then
    return errors, ""
  end
  local _, row = text:sub(1, brace - 1):gsub("\n", "")
  local col = #text:sub(1, brace - 1):match("[^\n]*$")
  local node = root:descendant_for_range(row, col, row, col + 1)
  local parent = node and node:type() == "}" and node:parent()
  return errors, parent and parent:type() or ""
end

--- カーソルを囲む括弧の先頭の宣言から、カーソルの行までを抜き出し、残りの括弧を閉じたもの。
--- ファイル全体を構文解析すると、5000 行で 0.3 秒かかる
---@return string text
---@return integer start text の中での、カーソルの行の始まり（0 始まり）
local function excerpt(opener, row, col)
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
    table.insert(closers, CLOSER[open[i].char])
  end
  for at, char in lines[row + 1]:sub(col + 1):gmatch("()([%(%)%[%]{}])") do
    if not in_literal(row, col + at - 1) then
      if CLOSER[char] then
        table.insert(closers, CLOSER[char])
      else
        table.remove(closers)
      end
    end
  end
  local head = table.concat(lines, "\n", first + 1, row + 1)
  return head .. "\n" .. table.concat(closers):reverse(), #head - #lines[row + 1]
end

-- 中に文が並ぶか、文を 1 つ取るノード
local STATEMENT_PARENTS = {
  "case_statement",
  "compound_statement",
  "do_statement",
  "else_clause",
  "for_range_loop",
  "for_statement",
  "if_statement",
  "labeled_statement",
  "while_statement",
}

--- カーソルの行で切ると閉じない #if と try を、行と桁を変えずに、閉じなくてよい形へ置き換える
local function neutral(text)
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

--- row 行の from から to まで（0 始まり、to は含まない）を関数の呼び出しに置き換えると、それだけで 1 つの文になるか
local function stands_alone(row, from, to)
  local opener = enclosing(row, from)
  if not opener(1) then
    return false -- 関数の外
  end
  local text, start = excerpt(opener, row, from)
  local before, after = neutral(text:sub(1, start + from)), text:sub(start + to + 1)
  local errors, root = parse("cpp", before .. "f();" .. after)
  -- 初期化子の `T t{f()}` も、; を入れると関数の本体と読まれる。; が無いときの誤りの数と比べて見分ける
  if not root or errors >= parse("cpp", before .. "f()" .. after) then
    return false
  end
  local _, line = before:gsub("\n", "")
  local node = root:descendant_for_range(line, from, line, from + 1)
  while node and node:type() ~= "call_expression" do
    node = node:parent()
  end
  local statement = node and node:parent()
  return statement ~= nil
    and statement:type() == "expression_statement"
    and vim.list_contains(STATEMENT_PARENTS, statement:parent():type())
end

local ADDED = vim.api.nvim_create_namespace("pairs-added-semicolon")

--- 補完の候補が、値を返さない C++ の関数の呼び出しで、それだけで 1 つの文になるなら、; を加えた候補を返す
---@param item blink.cmp.CompletionItem textEdit の範囲は、バイト単位に直してあること
---@return blink.cmp.CompletionItem
function M.finish_call(item)
  local edit, kinds = item.textEdit, vim.lsp.protocol.CompletionItemKind
  if
    vim.bo.filetype ~= "cpp"
    or not vim.list_contains({ kinds.Function, kinds.Method }, item.kind)
    or item.detail ~= "void" -- clangd は、戻り値の型を detail に入れる
    or not vim.endswith(edit.newText, ")") -- 関数のアドレスを取る場所では、括弧が付かない
  then
    return item
  end
  local row, from, to = edit.range.start.line, edit.range.start.character, edit.range["end"].character
  local rest = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]:sub(to + 1)
  if not (rest:find("^%s*$") or rest:find("^%s*}") or rest:find("^%s*/[/*]")) or not stands_alone(row, from, to) then
    return item
  end
  -- 候補が入ると、この目印は加えた ; の直後へ動く
  vim.api.nvim_buf_set_extmark(0, ADDED, row, to, { id = 1 })
  vim.schedule(function() -- スニペットの展開は、途中で挿入モードを一度抜ける
    vim.api.nvim_create_autocmd("ModeChanged", {
      group = vim.api.nvim_create_augroup("PairsAddedSemicolon", { clear = true }),
      callback = function(args)
        if args.match:find("^i.*:n") and not require("blink.cmp").snippet_active() then
          vim.api.nvim_buf_clear_namespace(args.buf, ADDED, 0, -1)
          return true
        end
      end,
    })
  end)
  return vim.tbl_deep_extend("force", item, { textEdit = { newText = edit.newText .. ";" } })
end

--- カーソルの直前が、finish_call の加えた ; か。1 度だけ真を返す
local function after_added(row, col)
  local mark = vim.api.nvim_buf_get_extmark_by_id(0, ADDED, 1, {})
  if mark[1] ~= row or mark[2] ~= col or vim.api.nvim_get_current_line():sub(col, col) ~= ";" then
    return false
  end
  return vim.api.nvim_buf_del_extmark(0, ADDED, 1)
end

--- ; を開き括弧の中に残すか。for の ( と、Rust の [値; 個数]
local function keeps_semicolon(row, col, stop_row, stop_col)
  local line = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
  if line:sub(col + 1, col + 1) == "(" then
    return line:sub(1, col):find("%f[%w_]for%s*$") ~= nil
  end
  if vim.bo.filetype ~= "rust" or line:sub(1, col):find("[%w_%)%]]$") then
    return false -- 添字
  end
  local inside = vim.api.nvim_buf_get_text(0, row, col + 1, stop_row, stop_col, {})
  return not table.concat(inside):find("[;,]")
end

--- ; を打ったときに送るキー。文の終わりまでの閉じ括弧を越えてから入れる
---@return string
function M.semicolon()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  if after_added(row, col) then
    return ""
  end
  if not vim.list_contains(SEMICOLON, vim.bo.filetype) or cursor_in_literal(row, col) then
    return ";"
  end
  local line, opener, level = vim.api.nvim_get_current_line(), enclosing(row, col), 0

  --- pos の右に続く ) と ] を越えた位置と、その次の } の位置（無ければ nil）
  local function skip(pos)
    while true do
      local at = line:match("^%s*()", pos + 1)
      local char = line:sub(at, at)
      if char == "}" then
        return pos, at - 1
      elseif char ~= ")" and char ~= "]" then
        return pos
      end
      local open = opener(level + 1)
      if not open or keeps_semicolon(open.row, open.col, row, pos) then
        return pos
      end
      level, pos = level + 1, at
    end
  end

  local stop, brace = skip(col)
  if brace then
    -- } が、文の並ぶブロックと値の並び（初期化子など）のどちらを閉じるかは、; を入れてみないと分からない。
    -- } を越えるごとに構文解析して、誤りが最も少ない場所を選ぶ
    local lang = vim.treesitter.language.get_lang(vim.bo.filetype) or vim.bo.filetype
    local text, start = excerpt(opener, row, col)
    local fewest = probe(lang, text, start + stop + 1, start + brace + 2)
    while brace do
      level = level + 1
      local open = opener(level)
      local before = open and text_before(open.row, open.col)
      if not before or before:find("=>$") then
        break -- 本体が { } のラムダ
      end
      local outer, next_brace = skip(brace + 1)
      local errors, kind = probe(lang, text, start + outer + 1, start + brace + 1)
      -- 同数になる `void f() { g() }` の { } を、cpp のパーサーは初期化子と読む
      local tie = errors == fewest and vim.list_contains(VALUES, kind) and not before:find("%)$")
      if errors < fewest or tie then
        fewest, stop = errors, outer
      end
      brace = next_brace
    end
  end

  local rest = line:sub(stop + 1)
  local right = vim.keycode("<C-g>U<Right>") -- 編集を 1 つのままにして、u と . を保つ
  if rest:find("^%s*;") then
    return right:rep(vim.fn.strchars(line:sub(col + 1, stop) .. rest:match("^%s*;")))
  elseif rest:find("^%s*$") or rest:find("^%s*[%)%]}]") or rest:find("^%s*/[/*]") then
    return right:rep(vim.fn.strchars(line:sub(col + 1, stop))) .. ";"
  end
  return ";"
end

--- name が、バッファの中で変数として宣言されているか、代入されているか
local function is_variable(name)
  local pattern = "%f[%w_]" .. name .. "%f[^%w_]()"
  for _, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    local from, _, to = line:find(pattern)
    while from do
      local before, after = line:sub(1, from - 1), line:sub(to)
      local word = before:match("([%w_]+)%s+$") or before:match("[>&*%]]%s*$")
      local introduces = word and not vim.list_contains({ "class", "new", "struct", "typename", "using" }, word)
      if (introduces and after:find("^%s*[=;,:%)%[{]")) or after:find("^%s*[%+%-%*/]?=[^=]") or after:find("^%+%+") then
        return true
      end
      from, _, to = line:find(pattern, to)
    end
  end
  return false
end

--- before の直後の < が、不等号ではなく型引数などの開き括弧か
---@param before string カーソルより前の文字列
---@param ft string
---@return boolean
function M.opens_generic(before, ft)
  if ft == "c" or ft == "cpp" then
    if before:find("^%s*#%s*include%s*$") or (ft == "cpp" and before:find("%f[%w_]template%s*$")) then
      return true
    end
  end
  if ft == "c" then
    return false
  elseif ft == "rust" and (before:find("::$") or before:find("%f[%w_]impl$") or before:find("%f[%w_]fn%s+[%w_]+$")) then
    return true
  end
  if ft == "cs" and before:find("%.%u$") then
    return true -- UI Toolkit の root.Q<T>()
  end
  local name = before:match("%f[%w_]([%a_][%w_]*)$")
  if not name or name == "operator" or name:find("^[%u%d_]+$") then
    return false -- MAX_SIZE のような定数
  elseif name:find("^%u") or before:find("::" .. name .. "$") then
    return true
  end
  return vim.list_contains(LOWER_GENERIC, ft) and not is_variable(name)
end

--- 開き括弧を打つ位置の右にある閉じ括弧が、前にある開き括弧の相手か。相手が無い ) の前では、( だけを補う
local function balanced(opts)
  if opts.next_char ~= opts.rule.end_pair then
    return nil
  end
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local opener, level, depth = enclosing(row, opts.col - 1), 0, 0
  for char in opts.line:sub(opts.col):gmatch("[%(%)%[%]{}]") do
    if CLOSER[char] then
      depth = depth + 1
    elseif depth > 0 then
      depth = depth - 1
    else
      level = level + 1
      if not opener(level) then
        return false
      end
    end
  end
end

--- class や struct の定義の { か。閉じた後に ; が要る
local function opens_type(opts)
  if opts.line:sub(opts.col):find("%S") then
    return false
  end
  local head = text_before(vim.api.nvim_win_get_cursor(0)[1] - 1, opts.col - 1)
  head = head:gsub("^typedef%s+", ""):gsub("^template%s*%b<>%s*", "")
  local word = head:match("^(%a+)%f[^%w_]")
  return vim.list_contains({ "class", "enum", "struct", "union" }, word) and not head:find("[=%(%);{}]")
end

--- 閉じた直後に < の続きとして =、<、空白を打ったら、不等号だったとみて > を消す
local function watch_comparison()
  vim.api.nvim_create_autocmd("InsertCharPre", {
    group = vim.api.nvim_create_augroup("config_pairs", {}),
    callback = function()
      local typed = vim.v.char
      local row, col = unpack(vim.api.nvim_win_get_cursor(0))
      if not typed:find("^[ =<]$") or vim.api.nvim_get_current_line():sub(col, col + 1) ~= "<>" then
        return
      end
      vim.schedule(function()
        if vim.api.nvim_get_current_line():sub(col, col + 2) == "<" .. typed .. ">" then
          vim.api.nvim_buf_set_text(0, row - 1, col + 1, row - 1, col + 2, {})
        end
      end)
    end,
  })
end

function M.setup(opts)
  local npairs, cond = require("nvim-autopairs"), require("nvim-autopairs.conds")
  local Rule = require("nvim-autopairs.rule")
  -- 標準の判定は 1 行の中だけで数えるので、複数行の呼び出しの最後の行で閉じない
  npairs.setup(vim.tbl_extend("force", opts, { enable_check_bracket_line = false }))
  for _, open in ipairs({ "(", "[", "{" }) do
    for _, rule in ipairs(npairs.get_rules(open)) do
      rule:with_pair(balanced):with_move(cond.is_bracket_line_move())
    end
  end
  local function deletes_type(o)
    return opens_type({ line = o.line:sub(1, o.col - 1), col = o.col })
  end
  npairs
    .get_rules("{")[1]
    :with_pair(function(o)
      if vim.list_contains({ "c", "cpp" }, vim.bo.filetype) and opens_type(o) then
        return false
      end
    end, 1)
    :with_del(function(o)
      if o.line:sub(o.col + 1, o.col + 2) == "};" and deletes_type(o) then
        return false
      end
    end)
  npairs.add_rules({
    Rule("{", "};", { "c", "cpp" }):with_pair(opens_type):with_move(cond.none()):with_del(deletes_type),
    Rule("<", ">", M.GENERIC):with_pair(function(o)
      local row = vim.api.nvim_win_get_cursor(0)[1] - 1
      return not cursor_in_literal(row, o.col - 1) and M.opens_generic(o.line:sub(1, o.col - 1), vim.bo.filetype)
    end):with_move(function(o)
      return o.char == ">" and not o.line:sub(1, o.col - 1):find("[%-=]$") -- -> と =>
    end),
  })
  watch_comparison()
  vim.keymap.set(
    "i",
    ";",
    M.semicolon,
    { expr = true, replace_keycodes = false, desc = "Semicolon after closing brackets" }
  )
end

return M
