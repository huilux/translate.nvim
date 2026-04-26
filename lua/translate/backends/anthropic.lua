--============================================================================
-- translate.nvim - backends/anthropic.lua
-- 职责: 调用 Anthropic 原生 Messages API 进行翻译
-- 适用于: Claude API、DeepSeek 的 Anthropic 兼容端点等
--============================================================================

--[[
  ====== OpenAI vs Anthropic API 差异 ======

  1. 端点不同:
     OpenAI:   POST /v1/chat/completions
     Anthropic: POST /v1/messages

  2. system prompt 位置不同:
     OpenAI 格式:
       messages = [
         { role = "system", content = "..." },
         { role = "user", content = "..." }
       ]
     Anthropic 格式:
       system = "..."     ← 顶层字段，不在 messages 数组里
       messages = [
         { role = "user", content = "..." }
       ]

  3. 请求 header 不同:
     OpenAI:   Authorization: Bearer xxx
     Anthropic: x-api-key: xxx
               anthropic-version: 2023-06-01

  4. 响应结构不同:
     OpenAI 响应:
       choices[1].message.content → "翻译结果"    (单个字符串)
     Anthropic 响应:
       content[0].text → "翻译结果"               (数组，取第一个)

  这就是为什么不能复用 openai.lua，需要单独写这个文件。
--]]

local M = {}

function M.translate(opts)
  local config = opts.config
  local text = opts.text
  local target = opts.target

  -- ------ 输入验证 ------
  if not config.api_key or config.api_key == "" then
    return { ok = false, error = "未设置 API Key，请设置环境变量 $ANTHROPIC_API_KEY" }
  end

  if not text or text == "" then
    return { ok = false, error = "无可翻译文本" }
  end

  -- ------ 构建请求体 ------
  -- 替换 {{target}} 为目标语言
  local system_prompt = string.gsub(config.prompt, "{{target}}", target)

  -- Anthropic API 的 system 字段是顶层的，不在 messages 里
  local body = vim.json.encode({
    model = config.model,
    max_tokens = config.max_tokens or 1000,
    system = system_prompt, -- ← 注意：顶层字段！
    messages = {
      { role = "user", content = text },
    },
  })

  -- ------ 构建 curl 命令 ------
  local base_url = config.base_url
  base_url = string.gsub(base_url, "/$", "")

  local url = base_url .. "/messages"

  -- Anthropic API 需要特定的 Header:
  --   x-api-key:         认证
  --   anthropic-version: API 版本号（固定）
  local cmd = {
    "curl", "-s", "-X", "POST",
    "-H", "Content-Type: application/json",
    "-H", "x-api-key: " .. config.api_key,
    "-H", "anthropic-version: 2023-06-01",
    "-d", body,
    "--max-time", "30",
    url,
  }

  -- ------ 发送请求（同步等待） ------
  local done = false
  local response = nil

  local job = vim.system(cmd, {}, function(result)
    if result.code ~= 0 then
      local err_msg = result.stderr or ""
      if #err_msg > 200 then
        err_msg = string.sub(err_msg, 1, 200) .. "..."
      end
      response = { ok = false, error = "网络请求失败: " .. err_msg }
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
        error = "JSON 解析失败: " .. err_detail
          .. "\n响应片段: " .. string.sub(result.stdout, 1, 150),
      }
      done = true
      return
    end

    -- ------ Anthropic 专用错误处理 ------
    if decoded.error then
      -- Anthropic 错误格式:
      -- { "error": { "type": "xxx", "message": "xxx" } }
      response = {
        ok = false,
        error = "Anthropic API 错误: " .. (decoded.error.message or "未知错误"),
      }
      done = true
      return
    end

    -- ------ Anthropic 专用响应提取 ------
    -- content 是一个数组: [{ type = "text", text = "你好世界" }]
    -- 取 content[1].text
    local content = decoded.content
      and decoded.content[1]
      and decoded.content[1].text

    if content then
      -- 去除前后空白
      content = string.gsub(content, "^%s*", "")
      content = string.gsub(content, "%s*$", "")
      response = { ok = true, result = content }
    else
      response = { ok = false, error = "翻译失败：未找到翻译内容" }
    end

    done = true
  end)

  local wait_result = vim.wait(35000, function()
    return done
  end, 50)

  if not wait_result or wait_result == -1 then
    return { ok = false, error = "请求超时（35秒），请检查网络和 API 地址" }
  end

  if not response then
    return { ok = false, error = "未知错误：翻译未返回结果" }
  end

  return response
end

return M
