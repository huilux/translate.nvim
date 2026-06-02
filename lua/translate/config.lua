--============================================================================
-- translate.nvim - config.lua
-- 插件默认配置与用户配置深度合并
--============================================================================

local M = {}

M.defaults = {
  -- 当前翻译后端: 内置名 ("openai"/"anthropic"/"google"/"ollama") 或 provider 名
  backend = "openai",

  -- 目标语言（自然语言描述，大模型更容易理解）
  target_lang = "Chinese",

  -- 默认显示模式: "float" | "split" | "vsplit"
  display = "float",

  -- 浮动窗口样式
  window = {
    max_width = 80,
    max_height = 20,
    border = "rounded",
  },

  -- 自定义 provider profiles，每个 provider 需指定 type 指向内置后端
  -- 示例:
  --   providers = {
  --     deepseek = {
  --       type = "openai",
  --       api_key_env = "DEEPSEEK_API_KEY",
  --       base_url = "https://api.deepseek.com/v1",
  --       model = "deepseek-chat",
  --     },
  --   },
  providers = {},

  -- OpenAI 兼容后端 (OpenAI / DeepSeek / Groq 等)
  openai = {
    prompt = "You are a professional translator. Translate the following text into {{target}}. Only return the translation, nothing else.",
    base_url = "https://api.openai.com/v1",
    model = "gpt-4o-mini",
    api_key = vim.env.OPENAI_API_KEY,
    temperature = 0.3,
    max_tokens = 1000,
  },

  -- Anthropic 原生 Messages API
  anthropic = {
    prompt = "You are a professional translator. Translate the following text into {{target}}. Only return the translation, nothing else.",
    base_url = "https://api.anthropic.com/v1",
    model = "claude-sonnet-4-6",
    api_key = vim.env.ANTHROPIC_API_KEY,
    max_tokens = 1000,
  },

  -- Google 翻译（免费，无需 API Key，非官方接口有频率限制）
  google = {},

  -- Ollama 本地模型 (localhost:11434)
  ollama = {
    base_url = "http://localhost:11434",
    model = "llama3",
    prompt = "You are a professional translator. Translate the following text into {{target}}. Only return the translation, nothing else.",
  },
}

-- 内置后端中需要 api_key 的名称
local API_KEY_BACKENDS = { "openai", "anthropic" }

function M.setup(user_opts)
  local cfg = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), user_opts or {})

  -- 解析内置后端的 api_key_env
  for _, name in ipairs(API_KEY_BACKENDS) do
    if cfg[name] and cfg[name].api_key_env and (not cfg[name].api_key or cfg[name].api_key == "") then
      cfg[name].api_key = vim.env[cfg[name].api_key_env]
    end
  end

  -- 解析 providers 的 api_key_env
  if cfg.providers then
    for _, provider in pairs(cfg.providers) do
      if provider.api_key_env and (not provider.api_key or provider.api_key == "") then
        provider.api_key = vim.env[provider.api_key_env]
      end
    end
  end

  return cfg
end

return M
