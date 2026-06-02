--============================================================================
-- translate.nvim - init.lua
-- 职责: 插件入口，整合所有模块，提供 setup() 和快捷键
--============================================================================

--[[
  ====== Neovim 插件开发: init.lua 是什么 ======

  当用户执行 require("translate") 时，Lua 会查找:
    1. lua/translate.lua
    2. lua/translate/init.lua  ← 就是本文件

  所以 init.lua 是一个目录的默认入口文件。
  require("translate") 加载本文件，
  require("translate.config") 加载 lua/translate/config.lua。

  插件结构总结:
    translate/
    ├── init.lua     ← require("translate")  → 本文件
    ├── config.lua   ← require("translate.config")
    ├── ui.lua       ← require("translate.ui")
    └── backends/
        ├── init.lua  ← require("translate.backends")
        ├── openai.lua ← require("translate.backends.openai")
        └── ...
--]]

local M = {}

-- 模块级变量
M.config = nil
local _translate_id = 0 -- 翻译请求计数器，用于处理并发请求

-- --------------------------------------------------------------------------
-- M.setup(user_opts)
-- 初始化插件: 合并配置 + 注册快捷键 + 注册命令
-- --------------------------------------------------------------------------
--[[
  这是所有 Neovim 插件的标准入口函数。
  用户在 lazy.nvim 的 config 回调中调用它:
    config = function()
      require('translate').setup({ ... })
    end

  调用流程:
    setup(user_opts)
      ├── config.lua setup(user_opts) → 合并配置
      ├── 检查所选后端是否可用
      ├── 注册快捷键到全局
      └── 注册 Ex 命令
--]]
function M.setup(user_opts)
  -- 第1步: 合并配置
  local config = require("translate.config")
  M.config = config.setup(user_opts)

  -- 第2步: 验证后端配置（可选提示）
  -- 如果用户选了 openai 但没设 API Key，给个警告
  if M.config.backend == "openai" then
    if not M.config.openai.api_key or M.config.openai.api_key == "" then
      vim.schedule(function()
        -- vim.schedule 把函数放到 Neovim 事件循环的下一个 tick 执行
        -- 这样可以避免在 startup 期间弹出通知（通知系统可能还没初始化完）
        vim.notify(
          "[translate.nvim] 未检测到 OPENAI_API_KEY 环境变量，\n请在 ~/.zshrc 中设置: export OPENAI_API_KEY=your-key",
          vim.log.levels.WARN,
          { title = "translate.nvim" }
        )
      end)
    end
  elseif M.config.backend == "anthropic" then
    if not M.config.anthropic.api_key or M.config.anthropic.api_key == "" then
      vim.schedule(function()
        vim.notify(
          "[translate.nvim] 未检测到 ANTHROPIC_API_KEY 环境变量，\n请在 ~/.zshrc 中设置: export ANTHROPIC_API_KEY=your-key",
          vim.log.levels.WARN,
          { title = "translate.nvim" }
        )
      end)
    end
  elseif M.config.backend == "ollama" then
    -- Ollama 不需要 API Key，但可以检查服务是否在运行（可选）
    -- 这里跳过，避免每次启动都触发网络请求
  end

  -- 第3步: 注册用户命令
  M._create_commands()

  -- 第4步: 注册快捷键
  M._register_keymaps()
end

-- --------------------------------------------------------------------------
-- _create_commands()
-- 注册 Ex 命令: :Translate 和 :TranslateReplace
-- --------------------------------------------------------------------------
--[[
  nvim_create_user_command 参数:
    1. name     - 命令名（必须是首字母大写）
    2. callback - 执行的回调函数
    3. opts     - 选项表
       - desc: 命令说明
       - bang: true 表示支持 :Translate! 语法（! 切换行为）
       - range: "%" 表示在 visual 模式下对选中范围操作
--]]
function M._create_commands()
  -- :Translate - 翻译光标单词，浮动显示
  vim.api.nvim_create_user_command("Translate", function(cmd_opts)
    -- cmd_opts.args 是命令后面输入的文本
    -- :Translate hello → cmd_opts.args = "hello"
    -- cmd_opts.bang 如果用户输入了 :Translate! 则为 true
    -- cmd_opts.range 如果用户从 visual 模式触发，包含 {line1, line2}

    if cmd_opts.range > 0 then
      -- visual 模式触发 :'<,'>Translate
      M.translate_selection(M.config.display)
    elseif cmd_opts.bang then
      -- :Translate! → 翻译单词并替换
      M.translate_word("replace")
    else
      -- :Translate → 翻译单词，浮动显示
      M.translate_word(M.config.display)
    end
  end, {
    desc = "翻译文本 (用 ! 替换原文)",
    bang = true, -- 允许 :Translate! 语法
    range = "%", -- 允许在 visual 模式使用
  })
end

