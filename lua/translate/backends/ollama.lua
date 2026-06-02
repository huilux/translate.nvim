--============================================================================
-- translate.nvim - backends/ollama.lua
-- Ollama 本地模型翻译后端
--============================================================================

local utils = require("translate.backends.utils")

local M = {}

function M.translate(opts, callback)
  local config = opts.config
  local text = opts.text
  local target = opts.target

  if not text or text == "" then
    callback({ ok = false, error = "无可翻译文本" })
    return
  end

  local system_prompt = string.gsub(config.prompt, "{{target}}", target)
  local full_prompt = system_prompt .. "\n\n翻译以下文本:\n" .. text

  local body = vim.json.encode({
    model = config.model,
    messages = {
      { role = "user", content = full_prompt },
    },
    stream = false,
  })

  local base_url = string.gsub(config.base_url or "http://localhost:11434", "/$", "")
  local url = base_url .. "/api/chat"

  local cmd = {
    "curl", "-s", "-X", "POST",
    "-H", "Content-Type: application/json",
    "-d", body,
    "--max-time", "120",
    url,
  }

  return vim.system(cmd, {}, function(result)
    if result.code ~= 0 then
      local hint = ""
      if result.code == 7 then
        hint = "\nOllama 服务可能未启动，请先运行: ollama serve"
      elseif result.code == 28 then
        hint = "\n请求超时，模型可能正在加载中，请稍后重试"
      end
      callback({ ok = false, error = "Ollama 请求失败: " .. utils.truncate(result.stderr or "", 200) .. hint })
      return
    end

    local ok, decoded = utils.parse_json_response(result.stdout)
    if not ok then
      callback({ ok = false, error = "Ollama " .. decoded })
      return
    end

    if decoded.error then
      local hint = ""
      if string.find(decoded.error, "not found") then
        hint = "\n模型 '" .. config.model .. "' 未安装，运行: ollama pull " .. config.model
      end
      callback({ ok = false, error = "Ollama 错误: " .. decoded.error .. hint })
      return
    end

    local content = decoded.message and decoded.message.content
    if content then
      callback({ ok = true, result = utils.trim(content) })
    else
      callback({ ok = false, error = "Ollama 未返回翻译内容" })
    end
  end)
end

return M
