-- 言語によらないコード操作。<leader>c のキーから呼ぶ（割り当ては plugins/lsp.lua）
local M = {}

--- method に応えるサーバーがあるか。無ければ知らせる
---@param method string
---@return boolean
local function supported(method)
  if #vim.lsp.get_clients({ bufnr = 0, method = method }) > 0 then
    return true
  end
  vim.notify("No language server attached", vim.log.levels.WARN)
  return false
end

--- ファイル全体への操作を、選ばせずに実行する
---@param kind string LSP の code action の種類
local function apply_source_action(kind)
  if supported("textDocument/codeAction") then
    vim.lsp.buf.code_action({ context = { only = { kind }, diagnostics = {} }, apply = true })
  end
end

--- カーソル位置か選択範囲への操作の一覧
function M.actions()
  if supported("textDocument/codeAction") then
    vim.cmd("Lspsaga code_action")
  end
end

function M.organize_imports()
  -- Python では basedpyright も整理の操作を返す。保存時の整形と同じ ruff に絞る
  apply_source_action(vim.bo.filetype == "python" and "source.organizeImports.ruff" or "source.organizeImports")
end

function M.fix_all()
  apply_source_action("source.fixAll")
end

function M.rename()
  if supported("textDocument/rename") then
    vim.cmd("Lspsaga rename")
  end
end

return M
