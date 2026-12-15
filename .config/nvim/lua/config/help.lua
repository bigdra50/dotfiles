-- <leader>? が出す、今のバッファの使い方。押した時点の設定とバッファの状態から組み立てる
-- 例は lua/config/examples の表から取る。表はテストが流すので、出る例はテストで確かめた動きになる
-- 性質は scripts/nvim-help-test.lua の H1〜H8
local M = {}

local MAX_EXAMPLES = 3 -- 性質ごとに出す例の数。表は典型的な例から並ぶ
local MODES = { "n", "x", "s", "o", "i", "t", "c" }
local MODE_NAMES = {
  n = "ノーマル",
  x = "ビジュアル",
  s = "選択",
  o = "オペレーター待ち",
  i = "挿入",
  t = "ターミナル",
  c = "コマンドライン",
}
local KINDS = { "typed", "completed", "styled", "expanded", "offered" }
local OFFERED =
  { SE = "すべてのひな形が出る", E = "式を包むひな形だけ出る", [""] = "ひな形は出ない" }
local SECTIONS = { { "postfix", "ひな形の性質と例" }, { "pairs", "括弧と ; の性質と例" } }

---@class help.Key
---@field mode string
---@field raw string nvim_get_keymap の lhs
---@field lhs string 表示の形。<leader> で始まるキーは <leader> と書く
---@field desc string
---@field buffer boolean このバッファだけのキー
---@field group? string <leader> の続きのまとまりの名前

---@class help.Example
---@field before string[] 打つ前の、変わる行だけ。共通の字下げは省く
---@field keys string 打つキー
---@field after string[] 打った後の、変わる行だけ。出る場所の例では空
---@field note? string
---@field source { kind: string, index: integer } 表の中の位置

---@class help.Rule
---@field id string
---@field text string
---@field examples help.Example[]
---@field total integer この filetype の例の数

---@class help.Facts
---@field name string
---@field ft string
---@field servers { name: string, cmd?: string, root?: string }[]
---@field save { on: boolean, found?: string, files?: string[] }
---@field formatters { name: string, server: boolean }[]
---@field typing { label: string, server: string, chars: string[] }[]
---@field indent { kind: string, width: integer, spaces: boolean, continuation?: integer, initializer?: integer }
---@field linters string[]
---@field postfix { name: string, text: string, statement: boolean }[]
---@field rules table<string, help.Rule[]> pairs と postfix
---@field keys help.Key[]
---@field groups { raw: string, lhs: string, name: string }[]

