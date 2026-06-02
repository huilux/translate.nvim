--============================================================================
-- translate.nvim - backends/init.lua
-- 后端调度器：支持内置后端和自定义 provider profiles
--============================================================================

local M = {}

local builtin_backends = {
  openai = require("translate.backends.openai"),
  anthropic = require("translate.backends.anthropic"),
  google = require("translate.backends.google"),
  ollama = require("translate.backends.ollama"),
}

-- 将 backend name 解析为 (module, config_for_backend)
-- 内置后端直接查表；provider 根据 type 路由到对应模块并合并配置
local function resolve(config, name)
  -- 1. 内置后端优先
  if builtin_backends[name] then
    return builtin_backends[name], config[name]
  end

  -- 2. 自定义 provider
  if config.providers and config.providers[name] then
    local provider = config.providers[name]
    local backend_type = provider.type

    if not backend_type or not builtin_backends[backend_type] then
      return nil, nil
    end

    -- 以对应内置后端的配置为基底，合并 provider 的字段
    local base = vim.deepcopy(config[backend_type] or {})
    local merged = vim.tbl_deep_extend("force", base, provider)
    merged.type = nil

    return builtin_backends[backend_type], merged
  end

  return nil, nil
end

-- Returns vim.system handle for cancellation
function M.translate(config, text, callback)
  local module, backend_config = resolve(config, config.backend)

  if not module then
    callback({
      ok = false,
      error = "未知后端: " .. config.backend .. "\n可用: " .. table.concat(M.get_available_backends(config), ", "),
    })
    return
  end

  return module.translate({
    text = text,
    target = config.target_lang,
    config = backend_config,
  }, callback)
end

function M.get_available_backends(config)
  local names = {}
  for name, _ in pairs(builtin_backends) do
    table.insert(names, name)
  end
  if config and config.providers then
    for name, _ in pairs(config.providers) do
      table.insert(names, name)
    end
  end
  table.sort(names)
  return names
end

return M
