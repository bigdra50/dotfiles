-- 言語サーバーを、その filetype を初めて開いたときに有効にする
local M = {}

--- サーバーが自分で名乗る名前。設定での名前は、プロジェクトごとのプラグインが別に付けることがある
---@param client vim.lsp.Client
---@return string
function M.server_name(client)
  return vim.tbl_get(client, "server_info", "name") or client.name
end

---@param name string
---@param server LangServer
---@return boolean 有効にしてよいか
local function prepare(name, server)
  for _, exe in ipairs(vim.iter({ server.exe }):flatten():totable()) do
    if vim.fn.executable(exe) ~= 1 then
      return false
    end
  end
  vim.lsp.config(name, vim.tbl_extend("force", server.config or {}, { filetypes = server.ft }))
  return true
end

---@param servers table<string, LangServer>
local function on_attach(servers, args)
  local bufnr = args.buf
  local client = vim.lsp.get_client_by_id(args.data.client_id)
  local server = client and (servers[client.name] or servers[M.server_name(client)])
  if server and server.keys then
    server.keys(bufnr, client)
  end
  -- nightly は client:request(...) の形しか受けないが、snacks.rename と oil は client.request(...) と呼ぶ。
  -- どちらでも動くようにする。2 つとも直ったら消す
  for _, name in ipairs({ "request", "request_sync", "notify", "supports_method" }) do
    if client and not rawget(client, name) then
      local method = client[name]
      client[name] = function(first, ...)
        if type(first) == "string" then
          return method(client, first, ...)
        end
        return method(first, ...)
      end
    end
  end
  if client then
    require("config.typing").attach(client)
  end
  vim.keymap.set("n", "gl", vim.diagnostic.open_float, { buffer = bufnr, desc = "Show line diagnostics" })
  vim.keymap.set("n", "<leader>i", function()
    vim.lsp.inlay_hint.enable(not vim.lsp.inlay_hint.is_enabled({ 0 }), { 0 })
  end, { buffer = bufnr, desc = "Toggle inlay hints" })
  vim.bo[bufnr].omnifunc = "v:lua.vim.lsp.omnifunc"
end

---@param servers table<string, LangServer>
function M.setup(servers)
  local by_ft = {} ---@type table<string, string[]>
  for name, server in pairs(servers) do
    for _, ft in ipairs(server.ft) do
      by_ft[ft] = by_ft[ft] or {}
      table.insert(by_ft[ft], name)
    end
  end

  local group = vim.api.nvim_create_augroup("LangServers", { clear = true })
  vim.api.nvim_create_autocmd("LspAttach", {
    group = group,
    callback = function(args)
      on_attach(servers, args)
    end,
  })
  -- attach のたびに有効にすると、<leader>i で消した表示が次のファイルで戻る
  vim.api.nvim_create_autocmd("LspAttach", {
    group = group,
    once = true,
    callback = function()
      vim.lsp.inlay_hint.enable(true)
    end,
  })

  local tried = {} ---@type table<string, true>
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    callback = function(args)
      local names = by_ft[args.match]
      if not names or vim.bo[args.buf].buftype ~= "" then
        return
      end
      by_ft[args.match] = nil -- 同じ filetype の 2 回目以降は、本体の autocmd が attach する
      require("lazy").load({ plugins = { "nvim-lspconfig" } })
      local ready = {}
      for _, name in ipairs(names) do
        if not tried[name] then
          tried[name] = true
          if prepare(name, servers[name]) then
            ready[#ready + 1] = name
          end
        end
      end
      if #ready == 0 then
        return
      end
      if vim.v.vim_did_enter == 1 then
        vim.lsp.enable(ready)
      else
        -- nvim file で開いたとき。起動が終わる前の enable は、いま開いているバッファに attach しない版がある
        vim.api.nvim_create_autocmd("VimEnter", {
          once = true,
          callback = function()
            vim.lsp.enable(ready)
          end,
        })
      end
    end,
  })
end

return M