-- --------------------------------------------------------------------------
-- _register_keymaps()
-- 注册全局快捷键
-- --------------------------------------------------------------------------
--[[
  快捷键设计:
    <leader> 默认为空格键

    Normal 模式:
      <leader>tw  → 翻译光标下单词 → float window
      <leader>tW  → 翻译光标下单词 → split (水平分屏)

    Visual 模式:
      <leader>tr  → 翻译选中文本 → float window
      <leader>ts  → 翻译选中文本 → vsplit (垂直分屏)
      <leader>tR  → 翻译选中文本 → 替换原文
      <leader>tS  → 翻译选中文本 → split (水平分屏)
--]]
function M._register_keymaps()
  local map_opts = { noremap = true, silent = true }

  -- ----- Normal 模式 -----
  vim.keymap.set("n", "<leader>tw", function()
    M.translate_word("float")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate word (float)" }))
  -- vim.tbl_extend 合并表，类似配置合并但更简单
  -- 这里把 desc 合并到 map_opts 里

  vim.keymap.set("n", "<leader>tW", function()
    M.translate_word("split")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate word (split)" }))

  vim.keymap.set("n", "<leader>tv", function()
    M.translate_word("vsplit")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate word (vsplit)" }))

  -- ----- Visual 模式 -----
  -- "x" 模式代表 visual 选择模式（不包括 select 模式）
  vim.keymap.set("x", "<leader>tr", function()
    M.translate_selection("float")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate selection (float)" }))

  vim.keymap.set("x", "<leader>ts", function()
    M.translate_selection("vsplit")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate selection (vsplit)" }))

  vim.keymap.set("x", "<leader>tS", function()
    M.translate_selection("split")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate selection (split)" }))

  vim.keymap.set("x", "<leader>tR", function()
    M.translate_selection("replace")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate selection + replace" }))
end

-- ============================================================================
-- 翻译入口函数
-- ============================================================================

-- --------------------------------------------------------------------------
-- M.translate_word(display_mode)
-- 翻译光标下的单词，用指定模式显示结果
-- --------------------------------------------------------------------------
function M.translate_word(display_mode)
  local ui = require("translate.ui")
  local word = ui.get_word_under_cursor()

  if word == "" then
    word = ui.get_current_line()
  end

  if word == "" then
    vim.notify("无可翻译文本", vim.log.levels.WARN, { title = "translate.nvim" })
    return
  end

  _translate_id = _translate_id + 1
  local this_id = _translate_id

  vim.api.nvim_echo({ { "翻译中...", "Comment" } }, false, {})

  local backends = require("translate.backends")
  backends.translate(M.config, word, function(result)
    vim.schedule(function()
      if this_id ~= _translate_id then
        return
      end

      vim.api.nvim_echo({}, false, {})

      if result.ok then
        M._show_result(word, result.result, display_mode)
      else
        vim.notify("翻译失败: " .. (result.error or "未知错误"), vim.log.levels.ERROR, { title = "translate.nvim" })
      end
    end)
  end)
end

-- --------------------------------------------------------------------------
-- M.translate_selection(display_mode)
-- 翻译 visual 模式选中的文本
-- --------------------------------------------------------------------------
function M.translate_selection(display_mode)
  local ui = require("translate.ui")
  local text = ui.get_selected_text()

  if not text or text == "" then
    vim.notify("无可翻译文本", vim.log.levels.WARN, { title = "translate.nvim" })
    return
  end

  _translate_id = _translate_id + 1
  local this_id = _translate_id

  vim.api.nvim_echo({ { "翻译中...", "Comment" } }, false, {})

  local backends = require("translate.backends")
  backends.translate(M.config, text, function(result)
    vim.schedule(function()
      if this_id ~= _translate_id then
        return
      end

      vim.api.nvim_echo({}, false, {})

      if result.ok then
        M._show_result(text, result.result, display_mode)
      else
        vim.notify("翻译失败: " .. (result.error or "未知错误"), vim.log.levels.ERROR, { title = "translate.nvim" })
      end
    end)
  end)
end

-- --------------------------------------------------------------------------
-- _show_result(original, translated, display_mode)
-- 根据显示模式展示翻译结果
-- --------------------------------------------------------------------------
function M._show_result(original, translated, display_mode)
  local ui = require("translate.ui")
  local lang = M.config.target_lang

  if display_mode == "replace" then
    -- 替换模式：直接替换原文
    ui.replace_text(original, translated)
    vim.notify("已替换为翻译", vim.log.levels.INFO, { title = "translate.nvim", timeout = 1500 })
  elseif display_mode == "split" then
    -- 水平分屏
    ui.show_split(original, translated, lang, "h")
  elseif display_mode == "vsplit" then
    -- 垂直分屏
    ui.show_split(original, translated, lang, "v")
  else
    -- 默认浮动窗口
    ui.show_float(original, translated, lang, M.config.window)
  end
end

-- --------------------------------------------------------------------------
-- M.switch_backend(name)
-- 动态切换翻译后端（方便临时切换）
-- --------------------------------------------------------------------------
function M.switch_backend(name)
  local available = require("translate.backends").get_available_backends()
  local found = false
  for _, n in ipairs(available) do
    if n == name then
      found = true
      break
    end
  end

  if not found then
    vim.notify(
      "无效后端: " .. name .. "\n可用后端: " .. table.concat(available, ", "),
      vim.log.levels.ERROR,
      { title = "translate.nvim" }
    )
    return
  end

  M.config.backend = name
  vim.notify("已切换到后端: " .. name, vim.log.levels.INFO, { title = "translate.nvim" })
end

-- ============================================================================
-- 导出模块
-- ============================================================================
return M
