local M = {}

-- デフォルトのアイコンセット
M.icons = {
  -- 私用領域の文字は編集の途中で消えやすいので、番号で書く
  diagnostics = {
    Error = "\u{f015a} ",
    Warn = "\u{f002a} ",
    Info = "\u{f02fd} ",
    Hint = "\u{f0336} ",
  },
  -- 空文字列にしない。Neovim 0.12 では表示する内容の無いサインが記録されず、nvim-dap のブレークポイントが登録されない。
  -- Nerd Font の私用領域の文字は編集の途中で消えやすいため、通常の Unicode の記号を使う
  dap = {
    Breakpoint = "●",
    BreakpointCondition = "◆",
    BreakpointRejected = "○",
    Stopped = "▶",
    LogPoint = "◇",
  },
  git = {
    added = "",
    modified = "",
    removed = "",
  },
  kinds = {
    Text = "",
    Method = "󰆧",
    Function = "󰊕",
    Constructor = "",
    Field = "󰇽",
    Variable = "󰂡",
    Class = "󰠱",
    Interface = "",
    Module = "",
    Property = "󰜢",
    Unit = "",
    Value = "󰎠",
    Enum = "",
    Keyword = "󰌋",
    Snippet = "",
    Color = "󰏘",
    File = "󰈙",
    Reference = "",
    Folder = "󰉋",
    EnumMember = "",
    Constant = "󰏿",
    Struct = "",
    Event = "",
    Operator = "󰆕",
    TypeParameter = "󰅲",
  },
}

-- サインを定義
function M.define(name, opts)
  vim.fn.sign_define(name, opts)
end

-- 複数のサインを一括定義
function M.define_signs(signs)
  for name, opts in pairs(signs) do
    M.define(name, opts)
  end
end

-- 診断サインをセットアップ
function M.setup_diagnostics(custom_icons)
  local icons = vim.tbl_extend("force", M.icons.diagnostics, custom_icons or {})

  local text = {}
  for name, icon in pairs(icons) do
    text[vim.diagnostic.severity[name:upper()]] = icon
  end

  -- 診断の設定も同時に行う
  vim.diagnostic.config({
    signs = { text = text },
    underline = true,
    update_in_insert = false,
    severity_sort = true,
    virtual_text = false,
    virtual_lines = {
      -- 使っていない変数や import のヒントは、文字の色だけで示す。行を挟むと、リンターの同じ指摘と重なる。
      -- nil を返した診断は、行を出さない
      format = function(diagnostic)
        if diagnostic.severity == vim.diagnostic.severity.HINT and (diagnostic._tags or {}).unnecessary then
          return nil
        end
        return diagnostic.code and ("%s: %s"):format(diagnostic.code, diagnostic.message) or diagnostic.message
      end,
    },
    float = {
      source = "always",
      border = "rounded",
    },
  })
  -- 起動時は init が先なので、ここは後から診断を設定し直したときだけ届く
  if package.loaded["design-time.diagnostics"] then
    require("design-time.diagnostics").install()
  end
end

-- DAPのサインをセットアップ
function M.setup_dap(custom_icons)
  local icons = vim.tbl_extend("force", M.icons.dap, custom_icons or {})

  local signs = {
    DapBreakpoint = {
      text = icons.Breakpoint,
      texthl = "DiagnosticError",
      linehl = "",
      numhl = "",
    },
    DapBreakpointCondition = {
      text = icons.BreakpointCondition,
      texthl = "DiagnosticError",
      linehl = "",
      numhl = "",
    },
    DapBreakpointRejected = {
      text = icons.BreakpointRejected,
      texthl = "DiagnosticError",
      linehl = "",
      numhl = "",
    },
    DapStopped = {
      text = icons.Stopped,
      texthl = "DiagnosticOk",
      linehl = "DapStoppedLine",
      numhl = "",
    },
    DapLogPoint = {
      text = icons.LogPoint,
      texthl = "DiagnosticInfo",
      linehl = "",
      numhl = "",
    },
  }

  M.define_signs(signs)
end

-- アイコンを取得
function M.get_icon(category, name)
  local category_icons = M.icons[category]
  if category_icons then
    return category_icons[name] or ""
  end
  return ""
end

-- カスタムアイコンセットを登録
function M.register_icons(category, icons)
  M.icons[category] = vim.tbl_extend("force", M.icons[category] or {}, icons)
end

return M
