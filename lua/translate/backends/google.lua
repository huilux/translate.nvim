--============================================================================
-- translate.nvim - backends/google.lua
-- 职责: 调用 Google 翻译的公开接口，免费免 Key
--============================================================================

-- ====== Google 翻译公开接口 ======
--
-- 端点: https://translate.googleapis.com/translate_a/single
--
-- GET 参数:
--   client = gtx        'gtx' 是浏览器扩展客户端，不需要认证
--   sl     = auto       源语言 (auto = 自动检测)
--   tl     = zh-CN      目标语言代码 (需要从自然语言转换)
--   dt     = t          只需要翻译结果 (t=translation)
--   q      = TEXT       要翻译的文本 (需要 URL 编码)
--
-- 响应格式 (JSON 数组):
--     [
--       [["你好世界", "hello world", null, null, 1]],  -- 翻译数组
--       null,                                            -- 语言检测结果
--       "en"                                             -- 检测到的源语言
--     ]
--
-- 提取路径: decoded[1][1][1]  (第一次翻译的第一个备选)
-- 或更安全: 遍历 decoded[1]，取所有备选翻译
--
-- 限制:
-- - 这是非官方接口，Google 不会保证 SLA
-- - 有频率限制，但日常翻译使用通常没问题
-- - 单次请求不超过约 5000 字符
--
-- 语言映射:
-- 因为配置中的 target_lang 是自然语言（如 "Chinese"），
-- Google 翻译需要 ISO 639-1 语言代码（如 "zh-CN"）。
-- 这里维护一个映射表。

local M = {}

-- 自然语言 → Google 语言代码的映射
-- 如果用户的目标语言不在此表中，直接使用 target_lang 值（可能本身就是代码）
local LANG_MAP = {
  Chinese = "zh-CN",
  ["Simplified Chinese"] = "zh-CN",
  ["Traditional Chinese"] = "zh-TW",
  English = "en",
  Japanese = "ja",
  Korean = "ko",
  French = "fr",
  German = "de",
  Spanish = "es",
  Portuguese = "pt",
  Russian = "ru",
  Italian = "it",
  Arabic = "ar",
  Hindi = "hi",
  Thai = "th",
  Vietnamese = "vi",
  Turkish = "tr",
}

function M.translate(opts)
  local config = opts.config
  local text = opts.text
  local target_lang = opts.target

  -- ------ 输入验证 ------
  if not text or text == "" then
    return { ok = false, error = "无可翻译文本" }
  end

  -- ------ 语言代码转换 ------
  -- 试着把自然语言映射到 Google 的语言代码
  local target_code = LANG_MAP[target_lang]
  if not target_code then
    -- 如果映射表中没有，假设用户直接传了语言代码
    -- 例如用户配了 target_lang = "zh-CN"
    target_code = target_lang
  end

  -- ------ URL 编码文本 ------
  -- URL 中不能直接包含空格和特殊字符，需要编码
  -- vim.fn.substitute 使用正则替换，这里手动处理几个关键字符
  local encoded_text = text
    :gsub("\n", " ") -- 换行替换为空格（Google 翻译不保留换行）
  -- 注意: curl 的 --data-urlencode 可以自动编码，
  -- 但我们用 GET 请求，参数在 URL 中，需要手动编码

  -- ------ 构建 URL ------
  -- Google 翻译 GET 请求
  local base_url = "https://translate.googleapis.com/translate_a/single"

  -- 构建 query 参数
  -- 注意: 使用 curl 的 -G 和 --data-urlencode 让 curl 自动处理编码
  -- -G 把 -d 的数据作为 GET query string

  -- ------ 构建 curl 命令 ------
  local cmd = {
    "curl", "-s", "-G",
    "--max-time", "15",
    "--data-urlencode", "client=gtx",
    "--data-urlencode", "sl=auto",
    "--data-urlencode", "tl=" .. target_code,
    "--data-urlencode", "dt=t",
    "--data-urlencode", "q=" .. text,
    base_url,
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
      response = { ok = false, error = "Google 翻译请求失败: " .. err_msg }
      done = true
      return
    end

    -- 检查响应是否为空（网络问题 / SSL 错误等）
    if not result.stdout or result.stdout == "" then
      response = {
        ok = false,
        error = "Google 翻译返回空响应，请检查网络连接。" .. (result.stderr ~= "" and " 详情: " .. string.sub(result.stderr, 1, 100) or ""),
      }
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
        error = "Google 翻译 JSON 解析失败: " .. err_detail
          .. "\n响应片段: " .. string.sub(result.stdout, 1, 150),
      }
      done = true
      return
    end

    -- ------ Google 响应提取 ------
    -- decoded[1] 是翻译数组，每个元素是 [翻译文本, 原文, null, null, 评分]
    -- 收集所有备选翻译
    local translations = decoded[1]
    if translations and #translations > 0 then
      -- 合并所有备选翻译，用 / 分隔
      local parts = {}
      for _, t in ipairs(translations) do
        -- ipairs 遍历数组部分，只遍历连续的整数索引
        -- t[1] 是翻译文本
        if t[1] then
          table.insert(parts, t[1])
        end
      end
      local result_text = table.concat(parts, " / ")
      response = { ok = true, result = result_text }
    else
      response = { ok = false, error = "Google 翻译返回了空结果" }
    end

    done = true
  end)

  local wait_result = vim.wait(20000, function()
    return done
  end, 50)

  if not wait_result or wait_result == -1 then
    return { ok = false, error = "Google 翻译请求超时" }
  end

  if not response then
    return { ok = false, error = "未知错误：翻译未返回结果" }
  end

  return response
end

return M