local function home(path)
  local dir = vim.uv.os_homedir()
  return dir and vim.startswith(path, dir) and "~" .. path:sub(#dir + 1) or path
end

--- テストの記法を、打つキーの形にする
local function shown_keys(keys)
  local out = keys:gsub("<MENU>", ""):gsub("<IDLE>", ""):gsub("<WAIT>", ""):gsub("<lt>", "<")
  return (out:gsub("\r", "<CR>"):gsub("\b", "<BS>"))
end

local CONTROL =
  { ["if"] = true, ["for"] = true, ["while"] = true, switch = true, catch = true, using = true, lock = true }

--- first と last が、関数や class の本体を囲む行か。例の多くは、関数の本体の中に書いてある
local function wraps(first, last)
  if vim.trim(last) ~= "}" or not first:find("{%s*$") then
    return false
  end
  local word = first:match("^%s*([%w_]+)")
  return word == "class"
    or word == "struct"
    or word == "namespace"
    or not CONTROL[word] and first:find("^%s*[%w_:<>*&]+%s+[%w_:~]+%s*%b()[%w%s]*{%s*$") ~= nil
end

--- 前後で変わらない行と、共通の字下げを省く。after が無ければ、関数や class の本体を囲む行を省く
---@param before string
---@param after? string
---@return string[], string[]
local function changed(before, after)
  local a = vim.split(before, "␤", { plain = true })
  local b = after and vim.split(after, "␤", { plain = true }) or {}
  if after then
    while #a > 1 and #b > 1 and a[1] == b[1] do
      table.remove(a, 1)
      table.remove(b, 1)
    end
    while #a > 1 and #b > 1 and a[#a] == b[#b] do
      table.remove(a)
      table.remove(b)
    end
  else
    while #a > 2 and wraps(a[1], a[#a]) do
      a = vim.list_slice(a, 2, #a - 1)
    end
  end
  local indent
  for _, line in ipairs(vim.list_extend(vim.list_slice(a), b)) do
    if line:find("%S") then
      indent = math.min(indent or math.huge, #line:match("^%s*"))
    end
  end
  local function dedent(lines)
    return vim.tbl_map(function(line)
      return line:sub((indent or 0) + 1)
    end, lines)
  end
  return dedent(a), dedent(b)
end

--- 表の例の、filetype、打つ前、打つキー、打った後、添える説明
local function parts(kind, case)
  if kind == "typed" then
    return case[1], case[2], case[3], case[4]
  elseif kind == "completed" then
    local items = vim.tbl_map(function(item)
      return item.detail and ("%s: %s"):format(item.label, item.detail) or item.label
    end, case[1])
    return case.ft or "cpp", case[2], case[3] .. case[4], case[5], "候補 " .. table.concat(items, "、")
  elseif kind == "styled" then
    return case[3], case[4], case[5], case[6], ("%s: %s"):format(case[1], table.concat(case[2], "、"))
  end
  local ft = vim.filetype.match({ filename = case[2] }) or ""
  if kind == "expanded" then
    local note = case.members and "メンバー " .. table.concat(case.members, "、") or nil
    return ft, case[3], case[4], case[5], note
  end
  return ft, case[3], "", nil, OFFERED[case[4]]
end

---@param file string lua/config/examples の下のファイルの名前
---@param ft string
---@return help.Rule[]
local function rules(file, ft)
  local found = {}
  for _, rule in ipairs(require("config.examples." .. file).rules) do
    local examples, total = {}, 0
    for _, kind in ipairs(KINDS) do
      for index, case in ipairs(rule[kind] or {}) do
        local case_ft, before, keys, after, note = parts(kind, case)
        if case_ft == ft then
          total = total + 1
          if #examples < MAX_EXAMPLES then
            local lines_before, lines_after = changed(before, after)
            table.insert(examples, {
              before = lines_before,
              keys = shown_keys(keys),
              after = lines_after,
              note = note,
              source = { kind = kind, index = index },
            })
          end
        end
      end
    end
    if total > 0 then
      table.insert(found, { id = rule[1], text = rule[2], examples = examples, total = total })
    end
  end
  return found
end

local function servers(buf)
  return vim.tbl_map(function(client)
    local cmd = client.config.cmd
    return {
      name = client.name,
      cmd = type(cmd) == "table" and home(table.concat(cmd, " ")) or nil,
      root = client.root_dir and home(client.root_dir) or nil,
    }
  end, vim.lsp.get_clients({ bufnr = buf }))
end

local function save(buf, rule)
  local format = require("config.format")
  if type(rule) == "table" then
    return { on = format.on_save(buf), found = format.find_up(buf, rule), files = vim.list_slice(rule) }
  end
  return { on = format.on_save(buf) }
end

--- conform に渡すフォーマッタ。無ければ conform は言語サーバーで整形する（lsp_format = "fallback"）
local function formatters(buf, spec)
  if type(spec) == "function" then
    local ok, result = pcall(spec, buf)
    spec = ok and result or nil
  end
  local found = {}
  spec = type(spec) == "table" and spec or {}
  if type(spec.name) == "string" and spec.lsp_format == "prefer" then
    table.insert(found, { name = spec.name, server = true }) -- config.format.web が言語サーバーを選んだとき
  end
  for _, name in ipairs(spec) do
    if type(name) == "string" then
      table.insert(found, { name = name, server = false })
    end
  end
  if #found == 0 then
    for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf, method = "textDocument/formatting" })) do
      table.insert(found, { name = client.name, server = true })
    end
  end
  return found
end

local function indent(buf)
  local bo = vim.bo[buf]
  local result = { width = bo.shiftwidth > 0 and bo.shiftwidth or bo.tabstop, spaces = bo.expandtab }
  if bo.indentexpr:find("config.indent", 1, true) or (bo.indentexpr == "" and bo.cindent) then
    result.kind = "cindent"
    for item in vim.gsplit(bo.cinoptions, ",", { plain = true }) do
      local key, value = item:match("^([+p])(%-?%d+)$")
      if key then
        result[key == "+" and "continuation" or "initializer"] = tonumber(value)
      end
    end
  elseif bo.indentexpr:find("treesitter", 1, true) then
    result.kind = "Treesitter"
  else
    result.kind = bo.indentexpr ~= "" and bo.indentexpr or "前の行に合わせる"
  end
  return result
