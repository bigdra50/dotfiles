-- JSON、YAML、TOML、XML
local format = require("config.format")
local schemastore = "https://www.schemastore.org/"

---@type Lang
return {
  servers = {
    jsonls = {
      ft = { "json", "jsonc" },
      exe = { "node", "vscode-json-language-server" },
      config = {
        settings = {
          json = {
            validate = { enable = true },
            -- 使うものだけを並べる。$schema を書いたファイルは、ここに無くても検査される
            schemas = {
              { url = schemastore .. "package.json", fileMatch = { "package.json" } },
              { url = schemastore .. "tsconfig.json", fileMatch = { "tsconfig.json", "tsconfig.*.json" } },
              { url = schemastore .. "asmdef.json", fileMatch = { "*.asmdef" } },
              { url = schemastore .. "global.json", fileMatch = { "global.json" } },
              { url = schemastore .. "appsettings.json", fileMatch = { "appsettings.json", "appsettings.*.json" } },
              { url = schemastore .. "claude-code-settings.json", fileMatch = { "/.claude/settings*.json" } },
              {
                url = "https://raw.githubusercontent.com/LuaLS/vscode-lua/master/setting/schema.json",
                fileMatch = { ".luarc.json", ".luarc.jsonc" },
              },
            },
          },
        },
      },
    },
    -- スキーマは既定で schemastore.org から取る。GitHub Actions と Compose の補完もこれで出る
    yamlls = {
      ft = { "yaml" },
      exe = { "node", "yaml-language-server" },
      config = { settings = { yaml = { keyOrdering = false } } },
    },
    tombi = { ft = { "toml" }, exe = "tombi" },
    lemminx = {
      ft = { "xml", "xsd", "xsl", "xslt", "svg" },
      exe = "lemminx",
      -- スキーマの無い XML（uxml や csproj など）で、毎回「文法の定義が無い」と出さない
      config = { settings = { xml = { validation = { noGrammar = "ignore" } } } },
    },
  },
  tools = vim.list_extend(
    { "json-lsp", "yaml-language-server", "tombi", "lemminx" },
    vim.fn.has("win32") == 1 and { "actionlint" } or {} -- Windows 以外では mise の版を使う
  ),
  formatters = {
    json = format.web,
    jsonc = format.web,
    yaml = format.prettier,
    toml = { "tombi" },
  },
  save = {
    json = vim.list_extend(vim.list_slice(format.BIOME_FILES), format.PRETTIER_FILES),
    jsonc = vim.list_extend(vim.list_slice(format.BIOME_FILES), format.PRETTIER_FILES),
    yaml = format.PRETTIER_FILES,
    toml = { "tombi.toml", ".tombi.toml" },
  },
}
