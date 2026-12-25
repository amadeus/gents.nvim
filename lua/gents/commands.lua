local M = {}

---@type gents.CommandName[]
local subcommands =
  { "actions", "close", "focus", "hide", "new", "pick", "rex-title", "send", "toggle" }

local machine_commands = { "actions", "focus", "pick", "send" }

---@param actions_only? boolean Exclude the actions menu from its own choices.
---@return gents.CommandName[]
function M.names(actions_only)
  return vim.list_slice(subcommands, actions_only and 2 or 1)
end

---@param value string
---@return string[]
local function words(value)
  ---@type string[]
  local result = {}
  for word in value:gmatch("%S+") do
    result[#result + 1] = word
  end
  return result
end

---@param candidates string[]
---@param prefix string
---@param offset? integer
---@return string[]
local function matching(candidates, prefix, offset)
  ---@type string[]
  local result = {}
  for _, candidate in ipairs(candidates) do
    if vim.startswith(candidate, prefix) then
      result[#result + 1] = candidate:sub((offset or 0) + 1)
    end
  end
  return result
end

---@param args string[]
---@return integer|string?
local function target_from(args)
  local target = #args > 0 and table.concat(args, " ") or nil
  local id = tonumber(target)
  if id and id == math.floor(id) then
    return math.floor(id)
  end
  return target
end

---@class gents.commands.Options
---@field args string
---@field bang? boolean
---@field range? integer
---@field line1? integer
---@field line2? integer
---@field context? gents.Context Source captured before an actions picker opened.
---@field prepared? gents.PickerItem<gents.Part[]>[]

---@param opts gents.commands.Options
---@return gents.Session?
function M.run(opts)
  local args = words(opts.args)
  local command = table.remove(args, 1) or "pick"
  local gents = require("gents")

  if command == "actions" and #args > 0 then
    command = table.remove(args, 1)
    assert(command ~= "actions", "gents: actions cannot select itself")
  end

  if opts.bang and not vim.list_contains(machine_commands, command) then
    error("gents: Gents! supports only actions, focus, pick and send", 0)
  end

  ---@type { line1: integer, line2: integer }?
  local range
  if opts.range and opts.range > 0 then
    range = { line1 = assert(opts.line1), line2 = assert(opts.line2) }
  end
  if range and command ~= "send" and command ~= "actions" then
    error("gents: only send accepts a range", 0)
  end

  if command == "send" then
    ---@type gents.SendOptions?
    local send_opts = opts.bang and { scope = "machine" } or nil
    ---@type string[]
    local names = {}
    for i, arg in ipairs(args) do
      if arg == "--target" then
        local target = target_from(vim.list_slice(args, i + 1))
        assert(target ~= nil, "gents: --target requires a session id or label")
        send_opts = send_opts or {}
        send_opts.target = target
        break
      elseif arg == "--no-focus" then
        send_opts = send_opts or {}
        send_opts.focus = false
      else
        names[#names + 1] = arg
      end
    end
    ---@type gents.Item[]?
    local items
    if #names > 0 then
      items = {}
      local prompts = require("gents.config").get().prompts
      for _, name in ipairs(names) do
        vim.list_extend(items, prompts[name] or { name })
      end
    end
    if range and not items then
      items = { "selection" }
    end
    if opts.context then
      return require("gents.send").from_context(opts.context, items, send_opts, opts.prepared)
    elseif range then
      return require("gents.send").run(items, send_opts, range)
    end
    return gents.send(items, send_opts)
  end

  if command == "new" then
    ---@type gents.NewOptions
    local launch = {}
    -- Arguments after the tool name belong to the CLI, so flags precede it.
    if args[1] == "--auto-resume" or args[1] == "--no-auto-resume" then
      launch.auto_resume = table.remove(args, 1) == "--auto-resume"
    end
    local name = table.remove(args, 1)
    if #args > 0 then
      launch.args = args
    end
    return gents.new(name, next(launch) ~= nil and launch or nil)
  end

  if command == "rex-title" then
    if #args == 1 and args[1] == "--reset" then
      return gents.rex_title(false)
    end
    return gents.rex_title(target_from(args))
  end

  if command == "hide" and args[1] == "--all" then
    assert(#args == 1, "gents: hide --all cannot be combined with a target")
    return gents.hide(nil, { all = true })
  end

  if command == "pick" or command == "focus" then
    return gents[command](target_from(args), opts.bang and { scope = "machine" } or nil)
  end

  if command == "hide" or command == "close" or command == "toggle" then
    return gents[command](target_from(args))
  end

  if command == "actions" then
    return gents.actions(range, opts.bang and { scope = "machine" } or nil)
  end

  error(
    "gents: unknown command '"
      .. command
      .. "' (expected: "
      .. table.concat(subcommands, ", ")
      .. ")",
    0
  )
end

---@param arglead string
---@param remainder string
---@param command string
---@param machine boolean
---@return string[]
local function complete_target(arglead, remainder, command, machine)
  ---@type string[]
  local candidates = {}
  local sessions = require("gents").sessions()
  if command == "rex-title" then
    ---@param session gents.Session
    ---@return boolean
    sessions = vim.tbl_filter(function(session)
      return session.state ~= "exited"
    end, sessions)
  elseif command == "hide" then
    sessions = vim.tbl_filter(require("gents.window").visible, sessions)
  end
  for _, session in ipairs(sessions) do
    if command ~= "rex-title" or session.label ~= "--reset" then
      candidates[#candidates + 1] = session.label
    end
  end

  -- Neovim replaces only ArgLead, even when the completed label contains spaces.
  local preceding = table.concat(words(remainder:sub(1, #remainder - #arglead)), " ")
  if preceding ~= "" then
    preceding = preceding .. " "
  else
    for _, session in ipairs(sessions) do
      candidates[#candidates + 1] = tostring(session.id)
    end
    if command == "rex-title" then
      candidates[#candidates + 1] = "--reset"
    elseif command == "hide" then
      candidates[#candidates + 1] = "--all"
    elseif command ~= "close" and package.loaded["gents.rex"] then
      vim.list_extend(candidates, require("gents.rex").complete(machine and "machine" or "session"))
    end
  end
  return matching(candidates, preceding .. arglead, #preceding)
end

---@param arglead string
---@param cmdline string
---@param cursorpos integer
---@return string[]
function M.complete(arglead, cmdline, cursorpos)
  local line = cmdline:sub(1, cursorpos)
  local machine = line:find("^%s*%S+!%s") ~= nil
  local names = machine and machine_commands or subcommands
  local args = line:match("^%s*:?%S+%s+(.*)$") or ""
  ---@type string?, string?
  local command, remainder = args:match("^(%S+)%s+(.*)$")
  if not command or not remainder then
    return matching(names, arglead)
  end

  if command == "actions" then
    ---@type string?, string?
    local action, action_args = remainder:match("^(%S+)%s+(.*)$")
    if not action or not action_args then
      return matching(vim.list_slice(names, 2), arglead)
    end
    command, remainder = action, action_args
  end

  if machine and not vim.list_contains(machine_commands, command) then
    return {}
  end
  if command == "new" then
    ---@type string?, string?
    local flag, rest = remainder:match("^(%-%-%S+)%s+(.*)$")
    if flag == "--auto-resume" or flag == "--no-auto-resume" then
      remainder = assert(rest)
    end
    if remainder:find("%s") then
      return {}
    end
    local tools = require("gents.tools")
    local candidates = tools.names(require("gents.config").get().tools)
    if not flag then
      vim.list_extend(candidates, { "--auto-resume", "--no-auto-resume" })
    end
    return matching(candidates, arglead)
  end

  if command == "send" then
    -- Only the first --target separates providers from the full session label.
    local target = (" " .. remainder):match("%s%-%-target%s+(.*)$")
    if target then
      return complete_target(arglead, target, command, machine)
    end
    local names = require("gents.providers").names()
    for name in pairs(require("gents.config").get().prompts) do
      if not vim.list_contains(names, name) then
        names[#names + 1] = name
      end
    end
    for _, option in ipairs({ "--no-focus", "--target" }) do
      if not vim.list_contains(names, option) then
        names[#names + 1] = option
      end
    end
    table.sort(names)
    return matching(names, arglead)
  end

  if
    command == "hide"
    or command == "rex-title"
    or command == "close"
    or command == "pick"
    or command == "focus"
    or command == "toggle"
  then
    if command == "hide" and remainder:match("^%s*%-%-all%s") then
      return {}
    end
    return complete_target(arglead, remainder, command, machine)
  end

  return {}
end

return M
