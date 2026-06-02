# translate.nvim

Neovim 翻译插件，支持多后端、多 provider，异步不阻塞。

## 特性

- **多后端**: OpenAI 兼容 / Anthropic / Google 翻译 / Ollama 本地模型
- **多 Provider**: 定义多个同类型服务（DeepSeek、GLM等），运行时切换
- **多种显示**: 浮动窗口 / 水平分屏 / 垂直分屏 / 替换原文
- **异步**: 基于 `vim.system()` + curl，不阻塞 UI
- **零依赖**: 只用 Neovim 原生 API + 系统 curl

## 安装 (lazy.nvim)

```lua
return {
  "huilux/translate.nvim",
  lazy = false,
  config = function()
    require("translate").setup({
      backend = "deepseek",
      target_lang = "Chinese",

      providers = {
        mimo = {
          type = "openai",
          api_key_env = "MIMO_API_KEY",
          base_url = "https://api.xiaomimimo.com/v1",
          model = "mimo-v2.5",
        },
        deepseek = {
          type = "anthropic",
          api_key_env = "DEEPSEEK_API_KEY",
          base_url = "https://api.deepseek.com/anthropic",
          model = "deepseek-v4-flash",
        },
      },

      window = {
        border = "rounded",
        max_width = 80,
        max_height = 20,
      },
    })
  end,
}
```

## 配置

| 字段          | 默认值                                              | 说明                                       |
| ------------- | --------------------------------------------------- | ------------------------------------------ |
| `backend`     | `"openai"`                                          | 默认后端名或 provider 名                   |
| `target_lang` | `"Chinese"`                                         | 目标语言（自然语言描述）                   |
| `display`     | `"float"`                                           | 默认显示模式：`float` / `split` / `vsplit` |
| `providers`   | `{}`                                                | 自定义 provider profiles                   |
| `window`      | `{ max_width=80, max_height=20, border="rounded" }` | 浮动窗口样式                               |

### Provider 配置

每个 provider 需指定 `type` 指向内置后端，然后覆盖需要修改的字段：

```lua
providers = {
  my_provider = {
    type = "openai",              -- 必填：openai / anthropic / google / ollama
    api_key_env = "MY_API_KEY",   -- 可选：从环境变量读取 Key
    -- api_key = "sk-xxx",        -- 或直接写 Key（不推荐提交到 git）
    base_url = "https://...",     -- 覆盖默认 URL
    model = "xxx",                -- 覆盖默认模型
    prompt = "...",               -- 覆盖默认 prompt（支持 {{target}} 占位符）
  },
}
```

`api_key` 和 `api_key_env` 二选一，`api_key` 优先。

### 内置后端默认配置

| 后端        | 需要的配置                                      |
| ----------- | ----------------------------------------------- |
| `openai`    | `api_key` 或 `api_key_env`，`base_url`，`model` |
| `anthropic` | `api_key` 或 `api_key_env`，`base_url`，`model` |
| `google`    | 无需配置（免费公开接口）                        |
| `ollama`    | `model`（默认 llama3）                          |

## 快捷键

| 模式   | 快捷键       | 功能                       |
| ------ | ------------ | -------------------------- |
| Normal | `<leader>tw` | 翻译光标下单词（浮动窗口） |
| Normal | `<leader>tW` | 翻译光标下单词（水平分屏） |
| Normal | `<leader>tv` | 翻译光标下单词（垂直分屏） |
| Visual | `<leader>tr` | 翻译选中文本（浮动窗口）   |
| Visual | `<leader>ts` | 翻译选中文本（垂直分屏）   |
| Visual | `<leader>tS` | 翻译选中文本（水平分屏）   |
| Visual | `<leader>tR` | 翻译选中文本并替换原文     |

## 命令

| 命令                       | 说明                                      |
| -------------------------- | ----------------------------------------- |
| `:Translate`               | 翻译光标下单词                            |
| `:Translate!`              | 翻译并替换原文                            |
| `:'<,'>Translate`          | 翻译选中文本                              |
| `:TranslateBackend [name]` | 切换后端（无参数显示当前，支持 Tab 补全） |

## 浮动窗口内快捷键

| 键                     | 功能           |
| ---------------------- | -------------- |
| `q` / `ESC` / `Ctrl-c` | 关闭           |
| `s`                    | 切换到水平分屏 |
| `v`                    | 切换到垂直分屏 |
| `r`                    | 替换原文       |

## 项目结构

```
lua/translate/
├── init.lua              -- 入口：setup、快捷键、命令、翻译调度
├── config.lua            -- 默认配置 + 深度合并 + api_key_env 解析
├── ui.lua                -- 文本获取 + 浮动窗口/分屏/替换
└── backends/
    ├── init.lua          -- 调度器：内置后端 + provider 路由
    ├── utils.lua         -- 共享工具：BOM/trim/JSON/curl
    ├── openai.lua        -- OpenAI 兼容后端
    ├── anthropic.lua     -- Anthropic Messages API 后端
    ├── google.lua        -- Google 翻译公开接口
    └── ollama.lua        -- Ollama 本地模型后端
```
