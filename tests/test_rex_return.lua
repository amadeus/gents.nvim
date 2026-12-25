local test = require("mini.test")
local eq = test.expect.equality
local T = test.new_set()

---@param id string
---@param window string
---@param blocks string[]
---@return gents.rex.View
local function view(id, window, blocks)
  ---@type gents.rex.Block[]
  local panes = {}
  for _, block in ipairs(blocks) do
    panes[#panes + 1] =
      { block_id = block, host_id = "local", creator_name = "com.superlogical.terminal" }
  end
  return {
    session_id = id,
    active_window_id = window,
    windows = {
      { window_id = window, focused_block_id = blocks[1], layers = { { blocks = panes } } },
    },
  }
end

---@return gents.rex.Jump
local function jump()
  return {
    client = "app",
    server = "server",
    host_id = "local",
    editor = "one",
    editor_session = "source",
    editor_window = "main",
    editor_pid = 10,
    block = "agent",
    session = "work",
    window = "tests",
    pid = 30,
  }
end

---@alias gents.test.ReturnAction fun(ctx: gents.rex.ActionContext, args: {jump?: gents.rex.Jump})

---@return {remember: fun(item: gents.rex.Jump), back: fun(client: string), close: fun(block: string), pids: table<string, integer>, actions: table[], current: gents.rex.View}
local function fixture()
  local current = view("work", "tests", { "agent" })
  local editor = view("source", "main", { "one", "two" })
  ---@type table<string, integer>
  local pids = { one = 10, two = 20, agent = 30 }
  ---@type table[]
  local actions = {}
  ---@type gents.test.ReturnAction?
  local run
  ---@type table<string, fun(ctx: gents.rex.ActionContext)>
  local handlers = {}
  local api = {
    ---@param action {name: string, run: gents.test.ReturnAction}
    action = function(action)
      eq(action.name, "gents_nvim_return")
      run = action.run
    end,
    ---@param name string
    ---@param handler fun(ctx: gents.rex.ActionContext)
    on = function(name, handler)
      handlers[name] = handler
    end,
    ---@param name string
    ---@param args table
    ---@return table
    call = function(name, args)
      if name == "server.status" then
        return { instance_id = "server", host_id = "local" }
      elseif name == "session.view" then
        return current
      elseif name == "session.attach" then
        return { view = editor }
      end
      eq(name, "session.focus_block")
      table.insert(actions, { name, args })
      return {}
    end,
    block = {
      ---@param _ string
      ---@param name string
      ---@param args {block_id: string}
      ---@return gents.rex.Terminal
      call = function(_, name, args)
        eq(name, "process")
        return {
          foreground = {
            pid = pids[args.block_id],
            name = args.block_id == "agent" and "codex" or "nvim",
          },
        }
      end,
    },
    client = {
      ---@param action string
      ---@param args table
      queue = function(action, args)
        table.insert(actions, { action, args })
      end,
    },
  }
  local script = assert(loadfile("scripts/gents-rex-return.lua"))
  setfenv(script, setmetatable({ _G = { rex = api } }, { __index = _G }))
  script()
  local invoke = assert(run)
  return {
    actions = actions,
    pids = pids,
    current = current,
    remember = function(item)
      invoke({ block_id = item.editor, session_id = item.editor_session }, { jump = item })
    end,
    back = function(client)
      invoke({ block_id = "agent", session_id = "work", client_id = client }, {})
    end,
    close = function(block)
      handlers.block_closed({ block_id = block })
    end,
  }
end

T["only the last editor for this client and destination can receive a return"] = function()
  local f = fixture()
  f.remember(jump())
  local newer = jump()
  newer.editor, newer.editor_pid = "two", 20
  f.remember(newer)
  test.expect.error(function()
    f.back("other")
  end, "No recent")
  eq(f.actions, {})
  f.back("app")
  eq(f.actions, {
    { "session.focus_block", { session_id = "source", block_id = "two" } },
    { "session.select", { session_id = "source", window_id = "main" } },
  })
  f.close("two")
  test.expect.error(function()
    f.back("app")
  end, "No recent")
end

T["rejects a replaced process at either end or an unfocused Codex pane"] = function()
  local f = fixture()
  f.remember(jump())
  f.pids.one = 11
  test.expect.error(function()
    f.back("app")
  end, "original process")
  f.pids.one, f.pids.agent = 10, 31
  test.expect.error(function()
    f.back("app")
  end, "original process")
  f.pids.agent = 30
  f.current.active_window_id = "other"
  test.expect.error(function()
    f.back("app")
  end, "no longer has focus")
  eq(f.actions, {})
end

T["a return across tabs in one session also displays the editor tab"] = function()
  local f = fixture()
  local item = jump()
  item.editor_session = item.session
  local tab = assert(view("work", "main", { "one" }).windows)[1]
  table.insert(assert(f.current.windows), tab)
  f.remember(item)
  f.back("app")
  eq(f.actions, {
    { "session.focus_block", { session_id = "work", block_id = "one" } },
    { "session.select", { session_id = "work", window_id = "main" } },
  })
end

T["a same-tab return focuses the editor without switching the client"] = function()
  local f = fixture()
  local item = jump()
  item.editor_session, item.editor_window = "work", "tests"
  local windows = assert(f.current.windows)
  table.insert(
    windows[1].layers[1].blocks,
    { block_id = "one", host_id = "local", creator_name = "com.superlogical.terminal" }
  )
  f.remember(item)
  f.back("app")
  eq(f.actions, { { "session.focus_block", { session_id = "work", block_id = "one" } } })
end

return T
