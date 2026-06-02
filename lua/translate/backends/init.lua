--============================================================================
-- translate.nvim - backends/init.lua
-- 后端调度器：根据 config.backend 选择翻译后端
--============================================================================

local M = {}

local backends = {
  openai = require("translate.backends.openai"),
  anthropic = require("translate.backends.anthropic"),
  google = require("translate.backends.google"),
  ollama = require("translate.backends.ollama"),
}

-- Returns vim.system handle for cancellation
function M.translate(config, text, callback)
  local backend = backends[config.backend]

  if not backend then
    local available = {}
    for name, _ in pairs(backends) do
      table.insert(available, name)
    end
    callback({
      ok = false,
      error = "未知后端: " .. config.backend .. "\n可用后端: " .. table.concat(available, ", "),
    })
    return
  end

  return backend.translate({
    text = text,
    target = config.target_lang,
    config = config[config.backend],
  }, callback)
end

function M.get_available_backends()
  local names = {}
  for name, _ in pairs(backends) do
    table.insert(names, name)
  end
  return names
end

return M
