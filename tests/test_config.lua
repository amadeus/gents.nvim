local test = require("mini.test")
local expect = test.expect.equality
local config = require("gents.config")
local tools = require("gents.tools")
local T = test.new_set({ hooks = {
  post_case = function()
    config.setup()
  end,
} })

local builtin_names = {
  "aider",
  "amp",
  "claude",
  "codex",
  "copilot",
  "crush",
  "cursor-agent",
  "gemini",
  "grok",
  "omp",
  "opencode",
  "pi",
  "q",
  "qwen",
}

local default_icons = {
  visible = "●",
  hidden = "○",
  rex_same_tab = "◫",
  rex_other_tab = "▤",
  rex_other_session = "▦",
  idle = "·",
  working = "⋯",
  blocked = "!",
  question = "?",
  permission = "#",
  auth = "@",
  done = "✓",
  error = "×",
}

---@param overrides table<string, string>
---@return table<string, string>
local function icons_with(overrides)
  return vim.tbl_extend("force", default_icons, overrides)
end

T["defaults work without setup"] = function()
  ---@type { get: fun(): gents.Config }
  local fresh = dofile("lua/gents/config.lua")
  local result = fresh.get()
  expect(result.layout, "botright vsplit")
  expect(result.float, { width = 0.8, height = 0.8, border = "rounded" })
  expect(result.picker, nil)
  expect(result.picker_help, true)
  expect(result.icons, default_icons)
  expect(result.on_exit, "keep")
  expect(result.buflisted, false)
  expect(result.insert_on_focus, false)
  expect(result.extend_gf, false)
  expect(result.terminal_status, false)
  expect(result.rex_pane_title, false)
  expect(result.disable_rex_sessions, false)
  expect(result.prompts, {})
  expect(result.keys, {})
  expect(tools.names(result.tools), builtin_names)
  expect(fresh.get(), result)
end

T["insert on focus accepts booleans and resets to its default"] = function()
  expect(config.setup({ insert_on_focus = true }).insert_on_focus, true)
  expect(config.get().insert_on_focus, true)
  expect(config.setup({ insert_on_focus = false }).insert_on_focus, false)
  config.setup({ insert_on_focus = true })
  expect(config.setup().insert_on_focus, false)
end

T["built-in tools have names, commands, and install URLs"] = function()
  local result = config.setup()
  for name, tool in pairs(result.tools) do
    expect(tool.name, name)
    expect(tool.cmd[1], name)
    expect(type(tool.url), "string")
    expect(assert(tool.url):match("^https://") ~= nil, true)
  end
  expect(result.tools.copilot.cmd, { "copilot", "--banner" })
  expect(result.tools.codex.cmd, { "codex" })
  expect(result.tools.opencode.env, nil)
  expect(result.tools.opencode.cmd, { "opencode" })
  expect(type(result.tools.opencode.title), "function")
  expect(result.tools.omp.cmd, { "omp" })
  expect(type(result.tools.omp.title), "function")
end

T["title parsers can be customized or disabled without changing commands"] = function()
  ---@param title string
  ---@return string?
  local function parse(title)
    return title:match("^Conversation: (.+)$")
  end
  local result = config.setup({
    tools = { claude = { title = false }, custom = { cmd = { "custom" }, title = parse } },
  })
  expect(result.tools.claude.title, false)
  expect(result.tools.claude.cmd, { "claude" })
  expect(result.tools.custom.title, parse)
  expect(type(config.setup().tools.claude.title), "function")
end

T["tool overrides replace individual fields and remove names"] = function()
  local result = config.setup({
    float = { border = "single" },
    tools = {
      grok = false,
      copilot = { cmd = { "my-copilot" } },
      opencode = { env = { CUSTOM = "1" } },
      amp = { env = {} },
      custom = { cmd = { "custom", "--tui", "" }, env = { UNSET = false } },
    },
  })
  expect(result.float, { width = 0.8, height = 0.8, border = "single" })
  expect(result.tools.grok, nil)
  expect(result.tools.copilot.cmd, { "my-copilot" })
  expect(result.tools.copilot.url, tools.defaults.copilot.url)
  expect(result.tools.opencode.env, { CUSTOM = "1" })
  expect(result.tools.opencode.cmd, { "opencode" })
  expect(result.tools.amp.env, {})
  expect(result.tools.custom, {
    name = "custom",
    cmd = { "custom", "--tui", "" },
    env = { UNSET = false },
  })