end

--- ひな形の本体を、打った後の形にする。<expr> は式、欄は仮の文字
local function readable(body)
  local fields = {}
  for n, text in body:gmatch("%${(%d+):([^}]*)}") do
    fields[n] = fields[n] or text
  end
  local text = body:gsub("<expr>", "expr"):gsub("<operand>", "expr"):gsub("%${(%d+):([^}]*)}", "%2")
  text = text:gsub("%${?(%d+)}?", function(n)
    return fields[n] or "" -- 同じ番号の欄と同じ文字になる
  end)
  return vim.trim((text:gsub("%s+", " ")))
end

local function postfix(spec)
  local found = {}
  for name, template in pairs(spec and spec.templates or {}) do
    table.insert(found, { name = name, text = readable(template[1]), statement = template.statement == true })
  end
  table.sort(found, function(a, b)
    return a.name < b.name
  end)
  return found
end

--- Neovim 本体が入れたキーか。本体の Lua の関数は、出どころが @vim/ で始まる
local function is_default(map)
  local source = map.callback and debug.getinfo(map.callback, "S").source or ""
  return (map.desc or ""):find("^:help .+%-default$") ~= nil
    or source:find("^@vim/") ~= nil
    or source:find(vim.env.VIMRUNTIME, 1, true) ~= nil
end

