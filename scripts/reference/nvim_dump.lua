local modes = { "n", "v", "i", "x", "o", "t", "c" }

-- Plugin owning each map that a lazy.nvim `keys` spec created, keyed by mode and raw lhs.
-- Those maps are set from lazy.nvim's own handler, so the script alone would credit lazy.nvim.
local lazy_keys = {}
local ok, lazy_config = pcall(require, "lazy.core.config")
if ok then
  for name, plugin in pairs(lazy_config.plugins) do
    for _, keys in pairs(plugin._ and plugin._.handlers and plugin._.handlers.keys or {}) do
      lazy_keys[(keys.mode or "n") .. "\0" .. vim.keycode(keys.lhs)] = name
    end
  end
end

-- sid > 0 only for maps whose script is known; Lua maps need 'verbose' >= 1 for that
local function script_of(map)
  if map.sid == nil or map.sid <= 0 then
    return ""
  end
  local info = vim.fn.getscriptinfo({ sid = map.sid })[1]
  return info and vim.fn.resolve(info.name) or ""
end

local maps = {}
for _, mode in ipairs(modes) do
  for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
    table.insert(maps, {
      mode = mode,
      lhs = map.lhs,
      rhs = map.rhs or "",
      desc = map.desc or "",
      callback = map.callback ~= nil,
      map_mode = map.mode,
      script = script_of(map),
      lnum = map.lnum or 0,
      lazy_plugin = lazy_keys[map.mode .. "\0" .. vim.keycode(map.lhs)] or "",
    })
  end
end

local dump = {
  config_root = vim.fn.resolve(vim.fn.stdpath("config")),
  plugin_root = ok and vim.fn.resolve(lazy_config.options.root) or "",
  maps = maps,
}

local path = vim.env.KB_DUMP_PATH
if path == nil or path == "" then
  error("KB_DUMP_PATH is not set")
end

local file = io.open(path, "w")
if file == nil then
  error("failed to open KB_DUMP_PATH for writing: " .. path)
end

file:write(vim.json.encode(dump))
file:close()
