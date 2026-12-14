-- 初めての操作で読み込みを待たせないよう、操作していない間に 1 つずつ済ませておく。
-- 対象は、言語に依らず使うプラグインと、このディレクトリで最近開いた言語のクエリ。
-- 言語専用のプラグインは入れない
local M = {}

-- 最後の打鍵からこの時間が過ぎるまで始めない。連続した打鍵の間隔より長く取る
local QUIET_MS = 200
-- 1 つ済ませるごとに間を空け、その間に入力を処理させる
local INTERVAL_MS = 40
-- 先にコンパイルする言語の数。cpp や haskell は 1 言語で 200 ms 近くかかるので絞る
local LANGS = 2

--- カレントディレクトリの下で最近開いたファイルの言語。新しい順で、多くても LANGS 個
---@return string[]
local function recent_langs()
  local langs = {}
  local cwd = vim.fs.normalize(vim.fn.getcwd()) .. "/"
  for _, file in ipairs(vim.v.oldfiles) do
    if #langs == LANGS then
      break
    end
    if vim.startswith(vim.fs.normalize(file), cwd) then
      local ft = vim.filetype.match({ filename = file })
      local lang = ft and vim.treesitter.language.get_lang(ft)
      if lang and not vim.list_contains(langs, lang) and vim.treesitter.language.add(lang) then
        table.insert(langs, lang)
      end
    end
  end
  return langs
end

--- 停止の根拠: 1 回ごとに queue が 1 つ減り、空になると止まる
---@param queue fun()[]
local function drain(queue)
  local last_key = 0
  local ns = vim.on_key(function()
    last_key = vim.uv.now()
  end)
  local timer = assert(vim.uv.new_timer())
  timer:start(
    INTERVAL_MS,
    INTERVAL_MS,
    vim.schedule_wrap(function()
      if timer:is_closing() or vim.uv.now() - last_key < QUIET_MS then
        return
      end
      local task = table.remove(queue, 1)
      if task then
        task()
      else
        timer:close()
        vim.on_key(nil, ns)
      end
    end)
  )
end

---@param plugins string[] 読み込む順に並べたプラグイン名
function M.setup(plugins)
  vim.api.nvim_create_autocmd("User", {
    pattern = "VeryLazy",
    once = true,
    callback = function()
      local queue = {} ---@type fun()[]
      for _, name in ipairs(plugins) do
        table.insert(queue, function()
          require("lazy").load({ plugins = { name } })
        end)
      end
      table.insert(queue, function()
        require("snacks.picker")
      end)
      for _, lang in ipairs(recent_langs()) do
        for _, query in ipairs(require("config.treesitter").QUERIES) do
          table.insert(queue, function()
            pcall(vim.treesitter.query.get, lang, query)
          end)
        end
      end
      drain(queue)
    end,
  })
end

return M
