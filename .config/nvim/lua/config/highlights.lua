-- フローティングウィンドウの配色。gruvbox-material の色を上書きする
--
-- 不変条件
--   * 背景は不透明で、どのプラグインの窓でも同じ色。枠と中身の背景も同じ色
--   * 枠線と見出しは、中身の文字と違う色
-- カラースキームの既定は、背景を透過にすると枠と中身の背景が食い違い、境目が読み取れない
local M = {}

--- 左の見た目にそろえるグループ
local LINKS = {
  NormalFloat = {
    "BlinkCmpDoc",
    "BlinkCmpDocSeparator",
    "BlinkCmpMenu",
    "BlinkCmpSignatureHelp",
    "KeyMenuNormal",
    "Pmenu",
    "RenameNormal",
    "SagaNormal",
    "SnacksInputNormal",
    "SnacksNormal",
    "SnacksPicker",
    "SnacksPickerInputCursorLine",
  },
  FloatBorder = {
    "BlinkCmpDocBorder",
    "BlinkCmpMenuBorder",
    "BlinkCmpSignatureHelpBorder",
    "DapUIFloatBorder",
    "KeyMenuFloatBorder",
    "PmenuBorder",
    "RenameBorder",
    "SagaBorder",
    "SnacksInputBorder",
    "SnacksPickerBorder",
  },
  FloatTitle = { "SagaTitle", "SnacksInputTitle", "SnacksPickerTitle" },
  FloatSelection = { "BlinkCmpMenuSelection", "PmenuSel", "SnacksPickerListCursorLine" },
}

--- 通知の枠に使う色。重要度ごとに変える
local LEVELS = { Error = "red", Warn = "yellow", Info = "blue", Debug = "grey1", Trace = "purple" }

local function apply()
  local config = vim.fn["gruvbox_material#get_configuration"]()
  local palette = vim.fn["gruvbox_material#get_palette"](config.background, config.foreground, config.colors_override)
  local function color(name)
    return palette[name][1]
  end
  local function set(name, spec)
    vim.api.nvim_set_hl(0, name, spec)
  end

  local bg = color("bg0")
  set("NormalFloat", { fg = color("fg1"), bg = bg })
  set("FloatBorder", { fg = color("grey2"), bg = bg })
  set("FloatTitle", { fg = color("orange"), bg = bg, bold = true })
  set("FloatSelection", { bg = color("bg5"), bold = true })
  for target, names in pairs(LINKS) do
    for _, name in ipairs(names) do
      set(name, { link = target })
    end
  end
  -- 既定は文字と背景を反転するだけなので、構文の色によっては文字が背景に埋もれる
  set("GitSignsAddInline", { fg = bg, bg = color("green") })
  set("GitSignsChangeInline", { fg = bg, bg = color("blue") })
  set("GitSignsDeleteInline", { fg = bg, bg = color("red") })
  for level, name in pairs(LEVELS) do
    set("SnacksNotifier" .. level, { link = "NormalFloat" })
    set("SnacksNotifierBorder" .. level, { fg = color(name), bg = bg })
    set("SnacksNotifierTitle" .. level, { fg = color(name), bg = bg, bold = true })
    set("SnacksNotifierIcon" .. level, { fg = color(name), bg = bg })
  end
end

--- colorscheme を実行する前に呼ぶ
function M.setup()
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = vim.api.nvim_create_augroup("FloatHighlights", { clear = true }),
    pattern = "gruvbox-material",
    callback = apply,
  })
end

return M