local function display(lhs)
  local leader = vim.g.mapleader or "\\"
  if leader ~= "" and vim.startswith(lhs, leader) then
    return "<leader>" .. display(lhs:sub(#leader + 1))
  end
  return (lhs:gsub(" ", "<Space>"))
end

--- desc を持つキーと、<leader> の続きのまとまり。まとまりは、続きのキーを持つ <leader> のキーの desc から作る
local function keymaps(buf)
  local maps = {}
  for _, buffer in ipairs({ true, false }) do
    for _, mode in ipairs(MODES) do
      local list = buffer and vim.api.nvim_buf_get_keymap(buf, mode) or vim.api.nvim_get_keymap(mode)
      for _, map in ipairs(list) do
        if map.desc and map.desc ~= "" and not map.lhs:find("^<Plug>") and not is_default(map) then
          table.insert(maps, { mode = mode, raw = map.lhs, lhs = display(map.lhs), desc = map.desc, buffer = buffer })
        end
      end
    end
  end
  local groups, is_group = {}, {}
  for _, map in ipairs(maps) do
    if map.mode == "n" and not map.buffer and map.lhs:find("^<leader>.") then
      for _, other in ipairs(maps) do
        if other.mode == "n" and #other.lhs > #map.lhs and vim.startswith(other.lhs, map.lhs) then
          table.insert(groups, { raw = map.raw, lhs = map.lhs, name = map.desc })
          is_group[map] = true
          break
        end
      end
    end
  end
  table.sort(groups, function(a, b)
    return a.lhs < b.lhs
  end)
  local keys = {}
  for _, map in ipairs(maps) do
    if not is_group[map] then
      local best
      for _, group in ipairs(groups) do
        if vim.startswith(map.lhs, group.lhs) and (not best or #group.lhs > #best.lhs) then
          best = group
        end
      end
      map.group = best and best.name
      table.insert(keys, map)
    end
  end
  return keys, groups
end

---@param buf integer 0 は今のバッファ
---@return help.Facts
function M.collect(buf)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local ft = vim.bo[buf].filetype
  local lang = require("config.lang").all()
  local path = vim.api.nvim_buf_get_name(buf)
  local keys, groups = keymaps(buf)
  return {
    name = path ~= "" and vim.fs.basename(path) or "[No Name]",
    ft = ft,
    servers = servers(buf),
    save = save(buf, lang.save[ft]),
    formatters = formatters(buf, lang.formatters[ft]),
    typing = require("config.typing").triggers(buf),
    indent = indent(buf),
    linters = vim.list_slice(lang.linters[ft] or {}),
    postfix = postfix(lang.postfix[ft]),
    rules = { pairs = rules("pairs", ft), postfix = rules("postfix", ft) },
    keys = keys,
    groups = groups,
  }
end

local function code(text)
  if text == "" then
    return "（空の行）"
  end
  return text:find("`", 1, true) and "`` " .. text .. " ``" or "`" .. text .. "`"
end

local function char_name(ch)
  return ch == "\n" and "Enter" or code(ch)
end

---@param lines string[]
---@param example help.Example
---@param lang string
local function add_example(lines, example, lang)
  local note = example.note and ("（%s）"):format(example.note) or ""
  local keys = example.keys ~= "" and "  " .. code(example.keys) or ""
  local function block(text)
    table.insert(lines, "```" .. lang)
    vim.list_extend(lines, text)
    table.insert(lines, "```")
  end
  if #example.before == 1 and #example.after <= 1 then
    local after = example.after[1] and "  →  " .. code(example.after[1]) or ""
    table.insert(lines, ("- %s%s%s%s"):format(code(example.before[1]), keys, after, note))
  elseif #example.before == 1 then
    table.insert(lines, ("- %s%s  →%s"):format(code(example.before[1]), keys, note))
    block(example.after)
  else
    block(example.before)
    if #example.after > 0 then
      table.insert(lines, vim.trim(keys .. "  →" .. note))
      block(example.after)
    elseif note ~= "" then
      table.insert(lines, note)
    end
  end
end

--- 同じ lhs と desc を、複数のモードで登録したキーを 1 つにまとめる。modes は MODES の順
---@param keys help.Key[]
---@return (help.Key|{ modes: string[] })[]
local function merge(keys)
  local merged, index = {}, {}
  for _, key in ipairs(keys) do
    local id = table.concat({ key.lhs, key.desc, tostring(key.buffer) }, "\0")
    if index[id] then
      table.insert(index[id].modes, key.mode)
    else
      index[id] = vim.tbl_extend("force", key, { modes = { key.mode } })
      table.insert(merged, index[id])
    end
  end
  for _, key in ipairs(merged) do
    table.sort(key.modes, function(a, b)
      return vim.fn.index(MODES, a) < vim.fn.index(MODES, b)
    end)
  end
  return merged
end

---@param skip? string 節の見出しで示したモード。添えない。無ければ、すべてのモードを添える
local function add_keys(lines, keys, skip)
  -- desc とモードが同じキーは 1 行に並べる。nvim-autopairs は、括弧ごとに同じ desc のキーを入れる
  local rows, index = {}, {}
  for _, key in ipairs(keys) do
    local modes = vim.tbl_map(
      function(mode)
        return MODE_NAMES[mode]
      end,
      vim.tbl_filter(function(mode)
        return mode ~= skip
      end, key.modes)
    )
    local note = #modes == 0 and "" or ("（%s%s）"):format(table.concat(modes, "、"), skip and "でも" or "")
    local id = key.desc .. "\0" .. note
    if index[id] then
      table.insert(index[id].lhs, code(key.lhs))
    else
      index[id] = { lhs = { code(key.lhs) }, text = key.desc .. note }
      table.insert(rows, index[id])
    end
  end
  local width = 0
  for _, row in ipairs(rows) do
    row.lhs = table.concat(row.lhs, " ")
    width = math.max(width, math.min(20, vim.fn.strdisplaywidth(row.lhs)))
  end
  for _, row in ipairs(rows) do
    local pad = (" "):rep(math.max(0, width - vim.fn.strdisplaywidth(row.lhs)))
    table.insert(lines, ("- %s%s  %s"):format(row.lhs, pad, row.text))
  end
end

---@param facts help.Facts
---@return string[]
function M.render(facts)
  local lines = { ("# %s（%s）"):format(facts.name, facts.ft ~= "" and facts.ft or "filetype なし") }
  local function section(title)
    vim.list_extend(lines, { "", "## " .. title })
  end

  if #facts.servers > 0 then
    section("言語サーバー")
    for _, server in ipairs(facts.servers) do
      local root = server.root and ("（%s）"):format(server.root) or ""
      table.insert(lines, ("- %s%s%s"):format(server.name, server.cmd and "  " .. code(server.cmd) or "", root))
    end
  end

  local format = {}
  if facts.save.on then
    table.insert(
      format,
      "- 保存時: する" .. (facts.save.found and ("（%s）"):format(home(facts.save.found)) or "")
    )
  elseif facts.save.files then
    local files = table.concat(vim.tbl_map(code, vim.list_slice(facts.save.files, 1, 3)), " か ")
    local more = #facts.save.files > 3 and (" など、%d 種のどれか"):format(#facts.save.files) or ""
    table.insert(format, ("- 保存時: しない。上の階層に %s%s を置くとする"):format(files, more))
  end
  for _, trigger in ipairs(facts.typing) do
    local chars = table.concat(vim.tbl_map(char_name, trigger.chars), "、")
    table.insert(format, ("- 入力中: %s を打ったとき%s（%s）"):format(chars, trigger.label, trigger.server))
  end
  if #facts.formatters > 0 then
    local names = vim.tbl_map(function(f)
      return f.server and f.name .. "（言語サーバー）" or f.name
    end, facts.formatters)
    table.insert(format, "- 整形するもの: " .. table.concat(names, "、"))
  end
  if #format > 0 then
    section("整形")
    vim.list_extend(lines, format)
  end

  if facts.ft ~= "" then
    section("字下げ")
    local indent = facts.indent
    local widths = {}
    if indent.continuation then
      table.insert(widths, ("続きの行 %d"):format(indent.continuation))
    end
    if indent.initializer then
      table.insert(widths, ("初期化子 %d"):format(indent.initializer))
    end
    local detail = #widths > 0 and "。" .. table.concat(widths, "、") or ""
    local unit = ("1 段 %d 文字の%s"):format(indent.width, indent.spaces and "空白" or "タブ")
    table.insert(lines, ("- %s%s。%s"):format(indent.kind, detail, unit))
  end

  if #facts.linters > 0 then
    section("リンター")
    table.insert(lines, "- " .. table.concat(facts.linters, "、"))
  end

  if #facts.postfix > 0 then
    section("ひな形（式の後ろに .名前）")
    local width = 0
    for _, p in ipairs(facts.postfix) do
      width = math.max(width, #p.name)
    end
    for _, p in ipairs(facts.postfix) do
      local kind = p.statement and "文" or "式"
      table.insert(lines, ("- %s%s  %s  %s"):format(code(p.name), (" "):rep(width - #p.name), kind, code(p.text)))
    end
  end

  for _, s in ipairs(SECTIONS) do
    local file, title = unpack(s)
    if #(facts.rules[file] or {}) > 0 then
      section(title)
      table.insert(lines, "`|` と `¦` はカーソルの位置")
      for _, rule in ipairs(facts.rules[file]) do
        vim.list_extend(lines, { "", ("### %s %s"):format(rule.id, rule.text) })
        for _, example in ipairs(rule.examples) do
          add_example(lines, example, facts.ft)
        end
      end
    end
  end

  local keys = merge(facts.keys)
  table.sort(keys, function(a, b)
    return a.lhs < b.lhs
  end)
  local own = vim.tbl_filter(function(key)
    return key.buffer
  end, keys)
  if #own > 0 then
    section("このバッファだけのキー")
    add_keys(lines, own)
  end

  local global = vim.tbl_filter(function(key)
    return not key.buffer
  end, keys)
  section("キー（<leader>fk で検索）")
  for _, group in ipairs(facts.groups) do
    local members = vim.tbl_filter(function(key)
      return key.mode == "n" and key.group == group.name
    end, global)
    if #members > 0 then
      vim.list_extend(lines, { "", ("### %s %s"):format(group.name, code(group.lhs)) })
      add_keys(lines, members, "n")
    end
  end
  for _, mode in ipairs(MODES) do
    local rest = vim.tbl_filter(function(key)
      return key.mode == mode and not (mode == "n" and key.group)
    end, global)
    if #rest > 0 then
      vim.list_extend(lines, { "", "### " .. MODE_NAMES[mode] .. (mode == "n" and "（そのほか）" or "") })
      add_keys(lines, rest, mode)
    end
  end
  return lines
end

--- 今のバッファの説明を小窓で開く。説明の中で押すと閉じる
function M.toggle()
  if vim.b.config_help then
    return vim.api.nvim_win_close(0, true)
  end
  local facts = M.collect(0)
  local lines = M.render(facts)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.b[buf].config_help = true
  local width = math.max(1, math.min(100, vim.o.columns - 4))
  local height = math.max(1, math.min(#lines, vim.o.lines - 6))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2),
    border = vim.o.winborder == "" and "rounded" or nil, -- 題名には枠が要る
    title = " " .. facts.name .. " ",
    title_pos = "center",
  })
  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].conceallevel = 2
  -- filetype を付けると、Markdown の言語サーバーが起動する
  pcall(vim.treesitter.start, buf, "markdown")
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, function()
      vim.api.nvim_win_close(win, true)
    end, { buffer = buf, nowait = true, desc = "Close help" })
  end
end

return M
