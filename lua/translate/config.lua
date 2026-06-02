--============================================================================
-- translate.nvim - config.lua
-- 插件默认配置与用户配置深度合并
--============================================================================

local M = {}

M.defaults = {
  -- 当前翻译后端: "openai" | "anthropic" | "google" | "ollama"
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

  -- OpenAI 兼容后端 (OpenAI / DeepSeek / Groq 等)
  -- 环境变量: OPENAI_API_KEY
  openai = {
    prompt = "You are a professional translator. Translate the following text into {{target}}. Only return the translation, nothing else.",
    base_url = "https://api.openai.com/v1",
    model = "gpt-4o-mini",
    api_key = vim.env.OPENAI_API_KEY,
    temperature = 0.3,
    max_tokens = 1000,
  },

  -- Anthropic 原生 Messages API
  -- 环境变量: ANTHROPIC_API_KEY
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

function M.setup(user_opts)
  return vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), user_opts or {})
end

return M
