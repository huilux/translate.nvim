--============================================================================
-- translate.nvim - backends/openai.lua
-- 职责: 调用 OpenAI 兼容的 Chat Completions API 进行翻译
-- 兼容: OpenAI、DeepSeek、Groq 等所有兼容 OpenAI Chat Completions 格式的服务
--============================================================================

--[[
  ====== OpenAI Chat Completions API 格式 ======

  请求 (POST /v1/chat/completions):
  {
    "model": "gpt-4o-mini",
    "temperature": 0.3,
    "max_tokens": 1000,
    "messages": [
      {"role": "system", "content": "你是翻译"},
      {"role": "user", "content": "hello world"}
    ]
  }

  响应:
  {
    "choices": [
      {"message": {"content": "你好世界"}}
    ]
  }

  提取: 取 choices[1].message.content
  Lua 中: choices[1]["message"]["content"]
        或 choices[1].message.content（. 和 [] 等价）
--]]

local M = {}

-- --------------------------------------------------------------------------
-- M.translate(opts)
-- 发送翻译请求到 OpenAI 兼容 API
-- --------------------------------------------------------------------------
--[[
  参数:
    opts.text    - 要翻译的文本 (string)
    opts.target  - 目标语言 (string, 例如 "Chinese")
    opts.config  - 该后端的用户配置 (table)
       .api_key     - API Key
       .base_url    - API 地址
       .model       - 模型名
       .prompt      - 系统提示词模板，{{target}} 替换为目标语言
       .temperature - 温度参数
       .max_tokens  - 最大返回 token

  返回值:
    { ok = true, result = "你好" }
    { ok = false, error = "错误信息" }

  实现原理:
  使用 Neovim 内置的 vim.system() 调用系统 curl 命令
  vim.system 是异步的，但这里我们用了一个技巧让它"变同步"：
  在回调中设置 result，然后使用 vim.wait() 等待回调完成
  这样函数签名仍然是同步的，调用方不需要传回调
--]]
function M.translate(opts, callback)
  local config = opts.config
  local text = opts.text
  local target = opts.target

  -- ------ 输入验证 ------
  if not config.api_key or config.api_key == "" then
    callback({ ok = false, error = "未设置 API Key，请设置环境变量 $OPENAI_API_KEY" })
    return
  end

  if not text or text == "" then
    callback({ ok = false, error = "无可翻译文本" })
    return
  end

  -- ------ 构建请求体 ------
  -- 替换 prompt 模板中的 {{target}} 为目标语言
  -- string.gsub 是 Lua 的字符串全局替换函数
  -- 参数: 原字符串, 模式, 替换值
  -- %{\\{target%}\\} 中的 % 用于转义 {{}}，因为 {} 在 Lua 模式中有特殊含义
  local system_prompt = string.gsub(config.prompt, "{{target}}", target)

  -- 构建请求 body
  -- vim.json.encode 把 Lua table 转成 JSON 字符串（Neovim 0.10+ 原生）
  -- 相比旧的 vim.fn.json_encode，原生版本更快更可靠
  local body = vim.json.encode({
    model = config.model,
    temperature = config.temperature or 0.3,
    max_tokens = config.max_tokens or 1000,
    messages = {
      { role = "system", content = system_prompt },
      { role = "user", content = text },
    },
  })

  -- ------ 构建 curl 命令 ------
  local base_url = config.base_url
  -- 确保 base_url 不以 / 结尾，避免双斜杠
  base_url = string.gsub(base_url, "/$", "")
  -- 模式 "/$" 匹配末尾的 /

  local url = base_url .. "/chat/completions"

  -- curl 参数说明:
  --   -s            静默模式，不显示进度条
  --   -X POST       HTTP 方法
  --   -H            HTTP 头
  --   -d            请求体 (data)
  --   --max-time    超时时间（秒），防止永久等待
  local cmd = {
    "curl", "-s", "-X", "POST",
    "-H", "Content-Type: application/json",
    "-H", "Authorization: Bearer " .. config.api_key,
    "-d", body,
    "--max-time", "30",
    url,
  }

  -- ------ 发送请求（异步） ------
  vim.system(cmd, {}, function(result)
    if result.code ~= 0 then
      local err_msg = result.stderr or ""
      if #err_msg > 200 then
        err_msg = string.sub(err_msg, 1, 200) .. "..."
      end
      callback({ ok = false, error = "网络请求失败: " .. err_msg })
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
      callback({
        ok = false,
        error = "JSON 解析失败: " .. err_detail
          .. "\n响应片段: " .. string.sub(result.stdout, 1, 150),
      })
      return
    end

    if decoded.error then
      callback({ ok = false, error = "API 错误: " .. (decoded.error.message or "未知错误") })
      return
    end

    local content = decoded.choices
      and decoded.choices[1]
      and decoded.choices[1].message
      and decoded.choices[1].message.content

    if content then
      content = string.gsub(content, "^%s*", "")
      content = string.gsub(content, "%s*$", "")
      callback({ ok = true, result = content })
    else
      callback({ ok = false, error = "翻译失败：API 响应中未找到翻译内容" })
    end
  end)
end

return M
