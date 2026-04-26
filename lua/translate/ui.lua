--============================================================================
-- translate.nvim - ui.lua
-- 职责: 从 buffer 获取文本 + 显示翻译结果（浮动窗口/分屏/替换）
--============================================================================

--[[
  ====== Neovim API 分层说明 ======

  Neovim 的 Lua API 分为几个层级，理解这一点是插件开发的基础：

  1. vim.fn.xxx()  —  旧的 VimScript 函数，通过 Lua 桥调用
     例如: vim.fn.expand("<cword>")  获取光标下单词
           vim.fn.getline(".")       获取当前行文本
     本质是调用 Vim 的内置函数，速度较慢但功能齐全

  2. vim.api.nvim_xxx() —  Neovim 原生 C API
     例如: vim.api.nvim_buf_get_lines()   获取 buffer 行
           vim.api.nvim_open_win()        创建窗口
           vim.api.nvim_buf_set_text()    修改 buffer 文本
     这是 0.5+ 版本新增的原生 API，性能更好，是写插件的主要接口

  3. vim.bo / vim.wo / vim.o — 选项访问
     例如: vim.bo.filetype = "markdown"  设置 buffer 的 filetype
           vim.wo.number = true          设置窗口的 linenumber
     这是 vim.api.nvim_set_option_value() 的简化版，推荐使用

  4. vim.uv —  libuv 事件循环（定时器、进程管理）
     例如: vim.uv.new_timer()  创建定时器

  5. vim.system() —  异步执行外部命令
     本插件用 vim.system 发 curl 请求，不阻塞编辑器 UI
--]]

local M = {}

-- ============================================================================
-- 第一部分: 获取文本
-- ============================================================================

-- --------------------------------------------------------------------------
-- get_visual_range()
-- 获取 visual 模式下选中区域的起止行列号
-- --------------------------------------------------------------------------
--[[
  Neovim 中行列号的约定:
  - 行号 (row, line): 从 1 开始
  - 列号 (col):       从 0 开始（光标位置）或从 1 开始（getpos）
  - 所以处理时要注意转换！

  vim.fn.getpos("'<") 返回选中区域的起点
    返回格式: {bufnum, line, col, offset}
    - bufnum = 0 表示当前 buffer
    - line   = 起始行号 (1-based)
    - col    = 起始列号 (1-based)

  vim.fn.getpos("'>") 返回选中区域的终点
    同样格式，取 line 和 col

  vim.fn.getregtype("v") 返回选择类型:
    - "v"     普通 charwise 选择
    - "V"     整行选择 (linewise)
    - "\x16"  块选择 (blockwise)，这是个控制字符
--]]
local function get_visual_range()
  -- 获取选择起点的行号、列号
  -- '< 是 Vim 的标记，表示上一次 visual 选择的开始
  local _, start_line, start_col = unpack(vim.fn.getpos("'<"))
  -- unpack() 把数组解包成多个返回值，类似 JS 的解构
  -- 例如: unpack({1, 10, 5}) → 返回 1, 10, 5
  -- 用 _ 忽略第一个返回值 bufnum

  -- 获取选择终点的行号、列号
  -- '> 是上一次 visual 选择的结束
  local _, end_line, end_col = unpack(vim.fn.getpos("'>"))

  -- 获取选择模式: "v" / "V" / "\x16"
  local mode = vim.fn.visualmode()

  return start_line, start_col, end_line, end_col, mode
end

