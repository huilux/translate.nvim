--============================================================================
-- translate.nvim - backends/anthropic.lua
-- Anthropic 原生 Messages API 翻译后端
--============================================================================

local utils = require("translate.backends.utils")

local M = {}

function M.translate(opts, callback)
  local config = opts.config
  local text = opts.text
  local target = opts.target

  if not config.api_key or config.api_key == "" then
    callback({ ok = false, error = "未设置 API Key，请设置环境变量 $ANTHROPIC_API_KEY" })
    return
  end

  if not text or text == "" then
    callback({ ok = false, error = "无可翻译文本" })
    return
  end

  local system_prompt = string.gsub(config.prompt, "{{target}}", target)
  local body = vim.json.encode({
    model = config.model,
    max_tokens = config.max_tokens or 1000,
    system = system_prompt,
    messages = {
      { role = "user", content = text },
    },
  })

  local base_url = string.gsub(config.base_url, "/$", "")
  local url = base_url .. "/messages"

  local env = { TRANSLATE_API_KEY = config.api_key }

  local cmd = {
    "curl", "-s", "-X", "POST",
    "-H", "Content-Type: application/json",
    "-H", "x-api-key: $TRANSLATE_API_KEY",
    "-H", "anthropic-version: 2023-06-01",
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
      local content = nil

      if type(decoded.content) == "table" then
        for _, block in ipairs(decoded.content) do
          if type(block) == "table" and block.type == "text" and block.text then
            content = block.text
            break
          end
        end
      elseif type(decoded.content) == "string" then
        content = decoded.content
      end

      if not content and decoded.choices then
        content = decoded.choices[1]
          and decoded.choices[1].message
          and decoded.choices[1].message.content
      end

      if content then
        callback({ ok = true, result = utils.trim(content) })
      else
        callback({ ok = false, error = "无法提取翻译内容。完整响应: " .. vim.inspect(decoded) })
      end
    end,
  })
end

return M
