local M = {}

-- Strip BOM prefix from response body
function M.strip_bom(s)
  if #s >= 3 and string.byte(s, 1) == 0xEF and string.byte(s, 2) == 0xBB and string.byte(s, 3) == 0xBF then
    return string.sub(s, 4)
  end
  return s
end

-- Trim leading and trailing whitespace
function M.trim(s)
  return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

-- Truncate string with ellipsis
function M.truncate(s, max_len)
  if #s > max_len then
    return string.sub(s, 1, max_len) .. "..."
  end
  return s
end

-- Parse JSON response, handling BOM and errors
-- Returns (ok, decoded_or_error_msg)
function M.parse_json_response(stdout)
  stdout = M.strip_bom(stdout)
  local ok, decoded = pcall(vim.json.decode, stdout)
  if not ok then
    return false, "JSON 解析失败: " .. M.truncate(tostring(decoded), 150)
      .. "\n响应片段: " .. M.truncate(stdout, 150)
  end
  return true, decoded
end

-- Execute curl asynchronously and parse response
-- opts: { cmd, env?, on_success(decoded), on_error(msg) }
-- Returns: vim.system handle for cancellation
function M.curl_request(opts)
  local sys_opts = {}
  if opts.env then
    sys_opts.env = opts.env
  end
  local handle
  handle = vim.system(opts.cmd, sys_opts, function(result)
    if result.code ~= 0 then
      local err = M.truncate(result.stderr or "", 200)
      opts.on_error("网络请求失败: " .. err)
      return
    end

    local ok, decoded = M.parse_json_response(result.stdout)
    if not ok then
      opts.on_error(decoded) -- decoded is error msg here
      return
    end

    if decoded.error then
      local msg = type(decoded.error) == "table"
        and (decoded.error.message or vim.inspect(decoded.error))
        or tostring(decoded.error)
      opts.on_error("API 错误: " .. msg)
      return
    end

    opts.on_success(decoded)
  end)
  return handle
end

return M
