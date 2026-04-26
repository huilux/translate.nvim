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
function M.translate(opts)
  local config = opts.config
  local text = opts.text
  local target = opts.target

  -- ------ 输入验证 ------
  if not config.api_key or config.api_key == "" then
    return { ok = false, error = "未设置 API Key，请设置环境变量 $OPENAI_API_KEY" }
  end

  if not text or text == "" then
    return { ok = false, error = "无可翻译文本" }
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

  -- ------ 发送请求（同步等待） ------
  --[[
    vim.system(cmd, opts, callback)
    - cmd: 命令和参数数组
    - opts: 选项表 { text = stdin输入 }
    - callback: 异步回调 function(result) end

    为了让 translate() 函数是同步的（调用方不需要传回调），
    我们使用 vim.wait() 在回调中设置变量后继续执行。
    这样调用方写起来很简单:
      local result = openai.translate(opts)
      -- 直接拿到结果

    注意: vim.wait 在等待期间 Neovim UI 仍然有响应
    但用户不能编辑（因为这是在快捷键回调中）
    这是 Neovim 插件中最常见的异步转同步模式
  --]]
  local done = false -- 标记是否完成
  local response = nil -- 存储返回结果

  -- vim.system 发起异步请求
  -- 传入 stdin 文本（不需要，但第三个参数是回调）
  local job = vim.system(cmd, {}, function(result)
    -- 这个回调在 curl 完成后执行
    -- result.stdout 是 curl 的输出（JSON 字符串）
    -- result.stderr 是 curl 的错误输出
    -- result.code 是退出码

    if result.code ~= 0 then
      -- curl 非正常退出（网络不通/DNS解析失败等）
      -- result.stderr 包含具体错误信息
      local err_msg = result.stderr or ""
      -- 截断过长的错误信息
      if #err_msg > 200 then
        err_msg = string.sub(err_msg, 1, 200) .. "..."
      end
      response = { ok = false, error = "网络请求失败: " .. err_msg }
      done = true
      return
    end

    -- ------ 解析 JSON 响应 ------
    -- 去掉可能的 BOM (Byte Order Mark: \239\187\191 = EF BB BF)
    -- 有些 API 服务器会在响应开头加 BOM，导致 JSON 解析失败
    local stdout = result.stdout
    if #stdout >= 3 and string.byte(stdout, 1) == 0xEF and string.byte(stdout, 2) == 0xBB and string.byte(stdout, 3) == 0xBF then
      stdout = string.sub(stdout, 4)
      -- string.sub(s, n) 从第 n 个字符截取到末尾
      -- string.byte(s, n) 返回第 n 个字符的 ASCII/UTF-8 字节值
    end

    -- vim.json.decode 是 Neovim 0.10+ 原生 Lua JSON 解析器
    -- 比旧的 vim.fn.json_decode（VimScript 桥接）更可靠
    local ok, decoded = pcall(vim.json.decode, stdout)
    -- pcall() 是 Lua 的 "protected call"，类似 try-catch
    -- 第1个返回值: true=成功 false=失败
    -- 第2个返回值: 解码结果 或 错误信息

    if not ok then
      -- decoded 变量此时是错误信息字符串（pcall 的第二个返回值）
      local err_detail = tostring(decoded)
      -- 截断过长的错误信息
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

    -- ------ 提取翻译文本 ------
    -- 检查 API 是否返回了错误
    if decoded.error then
      -- OpenAI 风格的错误响应:
      -- { "error": { "message": "xxx", "type": "xxx", "code": "xxx" } }
      response = { ok = false, error = "API 错误: " .. (decoded.error.message or "未知错误") }
      done = true
      return
    end

    -- 正常提取翻译结果
    -- decoded.choices[1].message.content
    -- Lua 中访问嵌套 table: table["key"] = table.key 两种方式等价
    local content = decoded.choices
      and decoded.choices[1]
      and decoded.choices[1].message
      and decoded.choices[1].message.content

    -- 安全访问: Lua 中访问 nil 的属性会报错
    -- 用 and 短路避免访问 nil: a and a.b and a.b.c
    -- 如果中间任何一步是 nil，最终得到 nil，不会报错

    if content then
      -- string.gsub(content, "^%s*", "") 去除左侧空白
      -- string.gsub(content, "%s*$", "") 去除右侧空白
      content = string.gsub(content, "^%s*", "")
      content = string.gsub(content, "%s*$", "")
      response = { ok = true, result = content }
    else
      response = { ok = false, error = "翻译失败：API 响应中未找到翻译内容" }
    end

    done = true
  end)

  -- 等待 curl 完成（最多等 35 秒，比 curl 的 --max-time 稍长）
  -- vim.wait(timeout_ms, callback, interval_ms)
  -- 每 interval_ms 检查一次 callback 的返回值
  -- 返回值: true=callback返回了true, false=超时, -1=被中断
  local wait_result = vim.wait(35000, function()
    return done
  end, 50)

  if not wait_result or wait_result == -1 then
    -- 超时或被中断
    return { ok = false, error = "请求超时（35秒），请检查网络和 API 地址" }
  end

  if not response then
    return { ok = false, error = "未知错误：翻译未返回结果" }
  end

  return response
end

return M
