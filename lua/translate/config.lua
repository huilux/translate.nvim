--============================================================================
-- translate.nvim - config.lua
-- 职责：定义插件的默认配置，并将用户配置深度合并进来
--============================================================================

--[[
  ====== Lua 语言基础 ======

  1. `local` 关键字：
     声明局部变量。没有 local 的变量默认是全局变量，
     会污染全局命名空间，非常危险！写插件时每个变量都要加 local。

     例如：
       local x = 10        -- 局部变量，只在这个文件内可见
       x = 10              -- 全局变量，整个 Neovim 进程可见（不要这样写！）

  2. `{}` 即 table：
     Lua 只有一种复合数据结构——table（表）。
     table 可以当数组用、当字典用、当对象用、甚至三种混用。
     这是 Lua 最核心的概念。

     例如：
       local arr = {10, 20, 30}        -- 数组，arr[1] = 10（Lua 数组从 1 开始！）
       local dict = {key = "value"}    -- 字典，dict["key"] 或 dict.key
       local mix = {10, name = "hi"}   -- 混合用法

  3. `M` 作为模块的导出对象：
     M 就是一个普通的 table，我们在里面放函数和数据，
     文件末尾 `return M` 把它导出。
     其他文件用 `require("translate.config")` 就能拿到这个 M。
--]]

-- M 是"模块"的缩写，用 table 来组织模块
local M = {}

-- ============================================================================
-- 默认配置
-- ============================================================================
-- 用户通过 setup() 传入的配置会覆盖默认值，未传入的字段保持默认值
M.defaults = {
  ------------------------------------------------------------------
  -- 当前使用的翻译后端
  -- 可选值: "openai" | "anthropic" | "google" | "ollama"
  ------------------------------------------------------------------
  backend = "openai",

  ------------------------------------------------------------------
  -- 目标语言
  -- 这里不是 ISO 语言代码（如 zh-CN），而是自然语言描述
  -- 因为大模型更容易理解自然语言，而且可以精确控制翻译风格
  -- 例如："Chinese"、"Simplified Chinese"、"Japanese"
  -- 换后端时会自动转换为对应的语言代码
  ------------------------------------------------------------------
  target_lang = "Chinese",

  ------------------------------------------------------------------
  -- 默认显示模式
  -- "float"  = 在光标附近弹出浮动窗口
  -- "split"  = 在当前 buffer 上方水平分屏显示
  -- "vsplit" = 在当前 buffer 右侧垂直分屏显示
  -- 用户可以通过不同快捷键覆盖此默认值
  ------------------------------------------------------------------
  display = "float",

  ------------------------------------------------------------------
  -- 浮动窗口样式（仅当 display = "float" 时生效）
  ------------------------------------------------------------------
  window = {
    max_width = 80, -- 浮动窗口最大宽度（列数）
    max_height = 20, -- 浮动窗口最大高度（行数）
    -- 边框样式:
    --   "none"   - 无边框
    --   "single" - 单线 ─── │
    --   "double" - 双线 ═══ ║
    --   "rounded"- 圆角 ╭──╮（推荐）
    --   "solid"  - 实线 ━━━ ┃
    --   "shadow" - 阴影效果
    border = "rounded",
  },

  ------------------------------------------------------------------
  -- OpenAI 兼容后端配置
  -- 适用: OpenAI、DeepSeek、Groq、Ollama(兼容模式) 等一切
  --        兼容 OpenAI Chat Completions API 格式的服务
  -- 环境变量: OPENAI_API_KEY
  -- DeepSeek 用户: 设 OPENAI_API_KEY=你的deepseek key
  --                改 base_url 为 https://api.deepseek.com/v1
  ------------------------------------------------------------------
  openai = {
    ------------------------------------------------------------------
    -- prompt 模板: 发给大模型的系统指令
    -- {{target}} 会被替换成 target_lang 的值
    ------------------------------------------------------------------
    prompt = "You are a professional translator. Translate the following text into {{target}}. Only return the translation, nothing else.",

    -- API 地址，OpenAI 兼容格式，注意必须包含 /v1
    base_url = "https://api.openai.com/v1",

    -- 模型名，推荐 gpt-4o-mini 翻译够用且便宜
    model = "gpt-4o-mini",

    ------------------------------------------------------------------
    -- API Key
    -- vim.env.OPENAI_API_KEY 读取环境变量 $OPENAI_API_KEY
    -- 不要在源码里写 Key！
    -- 在 ~/.zshrc 中设置: export OPENAI_API_KEY="sk-xxx"
    ------------------------------------------------------------------
    api_key = vim.env.OPENAI_API_KEY,

    -- 温度参数 0-2，翻译任务不需要创意，设低一些
    temperature = 0.3,

    -- 最大返回 token 数
    max_tokens = 1000,
  },

  ------------------------------------------------------------------
  -- Anthropic 原生 Messages API
  -- 适用: Claude (claude.ai)、DeepSeek 的 Anthropic 兼容端点
  -- 环境变量: ANTHROPIC_API_KEY
  -- 注意: Anthropic API 格式和 OpenAI 完全不同
  --       - system prompt 是顶层字段，不在 messages 数组里
  --       - 响应结构也不同:
  --         content[0].text (Anthropic) vs choices[0].message.content (OpenAI)
  --       - 需要额外的 header: anthropic-version, x-api-key
  -- 这也是为什么不能复用 openai.lua
  ------------------------------------------------------------------
  anthropic = {
    prompt = "You are a professional translator. Translate the following text into {{target}}. Only return the translation, nothing else.",

    base_url = "https://api.anthropic.com/v1",

    -- Claude 推荐模型，按价格排序:
    --   claude-haiku-4-5  - 最快最便宜
    --   claude-sonnet-4-6 - 翻译质量好
    --   claude-opus-4-7   - 最强但贵
    model = "claude-sonnet-4-6",

    api_key = vim.env.ANTHROPIC_API_KEY,

    max_tokens = 1000,
  },

  ------------------------------------------------------------------
  -- Google 翻译配置（免费，无需 API Key）
  -- 内部使用 translate.googleapis.com 的公开接口
  -- 注意：这是非官方接口，有频率限制
  --       如果是高频使用，建议用 Google Cloud Translation API
  ------------------------------------------------------------------
  google = {
    -- Google 翻译无需 api_key，用公开接口
    -- 前端 URL: https://translate.googleapis.com/translate_a/single
  },

  ------------------------------------------------------------------
  -- Ollama 本地模型配置
  -- 需要在本地运行 ollama serve，默认监听 localhost:11434
  -- 首次翻译时模型加载可能较慢（几秒到几十秒），后续会变快
  -- 优点：完全离线、免费、无隐私问题
  ------------------------------------------------------------------
  ollama = {
    base_url = "http://localhost:11434",

    -- 推荐翻译模型:
    --   llama3 / llama3.1  - 通用翻译不错
    --   qwen2.5           - 中英文翻译很强
    --   gemma2            - 轻量级
    -- 运行: ollama pull llama3.1
    model = "llama3",

    prompt = "You are a professional translator. Translate the following text into {{target}}. Only return the translation, nothing else.",
  },
}

