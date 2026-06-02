--============================================================================
-- translate.nvim - ui.lua
-- 文本获取 + 翻译结果显示（浮动窗口/分屏/替换）
--============================================================================

local M = {}

-- ============================================================================
-- 获取文本
-- ============================================================================

-- 获取 visual 选区的起止位置 (1-based from getpos)
local function get_visual_range()
  local _, start_line, start_col = unpack(vim.fn.getpos("'<"))
  local _, end_line, end_col = unpack(vim.fn.getpos("'>"))
  local mode = vim.fn.visualmode()
  return start_line, start_col, end_line, end_col, mode
end

function M.get_selected_text()
  local mode = vim.api.nvim_get_mode().mode
  if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
    return nil
  end

  pcall(vim.cmd, "normal! \27")

  local start_line, start_col, end_line, end_col, vis_mode = get_visual_range()

  if vis_mode == "V" then
    end_col = #vim.fn.getline(end_line)
  end

  -- getpos 返回 1-based，nvim_buf_get_text 需要 0-based
  local lines = vim.api.nvim_buf_get_text(0, start_line - 1, start_col - 1, end_line - 1, end_col, {})
  return table.concat(lines, "\n")
end

function M.get_word_under_cursor()
  return vim.fn.expand("<cword>")
end

function M.get_current_line()
  return vim.fn.getline(".")
end

-- ============================================================================
-- 浮动窗口
-- ============================================================================

function M.show_float(original_text, translated_text, lang, win_config)
  local original_lines = vim.split(original_text, "\n")
  local translated_lines = vim.split(translated_text, "\n")

  local display_lines = {}
  vim.list_extend(display_lines, { "📖 Source", "──────────────────" })
  vim.list_extend(display_lines, original_lines)
  vim.list_extend(display_lines, { "", "🌐 " .. lang, "──────────────────" })
  vim.list_extend(display_lines, translated_lines)
  vim.list_extend(display_lines, { "", "[q/ESC 关闭] [s 水平分屏] [v 垂直分屏] [r 替换]" })

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, display_lines)

  -- 计算窗口尺寸
  local max_width = win_config.max_width or 80
  local max_height = win_config.max_height or 20

  local content_width = 0
  for _, line in ipairs(display_lines) do
    local w = vim.fn.strdisplaywidth(line)
    if w > content_width then content_width = w end
  end

  local win_width = math.min(content_width + 6, max_width)
  local win_height = math.min(#display_lines + 2, max_height)

  -- 计算窗口位置：光标下方
  local cursor_pos = vim.api.nvim_win_get_cursor(0)
  local win_pos = vim.api.nvim_win_get_position(0)
  local row = cursor_pos[1] - win_pos[1] + 3
  local col = cursor_pos[2]

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "win",
    row = row,
    col = col,
    width = win_width,
    height = win_height,
    style = "minimal",
    border = win_config.border or "rounded",
    zindex = 50,
    focusable = true,
  })

  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "markdown"
  vim.wo[win].cursorline = false
  vim.wo[win].wrap = true
  vim.wo[win].conceallevel = 2

  -- 快捷键
  local function close_window()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  local map_opts = { buffer = buf, noremap = true, silent = true, nowait = true }

  vim.keymap.set("n", "q", close_window, map_opts)
  vim.keymap.set("n", "<ESC>", close_window, map_opts)
  vim.keymap.set("n", "<C-c>", close_window, map_opts)
  vim.keymap.set("n", "s", function()
    close_window()
    M.show_split(original_text, translated_text, lang, "h")
  end, map_opts)
  vim.keymap.set("n", "v", function()
    close_window()
    M.show_split(original_text, translated_text, lang, "v")
  end, map_opts)
  vim.keymap.set("n", "r", function()
    close_window()
    M.replace_text(original_text, translated_text)
  end, map_opts)

  return { buf = buf, win = win }
end

-- ============================================================================
-- 分屏窗口
-- ============================================================================

function M.show_split(original_text, translated_text, lang, direction)
  vim.cmd(direction == "v" and "vsplit" or "split")
  local new_win = vim.api.nvim_get_current_win()

  vim.cmd("enew")
  local buf = vim.api.nvim_get_current_buf()

  local original_lines = vim.split(original_text, "\n")
  local translated_lines = vim.split(translated_text, "\n")

  local display_lines = {}
  vim.list_extend(display_lines, { "📖 Source", "══════════════" })
  vim.list_extend(display_lines, original_lines)
  vim.list_extend(display_lines, { "", "🌐 " .. lang, "══════════════" })
  vim.list_extend(display_lines, translated_lines)
  vim.list_extend(display_lines, { "", "[q 关闭]" })

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, display_lines)

  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].filetype = "markdown"

  vim.keymap.set("n", "q", function()
    if vim.api.nvim_win_is_valid(new_win) then
      vim.api.nvim_win_close(new_win, true)
    end
  end, { buffer = buf, noremap = true, silent = true, nowait = true })

  return { buf = buf, win = new_win }
end

-- ============================================================================
-- 替换原文
-- ============================================================================

function M.replace_text(original_text, translated_text, visual_mode)
  if visual_mode then
    local start_line, start_col, end_line, end_col, vis_mode = get_visual_range()
    if vis_mode == "V" then
      end_col = #vim.fn.getline(end_line)
    end

    vim.api.nvim_buf_set_text(
      0,
      start_line - 1,
      start_col - 1,
      end_line - 1,
      end_col,
      vim.split(translated_text, "\n")
    )
  else
    -- Normal 模式：替换光标下单词
    local cursor = vim.api.nvim_win_get_cursor(0)
    local row = cursor[1]
    local col = cursor[2]
    local line_text = vim.fn.getline(row)
    local word = vim.fn.expand("<cword>")

    if word ~= "" then
      local cursor_col_1 = col + 1

      local word_start_1 = cursor_col_1
      while word_start_1 > 1 do
        local ch = string.sub(line_text, word_start_1 - 1, word_start_1 - 1)
        if not string.match(ch, "[%w_]") then break end
        word_start_1 = word_start_1 - 1
      end

      local word_end_1 = cursor_col_1
      while word_end_1 < #line_text do
        local ch = string.sub(line_text, word_end_1 + 1, word_end_1 + 1)
        if not string.match(ch, "[%w_]") then break end
        word_end_1 = word_end_1 + 1
      end

      vim.api.nvim_buf_set_text(
        0,
        row - 1,
        word_start_1 - 1,
        row - 1,
        word_end_1,
        { translated_text }
      )
    end
  end
end

return M
