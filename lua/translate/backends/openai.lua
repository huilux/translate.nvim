--============================================================================
-- translate.nvim - backends/openai.lua
-- OpenAI 兼容 Chat Completions API 翻译后端
--============================================================================

local utils = require("translate.backends.utils")

local M = {}

function M.translate(opts, callback)
  local config = opts.config
  local text = opts.text
  local target = opts.target

  if not config.api_key or config.api_key == "" then
    callback({ ok = false, error = "未设置 API Key，请设置环境变量 $OPENAI_API_KEY" })
    return
  end

  if not text or text == "" then
    callback({ ok = false, error = "无可翻译文本" })
    return
  end

  local system_prompt = string.gsub(config.prompt, "{{target}}", target)
  local body = vim.json.encode({
    model = config.model,
    temperature = config.temperature or 0.3,
    max_tokens = config.max_tokens or 1000,
    messages = {
      { role = "system", content = system_prompt },
      { role = "user", content = text },
    },
  })

  local base_url = string.gsub(config.base_url, "/$", "")
  local url = base_url .. "/chat/completions"

  -- Pass API key via env var to avoid exposing it in process cmdline
  local env = { TRANSLATE_API_KEY = config.api_key }

  local cmd = {
    "curl", "-s", "-X", "POST",
    "-H", "Content-Type: application/json",
    "-H", "Authorization: Bearer $TRANSLATE_API_KEY",
    "-d", body,
    "--max-time", "30",
    url,
  }

  return utils.curl_request({
    cmd = cmd,
    env = env,
    on_error = function(msg)
      callback({ ok = false, error = msg })
    end,
    on_success = function(decoded)
      local content = decoded.choices
        and decoded.choices[1]
        and decoded.choices[1].message
        and decoded.choices[1].message.content

      if content then
        callback({ ok = true, result = utils.trim(content) })
      else
        callback({ ok = false, error = "翻译失败：API 响应中未找到翻译内容" })
      end
    end,
  })
end

return M
