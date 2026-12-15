-- C と C++ の字下げ。本体の cindent に、行頭の : で始まる初期化子の並びだけを補う。
-- 性質は lua/config/examples/pairs.lua の E3、E4、E6。cinoptions は plugins/lang/cpp.lua にある
local syntax = require("config.syntax")

local M = {}

--- row 行（0 始まり）の { が、行頭の : で始まる初期化子の並びの後ろにあるとき、関数の宣言が始まる行を返す
---@param row integer
---@return integer?
local function declaration(row)
  local function line(at)
    return vim.api.nvim_buf_get_lines(0, at, at + 1, false)[1]
  end
  while not line(row):find("^%s*:[^:]") do
    row = row - 1 -- 減るので、先頭の行で止まる
    if row < 0 or not line(row):find(",%s*$") then
      return nil
    end
  end
  local close = row > 0 and line(row - 1):find("%)[^()]*$")
  local open = close and syntax.enclosing(row - 1, close - 1)(1)
  return open and open.row
end

--- indentexpr の値
---@return integer
function M.c()
  local lnum = vim.v.lnum
  local before = vim.fn.getline(vim.fn.prevnonblank(lnum - 1))
  local colon = before:match("^%s*:%f[^:]%s*") -- :: を除く
  if colon and before:find(",%s*$") and not before:gsub("%b()", ""):find("(", 1, true) then
    return #colon
  end
  local closes = vim.fn.getline(lnum):find("^%s*}") ~= nil
  if closes or before:find("{%s*$") then
    local open = syntax.enclosing(lnum - 1, 0)(1)
    local head = open and open.char == "{" and declaration(open.row)
    if head then
      return vim.fn.indent(head + 1) + (closes and 0 or vim.fn.shiftwidth())
    end
  end
  return vim.fn.cindent(lnum)
end

return M
