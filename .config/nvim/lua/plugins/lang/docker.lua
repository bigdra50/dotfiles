-- Compose は yamlls がスキーマで検査する
---@type Lang
return {
  servers = {
    dockerls = { ft = { "dockerfile" }, exe = { "node", "docker-langserver" } },
  },
  tools = { "dockerfile-language-server" },
}
