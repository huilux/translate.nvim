local M = {}

local ui = require("translate.ui")
local backends = require("translate.backends")

M.config = nil
local _translate_id = 0
local _active_handle = nil

-- --------------------------------------------------------------------------
-- M.setup(user_opts)
-- --------------------------------------------------------------------------
function M.setup(user_opts)
  local config = require("translate.config")
  M.config = config.setup(user_opts)

  M._validate_backend()
  M._create_commands()
  M._register_keymaps()
end

function M._validate_backend()
  local name = M.config.backend
  local provider = M.config.providers and M.config.providers[name]
  local backend_type = provider and provider.type or name
  local backend_config = provider or M.config[name]

  if backend_type == "openai" or backend_type == "anthropic" then
    if not backend_config or not backend_config.api_key or backend_config.api_key == "" then
      local env_name = backend_config and backend_config.api_key_env or (backend_type:upper() .. "_API_KEY")
      vim.schedule(function()
        vim.notify(
          "[translate.nvim] " .. name .. " 未检测到 API Key\n请设置: export " .. env_name .. "=your-key",
          vim.log.levels.WARN,
          { title = "translate.nvim" }
        )
      end)
    end
  end
end

-- --------------------------------------------------------------------------
-- _create_commands()
-- --------------------------------------------------------------------------
function M._create_commands()
  vim.api.nvim_create_user_command("Translate", function(cmd_opts)
    if cmd_opts.range > 0 then
      M.translate_selection(M.config.display)
    elseif cmd_opts.bang then
      M.translate_word("replace")
    else
      M.translate_word(M.config.display)
    end
  end, {
    desc = "翻译文本 (用 ! 替换原文)",
    bang = true,
    range = "%",
  })

  vim.api.nvim_create_user_command("TranslateBackend", function(cmd_opts)
    if cmd_opts.args == "" then
      vim.notify("当前后端: " .. M.config.backend, vim.log.levels.INFO, { title = "translate.nvim" })
      return
    end
    M.switch_backend(cmd_opts.args)
  end, {
    desc = "切换翻译后端 (无参数显示当前)",
    nargs = "?",
    complete = function()
      return backends.get_available_backends(M.config)
    end,
  })
end

-- --------------------------------------------------------------------------
-- _register_keymaps()
-- --------------------------------------------------------------------------
function M._register_keymaps()
  local map_opts = { noremap = true, silent = true }

  vim.keymap.set("n", "<leader>tw", function()
    M.translate_word("float")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate word (float)" }))

  vim.keymap.set("n", "<leader>tW", function()
    M.translate_word("split")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate word (split)" }))

  vim.keymap.set("n", "<leader>tv", function()
    M.translate_word("vsplit")
  end, vim.tbl_extend("force", map_opts, { desc = "Translate word (vsplit)" }))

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
-- 翻译核心
-- ============================================================================

local function get_text_for_mode()
  local mode = vim.api.nvim_get_mode().mode
  if mode == "v" or mode == "V" or mode == "\22" then
    local text = ui.get_selected_text()
    return text, mode
  end
  return nil, nil
end

function M._do_translate(text, display_mode, visual_mode)
  if not text or text == "" then
    vim.notify("无可翻译文本", vim.log.levels.WARN, { title = "translate.nvim" })
    return
  end

  _translate_id = _translate_id + 1
  local this_id = _translate_id

  if _active_handle and not _active_handle:is_closing() then
    _active_handle:kill(2)
  end

  vim.api.nvim_echo({ { "翻译中...", "Comment" } }, false, {})

  _active_handle = backends.translate(M.config, text, function(result)
    vim.schedule(function()
      if this_id ~= _translate_id then
        return
      end

      vim.api.nvim_echo({}, false, {})

      if result.ok then
        M._show_result(text, result.result, display_mode, visual_mode)
      else
        vim.notify("翻译失败: " .. (result.error or "未知错误"), vim.log.levels.ERROR, { title = "translate.nvim" })
      end
    end)
  end)
end

function M.translate_word(display_mode)
  local word = ui.get_word_under_cursor()
  if word == "" then
    word = ui.get_current_line()
  end
  M._do_translate(word, display_mode)
end

function M.translate_selection(display_mode)
  local text, visual_mode = get_text_for_mode()
  M._do_translate(text, display_mode, visual_mode)
end

function M._show_result(original, translated, display_mode, visual_mode)
  local lang = M.config.target_lang

  if display_mode == "replace" then
    ui.replace_text(original, translated, visual_mode)
    vim.notify("已替换为翻译", vim.log.levels.INFO, { title = "translate.nvim", timeout = 1500 })
  elseif display_mode == "split" then
    ui.show_split(original, translated, lang, "h")
  elseif display_mode == "vsplit" then
    ui.show_split(original, translated, lang, "v")
  else
    ui.show_float(original, translated, lang, M.config.window)
  end
end

function M.switch_backend(name)
  local available = backends.get_available_backends(M.config)
  local found = false
  for _, n in ipairs(available) do
    if n == name then
      found = true
      break
    end
  end

  if not found then
    vim.notify(
      "无效后端: " .. name .. "\n可用: " .. table.concat(available, ", "),
      vim.log.levels.ERROR,
      { title = "translate.nvim" }
    )
    return
  end

  M.config.backend = name
  vim.notify("已切换到后端: " .. name, vim.log.levels.INFO, { title = "translate.nvim" })
end

return M
