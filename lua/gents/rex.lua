local M = {}

---@class gents.rex.Request
---@field pid integer
---@field tui_pid? integer
---@field machine boolean
---@field target? gents.RexPane
---@field text? string
---@field submit? boolean
---@field focus? boolean

---@class gents.rex.Snapshot
---@field panes gents.RexPane[]
---@field session_id? string
---@field server? string
---@field partial? boolean
---@field error? string

---@class gents.rex.Response: gents.rex.Snapshot
---@field ok? boolean
---@field warning? string
---@field sent? boolean
---@field changed_cwd? boolean
---@field cwd? string

---@param opts? gents.ScopeOptions
---@return gents.Scope
function M.scope(opts)
  local scope = opts and opts.scope
  assert(
    scope == nil or scope == "session" or scope == "machine",
    'gents: scope must be "session" or "machine"'
  )
  return scope or "session"
end

---@return boolean
function M.available()
  local config = require("gents.config").get()
  return not config.disable_rex_sessions
    and config.tools.codex ~= nil
    and config.tools.codex.enabled ~= false
    and require("gents.rex_pane_title").available()
end

-- The built-in TUI can be the foreground process while Lua runs in its
-- child. Verify the parent through the editor's own stdio UI channel.
---@return integer?
local function tui_pid()
  for _, ui in ipairs(vim.api.nvim_list_uis()) do
    ---@type {stream?: string, client?: {name?: string, attributes?: {pid?: integer}}}
    local channel = vim.api.nvim_get_chan_info(ui.chan)
    local client = channel.client
    if channel.stream == "stdio" and client and client.name == "nvim-tui" then
      local pid = client.attributes and client.attributes.pid
      if pid and pid == vim.uv.os_getppid() then
        return pid
      end
    end
  end
end

---@param request gents.rex.Request
---@param done fun(response?: gents.rex.Response)
local function run(request, done)
  local block = vim.env.REX_BLOCK
  local script = vim.api.nvim_get_runtime_file("scripts/gents-rex.lua", false)[1]
  if not block or not script then
    done()
    return
  end
  -- Never pass a prompt through argv, or include CLI output in an error.
  local cmd =
    { "rex", "--autostart=false", "do", "-s", block, "-b", block, "--json", "--args", "-", script }
  request.tui_pid = tui_pid()
  local opts = { stdin = vim.json.encode(request), timeout = request.target and 3000 or 1500 }
  local started = pcall(
    vim.system,
    cmd,
    opts,
    vim.schedule_wrap(function(result)
      if result.code == 0 and result.signal == 0 and result.stdout then
        local ok, data = pcall(vim.json.decode, result.stdout, { luanil = { object = true } })
        if ok and type(data) == "table" then
          return done(data)
        end
      end
      done()
    end)
  )
  if not started then
    done()
  end
end

---@param text string
---@return string
function M.clean(text)
  return vim.trim((text:gsub("%c", " "):gsub("\194[\128-\159]", " ")))
end

---@type string[]
local recent = {}

---@param pane gents.RexPane
---@return string
local function identity(pane)
  return pane.server .. ":" .. pane.id .. ":" .. pane.pid
end

---@param key string
---@return integer?
local function rank(key)
  for index, id in ipairs(recent) do
    if key == id then
      return index
    end
  end
end

---Validate the fields used for display and ordering at the CLI boundary.
---@param pane gents.RexPane
---@param session string
---@return boolean
local function valid_pane(pane, session)
  if type(pane) ~= "table" then
    return false
  end
  local group = pane.session_id ~= session and 4 or pane.window_id == pane.origin_window and 2 or 3
  return pane.group == group
    and type(pane.block_id) == "string"
    and type(pane.host_id) == "string"
    and type(pane.session_id) == "string"
    and type(pane.window_id) == "string"
    and type(pane.origin_window) == "string"
    and type(pane.pid) == "number"
    and pane.pid > 0
    and pane.pid % 1 == 0
    and type(pane.label or "") == "string"
    and type(pane.tab or "") == "string"
    and type(pane.workspace or "") == "string"
    and (pane.cwd == nil or type(pane.cwd) == "string")
    and (pane.title == nil or type(pane.title) == "string")
    and (pane.status == nil or type(pane.status) == "table")
end