-- --------------------------------------------------------------------------
-- M.get_selected_text()
-- 获取 visual 模式下用户选中的文本，支持跨行选择
-- --------------------------------------------------------------------------
--[[
  返回值: 选中的文本字符串，如果没有选中则返回 nil

  实现步骤:
  1. 检查当前是否是 visual 模式
  2. 如果不是 visual 模式，先退出 visual 回到 normal，避免影响后续操作
  3. 尝试获取 '< '> 起止位置
  4. 用 nvim_buf_get_text() 获取选中区域的文本

  注意: 这个函数必须在 visual 模式下调用才有效
        我们会在快捷键回调中调用这个函数，此时用户刚在 visual 模式下选中文本并按下快捷键
--]]
function M.get_selected_text()
  -- vim.api.nvim_get_mode() 返回当前模式
  -- 返回格式: { mode = "v", blocking = false }
  --   "v"  = visual (字符选择)
  --   "V"  = visual line (整行选择)
  --   "\22" = visual block (块选择), 也就是 Ctrl-V
  local mode = vim.api.nvim_get_mode().mode

  -- 如果不是 visual 模式，尝试其他方式
  if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
    return nil
  end

  -- 退出 visual 模式，回到 normal 模式
  -- 使用 pcall（protected call，类似 try-catch）防止 vim.cmd 失败
  -- 即使这个调用中断了正在运行的快捷键，也能安全处理
  pcall(vim.cmd, "normal! \27")
  -- \27 是 ESC 键的 ASCII 码
  -- "normal!" 的 ! 表示不使用用户 remap，保证执行的是原生 ESC

  -- 获取选择范围
  local start_line, start_col, end_line, end_col, vis_mode = get_visual_range()

  -- 处理 linewise 选择（V 模式，整行选择）
  -- linewise 选择时，end_col 是很大的值（表示选中了整行）
  -- 需要把这个"无限大"的列号转换为实际行尾的列号
  if vis_mode == "V" then
    -- 获取结束行的长度
    -- vim.fn.getline(end_line) 返回第 end_line 行的文本
    -- # 操作符获取字符串长度（Lua 中 # 用于获取长度）
    end_col = #vim.fn.getline(end_line)
  end

  -- 使用 nvim_buf_get_text 获取跨行文本
  -- 参数: buffer_id, start_row, start_col, end_row, end_col, 参数表
  -- 注意: nvim_buf_get_text 的行是 0-based，列也是 0-based
  -- 而 getpos 返回的是 1-based，所以需要转换！
  local lines = vim.api.nvim_buf_get_text(
    0,              -- 0 表示当前 buffer（这是 Neovim API 的约定）
    start_line - 1, -- 转 0-based: 第1行变成第0行
    start_col - 1,  -- 转 0-based: 第1列变成第0列
    end_line - 1,   -- 转 0-based
    end_col,        -- end_col 在 getpos 中已经是 exclusive 的，转 0-based 后刚好
    {}              -- 额外选项，空表就行
  )

  -- nvim_buf_get_text 返回的是字符串数组（每行一个元素）
  -- 需要用 table.concat 把它们拼起来，行与行之间加换行符
  return table.concat(lines, "\n")
end

-- --------------------------------------------------------------------------
-- M.get_word_under_cursor()
-- 获取光标下的单词（normal 模式下使用）
-- --------------------------------------------------------------------------
--[[
  vim.fn.expand("<cword>")
    <cword> 是 Vim 的特殊标记，表示"光标下的单词"
    expand() 把它展开成实际的字符串内容

  单词的定义由 vim.bo.iskeyword 决定
  默认包括字母、数字和下划线

  返回: 单词字符串，如果光标不在任何单词上则返回空字符串 ""
--]]
function M.get_word_under_cursor()
  return vim.fn.expand("<cword>")
end

-- --------------------------------------------------------------------------
-- M.get_current_line()
-- 获取光标所在整行文本
-- --------------------------------------------------------------------------
--[[
  vim.fn.getline(".") 获取当前行的文本
  "." 在 Vim 中表示"当前行"
  也可以传行号: vim.fn.getline(5) 获取第5行
  或者 vim.api.nvim_get_current_line() 也是同样效果
--]]
function M.get_current_line()
  return vim.fn.getline(".")
end

-- ============================================================================
-- 第二部分: 浮动窗口显示
-- ============================================================================

