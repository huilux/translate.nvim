--============================================================================
-- translate.nvim - backends/google.lua
-- Google 翻译公开接口（免费，无需 API Key）
--============================================================================

local utils = require("translate.backends.utils")

local M = {}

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

function M.translate(opts, callback)
  local text = opts.text
  local target_lang = opts.target

  if not text or text == "" then
    callback({ ok = false, error = "无可翻译文本" })
    return
  end

  local target_code = LANG_MAP[target_lang] or target_lang

  local cmd = {
    "curl", "-s", "-G",
    "--max-time", "15",
    "--data-urlencode", "client=gtx",
    "--data-urlencode", "sl=auto",
    "--data-urlencode", "tl=" .. target_code,
    "--data-urlencode", "dt=t",
    "--data-urlencode", "q=" .. text,
    "https://translate.googleapis.com/translate_a/single",
  }

  return vim.system(cmd, {}, function(result)
    if result.code ~= 0 then
      callback({ ok = false, error = "Google 翻译请求失败: " .. utils.truncate(result.stderr or "", 200) })
      return
    end

    if not result.stdout or result.stdout == "" then
      callback({ ok = false, error = "Google 翻译返回空响应，请检查网络连接" })
      return
    end

    local ok, decoded = utils.parse_json_response(result.stdout)
    if not ok then
      callback({ ok = false, error = "Google " .. decoded })
      return
    end

    local translations = decoded[1]
    if translations and #translations > 0 then
      local parts = {}
      for _, t in ipairs(translations) do
        if t[1] then
          table.insert(parts, t[1])
        end
      end
      callback({ ok = true, result = table.concat(parts, "") })
    else
      callback({ ok = false, error = "Google 翻译返回了空结果" })
    end
  end)
end

return M