---@param response? gents.rex.Response
---@param block string
---@param scope gents.Scope
---@return gents.rex.Snapshot
local function snapshot(response, block, scope)
  if response and type(response.error) == "string" and response.error ~= "" then
    return { panes = {}, partial = true, error = M.clean(response.error) }
  end
  if
    not response
    or type(response.server) ~= "string"
    or type(response.session_id) ~= "string"
    or type(response.panes) ~= "table"
    or next(response.panes) ~= nil and not vim.islist(response.panes)
  then
    return { panes = {}, partial = true }
  end
  local panes = response.panes
  ---@type table<string, integer>
  local order = {}
  for i, pane in ipairs(panes) do
    if
      not valid_pane(pane, response.session_id)
      or pane.block_id == block
      or pane.origin ~= block
      or pane.origin_session ~= response.session_id
      or pane.server ~= response.server
      or pane.id ~= "rex:" .. pane.block_id
      or order[pane.id] ~= nil
      or scope == "session" and pane.session_id ~= response.session_id
    then
      return { panes = {}, partial = true }
    end
    pane.label = M.clean(pane.label or "")
    pane.workspace = M.clean(pane.workspace or "")
    pane.tab = M.clean(pane.tab or "")
    if pane.title then
      pane.title = require("gents.titles").codex(M.clean(pane.title))
      if pane.title == "" then
        pane.title = nil
      end
    end
    order[pane.id] = rank(identity(pane)) or (#recent + i)
  end
  table.sort(panes, function(a, b)
    if a.group ~= b.group then
      return a.group < b.group
    end
    return order[a.id] < order[b.id]
  end)
  return response
end

---@class gents.rex.Scan
---@field config gents.Config
---@field block string
---@field callbacks (fun(result: gents.rex.Snapshot))[]

---@type table<gents.Scope, gents.rex.Scan>
local pending = {}
---@type table<gents.Scope, string[]>
local ids = {}
---@type string?, gents.Config?
local last_block, last_config

---Completion is local to the last scan of the requested scope. Using an ID
---always performs a fresh lookup, even if it came from completion.
---@param scope gents.Scope
---@return string[]
function M.complete(scope)
  if
    last_config == require("gents.config").get()
    and last_block == vim.env.REX_BLOCK
    and M.available()
  then
    return ids[scope] or {}
  end
  return {}
end

---@param scope gents.Scope
---@param done fun(result: gents.rex.Snapshot)
function M.list(scope, done)
  if not M.available() then
    done({ panes = {} })
    return
  end
  local config = require("gents.config").get()
  local block = assert(vim.env.REX_BLOCK)
  local scan = pending[scope]
  if scan and scan.config == config and scan.block == block then
    table.insert(scan.callbacks, done)
    return
  end
  if last_config ~= config or last_block ~= block then
    ids = {}
    last_config, last_block = config, block
  end
  scan = { config = config, block = block, callbacks = { done } }
  pending[scope] = scan
  run({ pid = vim.fn.getpid(), machine = scope == "machine" }, function(response)
    if pending[scope] ~= scan then
      return
    end
    pending[scope] = nil
    if
      config ~= require("gents.config").get()
      or block ~= vim.env.REX_BLOCK
      or not M.available()
    then
      return
    end
    local result = snapshot(response, block, scope)
    ids[scope] = {}
    for i, pane in ipairs(result.panes) do
      ids[scope][i] = pane.id
    end
    for _, callback in ipairs(scan.callbacks) do
      callback(vim.deepcopy(result))
    end
  end)
end

---@class gents.rex.Operation
---@field request gents.rex.Request
---@field render? fun(cwd?: string): string
---@field config gents.Config

---@type table<string, gents.rex.Operation[]>
local queues = {}

---@param key string
---@param retry? boolean
local function advance(key, retry)
  local queue = queues[key]
  local operation = queue[1]
  if not operation then
    queues[key] = nil
    return
  end
  local request = operation.request
  local pane = assert(request.target)
  local function finish()
    table.remove(queue, 1)
    advance(key)
  end
  if
    not M.available()
    or pane.origin ~= vim.env.REX_BLOCK
    or operation.config ~= require("gents.config").get()
  then
    vim.notify("gents.nvim: Rex destination no longer available", vim.log.levels.WARN)
    finish()
    return
  end
  if operation.render then
    local ok, text = pcall(operation.render, pane.cwd)
    if not ok then
      vim.notify("gents.nvim: could not render context for Codex", vim.log.levels.ERROR)
      finish()
      return
    end
    request.text = text
  end
  run(request, function(result)
    if result and result.ok then
      if request.focus then
        local index = rank(key)
        if index then
          table.remove(recent, index)
        end
        table.insert(recent, 1, key)
        recent[65] = nil
      end
    elseif result and result.warning then
      local prefix = result.sent and "Paste queued. " or ""
      vim.notify("gents.nvim: " .. prefix .. result.warning, vim.log.levels.WARN)
    elseif result and result.changed_cwd and not retry then
      -- Rex has explicitly declined the write. Only this case is retryable.
      pane.cwd = result.cwd
      return advance(key, true)
    else
      local reason = result and result.error
        or (
          request.text and "Delivery unknown. Check the pane before resending" or "Rex focus failed"
        )
      if result and result.changed_cwd then
        reason = "Codex changed directories again. Nothing sent"
      elseif result and result.sent then
        reason = "Paste queued, but focus failed. " .. reason
      end
      vim.notify("gents.nvim: " .. reason, vim.log.levels.WARN)
    end
    finish()
  end)
end

---@param pane gents.RexPane
---@param scope gents.Scope
---@param render? fun(cwd?: string): string
---@param opts? gents.SendOptions
function M.dispatch(pane, scope, render, opts)
  local key = identity(pane)
  local queue = queues[key] or {}
  queues[key] = queue
  queue[#queue + 1] = {
    config = require("gents.config").get(),
    render = render,
    request = {
      pid = vim.fn.getpid(),
      machine = scope == "machine",
      target = vim.deepcopy(pane),
      focus = not opts or opts.focus ~= false,
      submit = opts and opts.submit == true,
    },
  }
  if #queue == 1 then
    advance(key)
  end
end

return M
