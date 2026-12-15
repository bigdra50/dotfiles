-- 対になる括弧と、;、行コメントの記号を、どこへ入れるかの判定。
-- 性質は lua/config/examples/pairs.lua の S1〜S6、A1、B1、B2、V1〜V6、E1、E5。scripts/nvim-pairs-test.lua が検査する
local syntax = require("config.syntax")

local M = {}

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

--- カーソルが文字列かコメントの中にあるか
local function cursor_in_literal(row, col)
  local parser = vim.treesitter.get_parser(0, nil, { error = false })
  if not parser then
    return false
  end
  parser:parse()
  local line = vim.api.nvim_get_current_line()
  return syntax.in_literal(row, col - 1) and (col >= #line or syntax.in_literal(row, col))
end

--- at（1 始まりのバイト位置）の前に ; を入れて構文解析し、誤りの数と、brace にある } の親の種類を返す
local function probe(lang, text, at, brace)
  local errors, root = syntax.parse(lang, text:sub(1, at - 1) .. ";" .. text:sub(at))
  if not root then
    return errors, ""
  end
  local _, row = text:sub(1, brace - 1):gsub("\n", "")
  local col = #text:sub(1, brace - 1):match("[^\n]*$")
  local node = root:descendant_for_range(row, col, row, col + 1)
  local parent = node and node:type() == "}" and node:parent()
  return errors, parent and parent:type() or ""
end

local ADDED = vim.api.nvim_create_namespace("pairs-added-semicolon")

--- 加えた ; の直後（row 行の col 桁）に目印を付ける。候補が入る前に付けると、その分だけ動く
local function mark_added(row, col)
  vim.api.nvim_buf_set_extmark(0, ADDED, row, col, { id = 1 })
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
end

--- 呼び出しの右に続く文字列が、; を加えても文を壊さないか
local function ends_statement(rest)
  return rest:find("^%s*$") ~= nil or rest:find("^%s*}") ~= nil or rest:find("^%s*/[/*]") ~= nil
end

--- 引数ヒントの見出し `f(int a) -> void` の、戻り値が無いか
---@param label string
---@return boolean
local function returns_nothing(label)
  local result = label:match("^.*%) %-> (.+)$")
  if not result or result == "void" then
    return result ~= nil
  end
  -- std::enable_if_t<条件> は void、std::enable_if_t<条件, 型> は型になる
  local name, args = result:match("^[%w_: ]-([%w_]+)(%b<>)$")
  if not name or not name:find("enable_if") then
    return false
  end
  local last = args:sub(2, -2):gsub("%b<>", ""):gsub("%b()", ""):match(",%s*([^,]*)$")
  return last == "void" or (last == nil and name == "enable_if_t")
end

local PENDING = vim.api.nvim_create_namespace("pairs-pending-semicolon")

--- mark の直前で閉じた呼び出しの引数ヒントを求め、どの定義も値を返さなければ ; を加える
---@param client_id integer
---@param mark integer PENDING の目印
local function finish_overloads(client_id, mark)
  local client, buf = vim.lsp.get_client_by_id(client_id), vim.api.nvim_get_current_buf()
  -- 記録中に加えると、再生の結果が記録と変わる
  if not client or vim.fn.reg_recording() ~= "" or vim.fn.reg_executing() ~= "" then
    return vim.api.nvim_buf_del_extmark(buf, PENDING, mark)
  end
  -- 候補が入るまでは、目印は置き換えに押されて ) の後ろへ動く。入った後は、続きを打っても動かないようにする。
  -- id を指定して置き直すだけでは、right_gravity は変わらない
  local at = vim.api.nvim_buf_get_extmark_by_id(buf, PENDING, mark, {})
  vim.api.nvim_buf_del_extmark(buf, PENDING, mark)
  mark = vim.api.nvim_buf_set_extmark(buf, PENDING, at[1], at[2], { right_gravity = false })
  local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
  client:request("textDocument/signatureHelp", params, function(_, result)
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    local row, col = unpack(vim.api.nvim_buf_get_extmark_by_id(buf, PENDING, mark, {}))
    vim.api.nvim_buf_del_extmark(buf, PENDING, mark)
    local signatures = type(result) == "table" and result.signatures or {}
    if
      not row
      or vim.api.nvim_get_current_buf() ~= buf
      or not vim.api.nvim_get_mode().mode:find("^[is]")
      or #signatures == 0
      or not vim.iter(signatures):all(function(signature)
        return returns_nothing(signature.label)
      end)
    then
      return
    end
    -- 待つ間に呼び出しを消したか、) の後ろへ続きを打った
    local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
    if line:sub(col, col) ~= ")" or not ends_statement(line:sub(col + 1)) then
      return
    end
    local cursor = vim.api.nvim_win_get_cursor(0)
    vim.api.nvim_buf_set_text(buf, row, col, row, col, { ";" })
    mark_added(row, col + 1)
    if cursor[1] == row + 1 and cursor[2] == col then
      vim.api.nvim_win_set_cursor(0, { row + 1, col + 1 })
    end
  end, buf)
