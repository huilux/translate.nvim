--============================================================================
-- translate.nvim - backends/init.lua
-- 职责: 后端调度器，根据用户配置的 backend 字段选择合适的翻译后端
--============================================================================

--[[
  调度器模式（Strategy Pattern）:
  所有后端模块都实现相同的接口 translate(opts)，
  调度器只需要根据配置名字查表，调用对应的后端即可。

  好处:
  1. 添加新后端非常简单 — 只需写一个新文件 + 在 backends 表中加一行
  2. 后端之间的差异完全封装在各自的模块里
  3. 错误处理可以统一写在调度器层
--]]

local M = {}

-- --------------------------------------------------------------------------
-- 第1步: 加载所有后端模块
-- --------------------------------------------------------------------------
--[[
  require() 是 Lua 的模块加载函数
  - 参数是模块路径，用 . 分隔
  - Lua 会在 package.path 中找对应的 .lua 文件
  - 例如 require("translate.backends.openai")
    会找到 lua/translate/backends/openai.lua

  require 的特点:
  - 每个模块只会加载一次（有缓存）
  - 再次 require 同一个路径会直接返回缓存结果
  - 这保证了单例模式
--]]
local backends = {
  openai = require("translate.backends.openai"),
  anthropic = require("translate.backends.anthropic"),
  google = require("translate.backends.google"),
  ollama = require("translate.backends.ollama"),
}

-- --------------------------------------------------------------------------
-- M.translate(config, text)
-- 根据 config.backend 选择后端并执行翻译
-- --------------------------------------------------------------------------
--[[
  参数:
    config  - 用户完整配置（setup() 的返回值），包含所有后端的具体配置
    text    - 要翻译的文本

  返回值:
    { ok = true, result = "翻译结果" }
    { ok = false, error = "错误描述" }

  设计考量:
  - 为什么不在调度器层做 try-catch？
    因为每个后端的错误格式可能不同，让各后端自己封装

  - 如果用户配置了一个不存在的后端？
    调度器会返回友好的错误信息
--]]
function M.translate(config, text)
  -- 获取用户选择的后端名称
  local backend_name = config.backend

  -- 查找对应的后端模块
  local backend = backends[backend_name]
  -- Lua table 用 [] 访问键值，backends["openai"] 等同于 backends.openai

  -- 如果用户配了一个不存在的后端名称
  if not backend then
    -- 列出所有可用的后端名
    local available = {}
    for name, _ in pairs(backends) do
      -- pairs() 遍历 table 的所有键值对
      -- name 是键（后端名），_ 是我们不关心的值
      table.insert(available, name)
      -- table.insert(t, v) 往数组末尾添加元素
    end
    return {
      ok = false,
      error = "未知后端: " .. backend_name .. "\n可用后端: " .. table.concat(available, ", "),
    }
  end

  -- 调用选中后端的 translate 函数
  -- 传入该后端的具体配置 config[backend_name]
  -- 例如用户选了 openai，就传 config.openai
  local result = backend.translate({
    text = text,
    target = config.target_lang,
    config = config[backend_name],
  })

  return result
end

-- --------------------------------------------------------------------------
-- M.get_available_backends()
-- 返回所有可用的后端名称列表（供其他模块使用，例如 config 校验）
-- --------------------------------------------------------------------------
function M.get_available_backends()
  local names = {}
  for name, _ in pairs(backends) do
    table.insert(names, name)
  end
  return names
end

return M