-- --------------------------------------------------------------------------
-- show_float(original_text, translated_text, lang, win_config)
-- 在光标下方显示浮动翻译窗口
-- --------------------------------------------------------------------------
--[[
  参数:
    original_text   - 原文
    translated_text - 译文
    lang            - 目标语言（用于标题）
    win_config      - 窗口样式配置 { max_width, max_height, border }

  浮动窗口的构成：
    一个浮动窗口 = 1个 buffer + 1个 window
    - buffer: 存放文本内容（和普通文件一样，只是不写入磁盘）
    - window: 显示 buffer 的窗口，可以设置大小、位置、边框

  创建流程:
    1. 构建显示内容（标题 + 原文 + 译文 + 快捷键提示）
    2. nvim_create_buf() 创建临时 buffer
    3. nvim_buf_set_lines() 把内容写入 buffer
    4. 计算窗口大小和位置
    5. nvim_open_win() 打开浮动窗口
    6. 设置窗口选项（只读、不可修改等）
    7. 注册关闭快捷键（q / ESC / <C-c>）
--]]
function M.show_float(original_text, translated_text, lang, win_config)
  -- ------ 第1步: 构建显示内容 ------
  -- 将原文和译文按 \n 拆成多行，再拼到 display_lines 中
  -- 因为 nvim_buf_set_lines 要求每个元素是单独一行，不能包含换行符
  -- vim.split(s, "\n") 按换行符拆分字符串为数组（类似 Python 的 s.split("\n")）
  local original_lines = vim.split(original_text, "\n")
  local translated_lines = vim.split(translated_text, "\n")

  -- 逐段拼接，确保每个元素都是一行
  local display_lines = {}
  -- vim.list_extend(dest, src) 把 src 数组的元素逐一追加到 dest 末尾
  -- 不能用 table.insert 嵌套数组（会变成二维数组）
  vim.list_extend(display_lines, { "📖 Source", "──────────────────" })
  vim.list_extend(display_lines, original_lines)
  vim.list_extend(display_lines, { "", "🌐 " .. lang, "──────────────────" })
  vim.list_extend(display_lines, translated_lines)
  vim.list_extend(display_lines, { "", "[q/ESC 关闭] [s 分屏] [r 替换]" })

  -- ------ 第2步: 创建临时 buffer ------
  local buf = vim.api.nvim_create_buf(false, true)

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, display_lines)

  -- ------ 第3步: 计算窗口尺寸 ------
  local max_width = win_config.max_width or 80
  local max_height = win_config.max_height or 20

  -- 计算内容中最长一行的宽度
  local content_width = 0
  for _, line in ipairs(display_lines) do
    -- vim.fn.strdisplaywidth() 计算字符串的显示宽度（处理中文等宽字符）
    -- 中文字符占2个英文字符宽，strdisplaywidth 会正确计算
    local w = vim.fn.strdisplaywidth(line)
    if w > content_width then
      content_width = w
    end
  end

  -- 窗口宽度: 内容宽度 + 左右padding各2 + 边框（2个字符）
  local win_width = math.min(content_width + 4 + 2, max_width)
  -- 窗口高度: 内容行数 + 上下padding各1
  local win_height = math.min(#display_lines + 2, max_height)

  -- ------ 第4步: 计算窗口位置 ------
  -- 获取光标在屏幕上的位置
  -- nvim_win_get_cursor(0) 返回 {row, col}（都是 1-based，col 是 0-based）
  -- 这里是相对于文件的，不是屏幕坐标
  local cursor_pos = vim.api.nvim_win_get_cursor(0)
  local cursor_row = cursor_pos[1] -- 行号（文件中）
  local cursor_col = cursor_pos[2] -- 列号（文件中，0-based）

  -- 获取当前窗口左上角在屏幕上的位置
  -- nvim_win_get_position(0) 返回 {row, col}（屏幕上的绝对坐标）
  local win_pos = vim.api.nvim_win_get_position(0)
  local win_top = win_pos[1] -- 窗口顶部所在屏幕行

  -- 计算浮动窗口的行位置: 放在光标下方3行
  -- 这样不会遮挡选中区域
  local row = cursor_row - win_top + 3

  -- 计算浮动窗口的列位置: 和光标同列，但不超过屏幕右侧
  local col = cursor_col

  -- ------ 第5步: 打开浮动窗口 ------
  -- nvim_open_win 的参数表
  local opts = {
    -- relative 决定位置的计算方式
    --   "cursor" = 相对于光标位置
    --   "win"    = 相对于当前窗口左上角
    --   "editor" = 相对于整个编辑器
    relative = "win",

    -- 窗口位置 (row, col)
    row = row,
    col = col,

    -- 窗口大小
    width = win_width,
    height = win_height,

    -- 窗口样式
    style = "minimal", -- 无行号、无状态栏等装饰（浮动窗口标配）

    -- 边框
    -- border 可以是一个字符串 "single"/"double"/"rounded"/"solid"/"shadow"/"none"
    -- 也可以是自定义字符数组
    border = win_config.border or "rounded",

    -- 窗口层级，数字越大越在上层
    -- 设为较大的值避免被其他浮动窗口遮挡
    zindex = 50,

    -- 不聚焦到浮动窗口，焦点留在原文件
    -- false 的话用户按键还是在原 buffer 中
    focusable = true,
  }

  -- 打开窗口！
  -- 第2个参数 true: 进入浮动窗口，光标聚焦到翻译 UI
  -- 这样用户可以直接按 q/ESC/s/r 操作
  local win = vim.api.nvim_open_win(buf, true, opts)

  -- ------ 第6步: 设置窗口和 buffer 选项 ------

  -- Buffer 选项 (vim.bo)
  -- vim.bo[buf] 设置指定 buffer 的选项
  -- 也可以用 vim.api.nvim_buf_set_option(buf, name, value)
  vim.bo[buf].modifiable = false    -- 不可修改
  vim.bo[buf].bufhidden = "wipe"    -- 窗口关闭时自动删除 buffer
  vim.bo[buf].filetype = "markdown" -- 设置 filetype 以获得语法高亮

  -- Window 选项 (vim.wo)
  -- vim.wo[win] 设置指定 window 的选项
  vim.wo[win].cursorline = false -- 不显示光标行高亮
  vim.wo[win].wrap = true        -- 允许长文本换行
  vim.wo[win].conceallevel = 2   -- 隐藏 markdown 语法字符

  -- ------ 第7步: 注册关闭快捷键 ------
  -- 浮动窗口中的按键映射
  -- vim.api.nvim_buf_set_keymap 用于设置 buffer 本地快捷键
  local function close_window()
    -- pcall 防止窗口已关闭时再次关闭导致报错
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end

  -- 注册关闭快捷键
  local keymaps = { "q", "<ESC>", "<C-c>" }
  for _, key in ipairs(keymaps) do
    --[[
      nvim_buf_set_keymap 参数:
        1. buf   - buffer handle
        2. mode  - "n" normal 模式
        3. key   - 快捷键
        4. cmd   - 要执行的命令（可以是函数，但建议用 :lua 方式）
        5. opts  - 选项表 { noremap = true, silent = true, nowait = true }
            noremap: 不递归映射
            silent:  不在命令行显示执行的命令
            nowait:  不等待其他映射
    --]]
    vim.api.nvim_buf_set_keymap(buf, "n", key, "", {
      noremap = true,
      silent = true,
      nowait = true,
      callback = close_window,
    })
  end

  return { buf = buf, win = win }
end

-- ============================================================================
-- 第三部分: 分屏窗口显示
-- ============================================================================

-- --------------------------------------------------------------------------
-- show_split(original_text, translated_text, lang, direction)
-- 创建分屏窗口显示翻译结果
-- --------------------------------------------------------------------------
--[[
  参数:
    original_text   - 原文
    translated_text - 译文
    lang            - 目标语言
    direction       - "h" 水平分屏 | "v" 垂直分屏

  分屏窗口和浮动窗口的区别:
  - 分屏是一个真正的 Neovim 窗口，会改变主窗口的大小
  - 浮动窗口是悬浮在上层的，不影响布局
  - 分屏适合需要仔细阅读、对比的场景

  创建流程:
    1. 根据方向执行 vsplit / split 命令
    2. 在新窗口中创建 buffer
    3. 写入内容
    4. 设置不可修改、关闭时自动删除
--]]
function M.show_split(original_text, translated_text, lang, direction)
  -- ------ 第1步: 执行分屏命令 ------
  -- vim.cmd() 执行 Ex 命令
  -- 先保存当前窗口 ID，分屏后能区分新旧窗口
  local original_win = vim.api.nvim_get_current_win()

  if direction == "v" then
    -- vim.cmd("vsplit") 垂直分屏，新窗口在当前窗口右侧
    vim.cmd("vsplit")
  else
    -- vim.cmd("split") 水平分屏，新窗口在当前窗口上方
    vim.cmd("split")
  end

  -- 分屏后当前窗口变成了新窗口
  local new_win = vim.api.nvim_get_current_win()

  -- ------ 第2步: 创建并写入内容 ------
  -- 在新窗口中创建临时 buffer
  -- "enew" 创建一个全新的空 buffer，且不关联文件
  vim.cmd("enew")

  local buf = vim.api.nvim_get_current_buf()

  -- 构建显示内容（拆多行，避免 nvim_buf_set_lines 换行报错）
  local original_lines = vim.split(original_text, "\n")
  local translated_lines = vim.split(translated_text, "\n")

  local display_lines = {}
  vim.list_extend(display_lines, { "📖 Source", "══════════════" })
  vim.list_extend(display_lines, original_lines)
  vim.list_extend(display_lines, { "", "🌐 " .. lang, "══════════════" })
  vim.list_extend(display_lines, translated_lines)
  vim.list_extend(display_lines, { "", "[q 关闭]" })

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, display_lines)

  -- ------ 第3步: 设置 buffer 选项 ------
  vim.bo[buf].modifiable = false -- 只读
  vim.bo[buf].bufhidden = "wipe" -- 关闭时删除
  vim.bo[buf].buftype = "nofile" -- 不关联任何文件
  vim.bo[buf].filetype = "markdown"

  -- ------ 第4步: 注册关闭快捷键 ------
  -- 在 normal 模式按 q 关闭当前窗口
  vim.api.nvim_buf_set_keymap(buf, "n", "q", "", {
    noremap = true,
    silent = true,
    nowait = true,
    callback = function()
      -- 如果当前窗口还有效，关闭它
      if vim.api.nvim_win_is_valid(new_win) then
        vim.api.nvim_win_close(new_win, true)
      end
    end,
  })

  return { buf = buf, win = new_win }
