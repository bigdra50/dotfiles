-- csharpier を起動したままにして整形を頼む。保存のたびに起動すると、.NET の起動で毎回 250 ms ほど画面が止まる。
-- 1 件ごとに「パス \3 内容 \3」を送ると「整形後の内容 \3」が返る。
-- 整形できなかったときは内容が空で、理由が stderr に出る。無視の対象のファイルは、内容も stderr も空になる
local M = {}

local END = "\3"
-- 空の応答を受け取ってから stderr を待つ時間。2 つのパイプは届く順が決まっていない
local STDERR_MS = 20

---@class CsharpierServer
---@field proc vim.SystemObj
---@field pending fun(err: string?, out: string?)[] 応答を待っている依頼。応答は送った順に返る
---@field stdout string
---@field stderr string

local server ---@type CsharpierServer?

--- dotnet tool の版を優先し、無いマシン（Windows）では Mason の版を使う
---@return string
local function command()
  local tool = vim.fn.expand("~/.dotnet/tools/csharpier")
  return vim.fn.executable(tool) == 1 and tool or "csharpier"
end

--- 溜まった stdout から、揃った応答を 1 件ずつ取り出して返す。1 件ごとに stdout が短くなる
---@param s CsharpierServer
local function dispatch(s)
  local stop = s.stdout:find(END, 1, true)
  while stop do
    local out = s.stdout:sub(1, stop - 1)
    s.stdout = s.stdout:sub(stop + 1)
    local done = table.remove(s.pending, 1)
    if out ~= "" then
      done(nil, out)
    else
      vim.defer_fn(function()
        local err = vim.trim(s.stderr)
        s.stderr = ""
        done(err ~= "" and err or nil, nil)
      end, STDERR_MS)
    end
    stop = s.stdout:find(END, 1, true)
  end
end

---@return CsharpierServer
local function start()
  local s = { pending = {}, stdout = "", stderr = "" } ---@type CsharpierServer
  s.proc = vim.system(
    { command(), "pipe-files" },
    {
      stdin = true,
      stdout = vim.schedule_wrap(function(_, data)
        s.stdout = s.stdout .. (data or "")
        dispatch(s)
      end),
      stderr = function(_, data)
        s.stderr = s.stderr .. (data or "")
      end,
    },
    vim.schedule_wrap(function(result)
      if server == s then
        server = nil
      end
      for _, done in ipairs(s.pending) do
        done("csharpier exited with code " .. result.code)
      end
    end)
  )
  return s
end

---@param path string
---@param text string
---@param done fun(err: string?, out: string?) out が nil で err も nil なら、整形の対象外
local function request(path, text, done)
  server = server or start()
  table.insert(server.pending, done)
  server.proc:write(path .. END .. text .. END)
end

--- 1 回目の整形は .NET の準備で遅いので、C# のファイルを開いたときに済ませておく
---@param path string
function M.warm(path)
  if not server and vim.fn.executable(command()) == 1 then
    request(path, "class A { }\n", function() end)
  end
end

---@type conform.FormatterConfig
M.formatter = {
  condition = function()
    return vim.fn.executable(command()) == 1
  end,
  format = function(_, ctx, lines, callback)
    request(ctx.filename, table.concat(lines, "\n") .. "\n", function(err, out)
      if err or not out then
        return callback(err, not err and lines or nil)
      end
      callback(nil, vim.split((out:gsub("\r\n", "\n"):gsub("\n$", "")), "\n"))
    end)
  end,
}

return M
