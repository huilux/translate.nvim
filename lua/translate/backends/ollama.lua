--============================================================================
-- translate.nvim - backends/ollama.lua
-- 职责: 调用 Ollama 本地服务进行翻译
-- 支持所有 Ollama 支持的模型: llama3, qwen2.5, gemma2, mistral 等
--============================================================================

--[[
  ====== Ollama API 格式 ======

  Ollama 的 Chat 端点格式和 OpenAI 类似，但有细微差别:

  请求 (POST /api/chat):
  {
    "model": "llama3",
    "messages": [
      {"role": "user", "content": "translate to Chinese: hello world"}
    ],
    "stream": false     ← 关掉流式输出，一次拿到完整结果
  }

  响应:
  {
    "model": "llama3",
    "message": {"role": "assistant", "content": "你好世界"},
    "done": true
  }

  提取: decoded.message.content

  /api/generate (旧版，兼容用):
  {
    "model": "llama3",
    "prompt": "translate to Chinese: hello world",
    "stream": false
  }
  响应: { "response": "你好世界" }

  这里优先用 /api/chat（更通用），如果用户需要兼容旧版
  可以加一个 use_legacy 配置。

  Ollama 的特殊情况:
  1. 首次调用模型需要加载，耗时可能很长（10-30秒+）
     后续调用有缓存就快了
  2. 本地运行，如果模型未 pull 会报错
  3. 小模型（如 llama3:8b）翻译中文效果一般，
     qwen2.5 在中文翻译上表现更好
--]]

local M = {}

function M.translate(opts)
  local config = opts.config
  local text = opts.text
  local target = opts.target

  -- ------ 输入验证 ------
  if not text or text == "" then
    return { ok = false, error = "无可翻译文本" }
  end

  -- ------ 构建 prompt ------
  -- 把系统指令和要翻译的文本合并成 user message
  -- 小模型的 system/user 分离效果不如直接一句话
  local system_prompt = string.gsub(config.prompt, "{{target}}", target)
  local full_prompt = system_prompt .. "\n\n翻译以下文本:\n" .. text

  -- ------ 构建请求体 ------
  local body = vim.json.encode({
    model = config.model,
    messages = {
      { role = "user", content = full_prompt },
    },
    stream = false, -- 关掉流式输出，一次性返回
  })

  -- ------ 构建 curl 命令 ------
  local base_url = config.base_url or "http://localhost:11434"
  base_url = string.gsub(base_url, "/$", "")
  local url = base_url .. "/api/chat"

  local cmd = {
    "curl", "-s", "-X", "POST",
    "-H", "Content-Type: application/json",
    "-d", body,
    "--max-time", "120", -- Ollama 首次加载模型可能很慢，设120秒超时
    url,
  }

  -- ------ 发送请求 ------
  local done = false
  local response = nil

  local job = vim.system(cmd, {}, function(result)
    if result.code ~= 0 then
      -- 退出码 7 = 连接拒绝（Ollama 没运行）
      -- 退出码 28 = 超时（模型加载慢，或者是网络问题）
      local hint = ""
      if result.code == 7 then
        hint = "\nOllama 服务可能未启动，请先运行: ollama serve"
      elseif result.code == 28 then
        hint = "\n请求超时，模型可能正在加载中，请稍后重试"
      end

      local err_msg = result.stderr or ""
      if #err_msg > 200 then
        err_msg = string.sub(err_msg, 1, 200) .. "..."
      end
      response = { ok = false, error = "Ollama 请求失败: " .. err_msg .. hint }
      done = true
      return
    end

    local stdout = result.stdout
    if #stdout >= 3 and string.byte(stdout, 1) == 0xEF and string.byte(stdout, 2) == 0xBB and string.byte(stdout, 3) == 0xBF then
      stdout = string.sub(stdout, 4)
    end

    local ok, decoded = pcall(vim.json.decode, stdout)

    if not ok then
      local err_detail = tostring(decoded)
      if #err_detail > 150 then
        err_detail = string.sub(err_detail, 1, 150) .. "..."
      end
      response = {
        ok = false,
        error = "Ollama JSON 解析失败: " .. err_detail
          .. "\n响应片段: " .. string.sub(result.stdout, 1, 150),
      }
      done = true
      return
    end

    -- ------ Ollama 专用错误处理 ------
    -- Ollama 的错误格式: { "error": "model not found" }
    if decoded.error then
      local hint = ""
      if string.find(decoded.error, "not found") then
        hint = "\n模型 '" .. config.model .. "' 未安装，运行: ollama pull " .. config.model
      end
      response = { ok = false, error = "Ollama 错误: " .. decoded.error .. hint }
      done = true
      return
    end

    -- ------ 提取翻译 ------
    local content = decoded.message and decoded.message.content

    if content then
      content = string.gsub(content, "^%s*", "")
      content = string.gsub(content, "%s*$", "")
      response = { ok = true, result = content }
    else
      response = { ok = false, error = "Ollama 未返回翻译内容" }
    end

    done = true
  end)

  -- Ollama 更大方，等 130 秒
  local wait_result = vim.wait(130000, function()
    return done
  end, 100)

  if not wait_result or wait_result == -1 then
    return { ok = false, error = "Ollama 请求超时（130秒），请检查 Ollama 是否正常运行" }
  end

  if not response then
    return { ok = false, error = "未知错误：翻译未返回结果" }
  end

  return response
end

return M