end

T["resume callbacks can be inherited, replaced, disabled, or added"] = function()
  ---@type gents.ResumeArgs
  local resume = function(id)
    return { "restore", id }
  end
  local result = config.setup({
    tools = {
      codex = { cmd = { "wrapper" } },
      claude = { resume = false },
      opencode = { resume = resume },
      custom = { cmd = { "custom" }, resume = resume },
    },
  })
  expect(result.tools.codex.resume, tools.defaults.codex.resume)
  expect(result.tools.codex.cmd, { "wrapper" })
  expect(result.tools.claude.resume, false)
  expect(result.tools.opencode.resume, resume)
  expect(result.tools.custom.resume, resume)
  expect(config.setup().tools.claude.resume, tools.defaults.claude.resume)
end

T["setup resets defaults and does not retain caller tables"] = function()
  local opts = {
    buflisted = true,
    tools = { claude = { cmd = { "custom-claude" } }, grok = false },
  }
  local original = vim.deepcopy(opts)
  local result = config.setup(opts)
  expect(result.buflisted, true)
  expect(opts, original)
  opts.tools.claude.cmd[1] = "changed-by-caller"
  expect(result.tools.claude.cmd, { "custom-claude" })
  result.tools.claude.cmd[1] = "changed-config"
  expect(tools.defaults.claude.cmd, { "claude" })
  result = config.setup()
  expect(result.buflisted, false)
  expect(result.tools.claude.cmd, { "claude" })
  expect(result.tools.grok.name, "grok")
end

T["icon overrides merge independently without retaining caller tables"] = function()
  local opts = { icons = { visible = "v" } }
  local original = vim.deepcopy(opts)
  local result = config.setup(opts)
  expect(result.icons, icons_with({ visible = "v" }))
  expect(opts, original)
  opts.icons.visible = "changed-by-caller"
  expect(result.icons.visible, "v")
  result.icons.hidden = "changed-config"
  expect(config.setup({ icons = { hidden = "h" } }).icons, icons_with({ hidden = "h" }))
  expect(
    config.setup({ icons = { visible = "v", done = "+", auth = "@" } }).icons,
    icons_with({ visible = "v", done = "+", auth = "@" })
  )
  expect(config.setup().icons, default_icons)
end

T["icons accept emoji and multiple characters without a width restriction"] = function()
  local icons = { visible = "👀", hidden = "[hidden]", working = "⏳", error = "ERR" }
  expect(config.setup({ icons = icons }).icons, icons_with(icons))
end

T["names sort built-in and custom tools together"] = function()
  local result = config.setup({
    tools = {
      claude = false,
      zebra = { cmd = { "zebra" } },
      alpha = { cmd = { "alpha" } },
      grok = { enabled = false },
    },
  })
  expect(tools.names(result.tools), {
    "aider",
    "alpha",
    "amp",
    "codex",
    "copilot",
    "crush",
    "cursor-agent",
    "gemini",
    "grok",
    "omp",
    "opencode",
    "pi",
    "q",
    "qwen",
    "zebra",
  })
  expect(result.tools.grok.enabled, false)
end

T["setup accepts each layout type"] = function()
  for _, layout in ipairs({
    "float",
    { width = 20 },
    function()
      return 1
    end,
  }) do
    expect(config.setup({ layout = layout }).layout, layout)
  end
end

T["setup accepts the built-in and custom picker"] = function()
  expect(config.setup({ picker = "snacks" }).picker, "snacks")
  expect(config.setup({ picker = "mini" }).picker, "mini")
  expect(config.setup({ picker = "telescope" }).picker, "telescope")
  expect(config.setup({ picker = "fzf-lua" }).picker, "fzf-lua")
  local adapter = function() end
  expect(config.setup({ picker = adapter }).picker, adapter)
  expect(config.setup({ picker = "snacks", picker_help = false }).picker_help, false)
  expect(config.setup().picker_help, true)
end