end

--- 補完の候補が、値を返さない C++ の関数の呼び出しで、それだけで 1 つの文になるなら、; を加えた候補を返す。
--- clangd は多重定義を 1 件にまとめ、戻り値の型を返さない。その候補には、確定した後に呼ぶ関数も返す
---@param item blink.cmp.CompletionItem textEdit の範囲は、バイト単位に直してあること
---@return blink.cmp.CompletionItem item
---@return fun()? after
function M.finish_call(item)
  local edit, kinds = item.textEdit, vim.lsp.protocol.CompletionItemKind
  local overloaded = item.detail ~= nil and item.detail:find("^%[%d+ overloads%]$") ~= nil
  if
    vim.bo.filetype ~= "cpp"
    or not vim.list_contains({ kinds.Function, kinds.Method }, item.kind)
    or not (item.detail == "void" or overloaded) -- clangd は、戻り値の型を detail に入れる
    or not vim.endswith(edit.newText, ")") -- 関数のアドレスを取る場所では、括弧が付かない
  then
    return item
  end
  local row, from, to = edit.range.start.line, edit.range.start.character, edit.range["end"].character
  local rest = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]:sub(to + 1)
  if
    not ends_statement(rest) or not syntax.stands_alone("cpp", syntax.enclosing(row, from), { row, from }, { row, to })
  then
    return item
  end
  if overloaded then
    local mark = vim.api.nvim_buf_set_extmark(0, PENDING, row, to, {})
    return item, function()
      finish_overloads(item.client_id, mark)
    end
  end
  mark_added(row, to)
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
  local line, opener, level = vim.api.nvim_get_current_line(), syntax.enclosing(row, col), 0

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
    local text, start = syntax.excerpt(opener, row, col)
    local fewest = probe(lang, text, start + stop + 1, start + brace + 2)
    while brace do
      level = level + 1
      local open = opener(level)
      local before = open and syntax.text_before(open.row, open.col)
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
  local opener, level, depth = syntax.enclosing(row, opts.col - 1), 0, 0
  for char in opts.line:sub(opts.col):gmatch("[%(%)%[%]{}]") do
    if syntax.CLOSER[char] then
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
  local head = syntax.text_before(vim.api.nvim_win_get_cursor(0)[1] - 1, opts.col - 1)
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

--- カーソルが、行コメントの末尾にあるか。/// や --- のように記号の続く文書コメントは含めない
local function ends_line_comment()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line, leader = vim.api.nvim_get_current_line(), vim.bo.commentstring:match("^(%S+)%s*%%s%s*$")
  local parser = leader and line:sub(col + 1):find("^%s*$") and vim.treesitter.get_parser(0, nil, { error = false })
  if not parser then
    return false
  end
  parser:parse()
  local node = vim.treesitter.get_node({ pos = { row - 1, math.max(col - 1, 0) } })
  while node do -- 親をたどるので、根で止まる
    local start_row, start_col = node:start()
    if start_row ~= row - 1 then
      return false
    end
    if node:type():find("comment", 1, true) and vim.startswith(line:sub(start_col + 1), leader) then
      return not line:sub(start_col + 1 + #leader):find("^%p")
    end
    node = node:parent()
  end
  return false
end

--- Enter を打ったときに送るキー
---@return string
function M.enter()
  local buf, saved = vim.api.nvim_get_current_buf(), vim.bo.formatoptions
  if saved:find("r", 1, true) and ends_line_comment() then
    vim.bo.formatoptions = saved:gsub("r", "")
    vim.schedule(function() -- 返したキーが処理された後
      if vim.api.nvim_buf_is_valid(buf) then
        vim.bo[buf].formatoptions = saved
      end
    end)
  end
  return require("nvim-autopairs").autopairs_cr()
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
  -- clang-format は、最後の引数の後ろで閉じる。1 行の ) が残ると、打った ) と重なる
  npairs.get_rules("(")[1]:with_cr(function()
    return not vim.list_contains({ "c", "cpp" }, vim.bo.filetype)
  end)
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
  vim.keymap.set("i", "<CR>", M.enter, { expr = true, replace_keycodes = false, desc = "New line" })
end

return M