-- ============================================================================
-- setup(user_opts)
-- 合并用户配置到默认配置，返回完整配置对象
-- ============================================================================
--[[
  函数签名: M.setup(user_opts)
    user_opts - 用户传入的配置 table（可选，可以传 nil 完全用默认值）

  返回值: 合并后的完整配置 table

  合并逻辑:
    1. vim.tbl_deep_extend 是 Neovim 内置的深度合并函数
       - 第1个参数 "force" 表示用户值强制覆盖默认值
       - 第2个参数是目标 table（会被修改，所以先 vim.deepcopy）
       - 第3个参数是源 table（用户配置）

    2. vim.deepcopy 深拷贝 table
       - 因为 Lua 的 table 是引用传递，直接赋值只复制了引用
       - 如果不用 deepcopy，vim.tbl_deep_extend 会直接修改 M.defaults
       - 这会导致多次调用 setup() 时配置互相污染

    3. user_opts or {}
       - `or` 是 Lua 的逻辑或运算符
       - 如果 user_opts 是 nil（用户没传参数），用 {} 代替
       - 这样 tbl_deep_extend 不会报错

  为什么不用简单的 table 合并？
    因为配置是嵌套的（如 config.openai.model），普通合并只会合并第一层，
    嵌套的 table 会整个被替换。tbl_deep_extend 可以递归合并所有层级。

  示例：
    默认:  { openai = { model = "gpt-4o-mini", temperature = 0.3 } }
    用户:  { openai = { model = "deepseek-chat" } }
    结果:  { openai = { model = "deepseek-chat", temperature = 0.3 } }
    注意 temperature 保留了默认值——这就是深度合并的意义。
--]]
function M.setup(user_opts)
  -- 三步合并法：
  -- 1. vim.deepcopy(M.defaults) - 深拷贝，保护默认配置不被修改
  -- 2. user_opts or {}          - 用户配置，nil 则用空表
  -- 3. "force"                  - 用户值覆盖默认值
  local config = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), user_opts or {})

  return config
end

-- ============================================================================
-- 导出模块
-- ============================================================================
-- Lua 的模块系统：return 语句把 M 这个 table 导出
-- 其他文件用 require("translate.config") 就能拿到这个 M
return M