T["invalid configuration fails before replacing current config"] = function()
  local valid = config.setup({ layout = "split" })
  local invalid = {
    { { layout = false }, "layout must be" },
    { { layout = 1 }, "layout must be" },
    { { on_exit = "discard" }, "on_exit must be" },
    { { buflisted = "true" }, "buflisted must be a boolean" },
    { { buflisted = 1 }, "buflisted must be a boolean" },
    { { extend_gf = "true" }, "extend_gf must be a boolean" },
    { { extend_gf = 1 }, "extend_gf must be a boolean" },
    { { terminal_status = "true" }, "terminal_status must be a boolean" },
    { { rex_pane_title = 1 }, "rex_pane_title must be a boolean" },
    { { disable_rex_sessions = 1 }, "disable_rex_sessions must be a boolean" },
    { { terminal_status = 1 }, "terminal_status must be a boolean" },
    { { insert_on_focus = "true" }, "insert_on_focus must be a boolean" },
    { { insert_on_focus = 1 }, "insert_on_focus must be a boolean" },
    { { insert_on_focus = {} }, "insert_on_focus must be a boolean" },
    { { picker = false }, "picker must be" },
    { { picker = "unknown" }, "picker must be" },
    { { picker = {} }, "picker must be" },
    { { picker_help = "false" }, "picker_help must be a boolean" },
    { { picker_help = {} }, "picker_help must be a boolean" },
    { { icons = false }, "icons must be" },
    { { icons = "icons" }, "icons must be" },
    { { icons = { visible = false } }, "icons.visible must be" },
    { { icons = { hidden = 1 } }, "icons.hidden must be" },
    { { icons = { visible = "" } }, "icons.visible must be" },
    { { icons = { hidden = "v h" } }, "icons.hidden must be" },
    { { icons = { visible = "v\t" } }, "icons.visible must be" },
    { { icons = { hidden = "h\n" } }, "icons.hidden must be" },
    { { icons = { visible = "\27[31mv" } }, "icons.visible must be" },
    { { icons = { hidden = "h\0" } }, "icons.hidden must be" },
    { { icons = { rex_same_tab = "" } }, "icons.rex_same_tab must be" },
    { { icons = { rex_other_tab = "a b" } }, "icons.rex_other_tab must be" },
    { { icons = { rex_other_session = false } }, "icons.rex_other_session must be" },
    { { icons = { idle = "" } }, "icons.idle must be" },
    { { icons = { working = "a b" } }, "icons.working must be" },
    { { icons = { question = false } }, "icons.question must be" },
    { { icons = { permission = 1 } }, "icons.permission must be" },
    { { icons = { auth = "\t" } }, "icons.auth must be" },
    { { icons = { error = "x\n" } }, "icons.error must be" },
    { { prompts = false }, "prompts must be" },
    { { prompts = { [1] = { "file" } } }, "prompt names must be" },
    { { prompts = { ["two words"] = { "file" } } }, "prompt names must be" },
    { { prompts = { empty = {} } }, "prompts.empty must be" },
    { { tools = { claude = { location = true } } }, "tools.claude.location must be" },
    { { tools = { claude = { title = true } } }, "tools.claude.title must be" },
    { { tools = { claude = { title = "title" } } }, "tools.claude.title must be" },
    { { tools = { claude = { resume = true } } }, "tools.claude.resume must be" },
    { { tools = { claude = { resume = "resume" } } }, "tools.claude.resume must be" },
    { { tools = { claude = { cmd = {} } } }, "tools.claude.cmd must be" },
    { { tools = { claude = { cmd = { "" } } } }, "tools.claude.cmd must be" },
    { { tools = { claude = { cmd = "claude" } } }, "tools.claude.cmd must be" },
    { { tools = { claude = { cmd = { "claude", false } } } }, "tools.claude.cmd must be" },
    {
      { tools = { claude = { cmd = { [1] = "claude", [3] = "arg" } } } },
      "tools.claude.cmd must be",
    },
    { { tools = { custom = {} } }, "tools.custom.cmd must be" },
    { { tools = { custom = true } }, "tools.custom must be" },
  }
  for _, case in ipairs(invalid) do
    local ok, err = pcall(config.setup, case[1])
    expect(ok, false)
    assert(type(err) == "string", "Expected a validation error message")
    expect(err:find(case[2], 1, true) ~= nil, true)
    expect(config.get(), valid)
  end
end

return T