end

-- ============================================================================
-- 第四部分: 替换原文
-- ============================================================================

-- --------------------------------------------------------------------------
-- M.replace_text(original_text, translated_text)
-- 用译文替换编辑器中的原文
-- --------------------------------------------------------------------------
--[[
  替换逻辑取决于用户是在 normal 模式还是 visual 模式:

  Visual 模式:
    用 nvim_buf_set_text 精确替换选中的区域
    替换的是字符位置，不会影响选区外的内容

  Normal 模式（光标单词）:
    找到光标下单词的起止列，用 nvim_buf_set_text 替换
--]]
function M.replace_text(original_text, translated_text)
  local mode = vim.api.nvim_get_mode().mode

  if mode == "v" or mode == "V" or mode == "\22" then
    -- ------ Visual 模式替换 ------
    pcall(vim.cmd, "normal! \27") -- 退出 visual 模式

    local start_line, start_col, end_line, end_col, vis_mode = get_visual_range()

    -- linewise 模式需要特殊处理 end_col
    if vis_mode == "V" then
      end_col = #vim.fn.getline(end_line)
    end

    --[[
      nvim_buf_set_text 参数:
        1. buffer (0 = 当前)
        2. start_row (0-based)
        3. start_col (0-based)
        4. end_row (0-based)
        5. end_col (0-based)
        6. replacement (字符串数组，每个元素一行)
    --]]
    local replacement = vim.split(translated_text, "\n")
    -- vim.split 把字符串按分隔符拆成数组（Lua 原生没有 split）

    vim.api.nvim_buf_set_text(
      0,
      start_line - 1, -- 转 0-based
      start_col - 1,  -- 转 0-based
      end_line - 1,   -- 转 0-based
      end_col,        -- getpos 的 end_col 已经 exclusive
      replacement
    )
  else
    -- ------ Normal 模式（单词替换） ------
    -- 没有选中文本，替换光标下单词
    -- 先获取光标位置
    local cursor = vim.api.nvim_win_get_cursor(0)
    local row = cursor[1] -- 1-based
    local col = cursor[2] -- 0-based

    -- 获取当前行文本
    local line_text = vim.fn.getline(row)

    -- 获取光标下的单词
    local word = vim.fn.expand("<cword>")

    if word ~= "" then
      -- 找到单词在当前行的位置
      -- 使用 vim.fn.matchstrpos 找到单词的精确位置
      -- 但这比较复杂，简单做法是用 vim.cmd 执行 normal ciw
      -- ciw = "change inner word"

      -- 更精确的做法：找到 col 左右两边最近的单词边界
      -- [[:alnum:]] 匹配字母和数字
      local pattern_before = ".*\\zs[[:alnum:]_]\\+\\ze.*"
      -- 找到光标对应位置
      local s_col, e_col = vim.fn.matchstrpos(line_text, "\\%(" .. col + 1 .. "c\\)[[:alnum:]_]\\+")

      -- 如果上面的方式不精确，用更简单的方法:
      -- ciw 命令 — "change inner word"
      -- 但这需要操作 normal 模式
      -- 最简单的替换: 用 nvim_buf_set_text 找单词边界
      local line_before = string.sub(line_text, 1, col + 1)
      -- string.sub(s, start, end) 截取子串（Lua 中索引从 1 开始）
      local line_after = string.sub(line_text, col + 2)

      -- 用 Lua 模式匹配找单词边界
      -- %w 匹配字母数字下划线
      local before_rev = string.reverse(line_before)
      -- string.reverse 反转字符串
      local _, before_match_end = string.find(before_rev, "^%w*")
      -- string.find 返回匹配的起止位置

      local word_start = col - (before_match_end or 0)

      local _, after_match_end = string.find(line_after, "^%w*")
      local word_end = col + (after_match_end or 0)

      -- 替换
      vim.api.nvim_buf_set_text(
        0,
        row - 1,    -- 转 0-based
        word_start, -- 已经是 0-based
        row - 1,
        word_end + 1,
        { translated_text }
      )
    end
  end
end

-- ============================================================================
-- 导出模块
-- ============================================================================
return M
