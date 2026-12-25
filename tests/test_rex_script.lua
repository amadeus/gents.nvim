local test = require("mini.test")
local eq = test.expect.equality
local T = test.new_set()
local terminal = "com.superlogical.terminal"

---@param id string
---@return gents.rex.Block
local function block(id)
  return { block_id = id, host_id = "local", creator_name = terminal }
end

---@param id string
---@param focused string
---@return gents.rex.Window
local function window(id, focused)
  return { window_id = id, focused_block_id = focused, layers = { { blocks = { block(focused) } } } }
end

---@class gents.test.Rex
---@field origin gents.rex.View
---@field editor gents.rex.Block
---@field tab gents.rex.Window
---@field other gents.rex.Window
---@field foreground gents.rex.Process
---@field root gents.rex.Record
---@field records gents.rex.Record[]
---@field bracketed boolean
---@field fail? string
---@field calls string[]
---@field inputs table[]
---@field jumps table[]
---@field selections table[]
---@field on_select? fun()
---@field run fun(params?: table): gents.rex.Response

---Run the packaged script against a fake Rex API, without touching a server.
---@return gents.test.Rex
local function fixture()
  local tab = window("tab", "editor")
  local editor = tab.layers[1].blocks[1]
  editor.owner = "client:one"
  local remote, gone, other = block("remote"), block("gone"), block("other")
  remote.host_id, gone.availability, other.creator_name = "elsewhere", {}, "web"
  tab.layers[2] = { blocks = { remote, gone, other, block("shell"), block("local") } }
  local next_tab = window("tab2", "second")
  local away = window("away", "external")
  ---@type table<string, gents.rex.View>
  local views = {
    here = { session_id = "here", active_window_id = "tab", windows = { tab, next_tab } },
    there = { session_id = "there", active_window_id = "away", windows = { away } },
  }
  ---@type gents.rex.Process
  local owner = { pid = 42, name = "codex" }
  ---@type gents.rex.Record
  local root = { owner = owner, effective_app = "Codex", state = "working", updated_at = "1" }
  ---@type gents.test.Rex
  local f
  ---@param name string
  ---@param args {session_id: string, block_id: string, client_id: string, args: table}
  ---@return table?
  local function call(name, args)
    table.insert(f.calls, name)
    if name == f.fail then
      return nil
    end
    if name == "server.status" then
      return { instance_id = "instance", host_id = "local" }
    elseif name == "session.view" then
      return views[args.session_id]
    elseif name == "session.list" then
      return { sessions = { views.here, views.there } }
    elseif name == "session.attach" then
      eq(args.session_id, "there")
      return { view = views.there }
    elseif name == "session.focus_block" then
      local view = views[args.session_id]
      view.active_window_id = args.block_id == "second" and "tab2"
        or args.session_id == "there" and "away"
        or "tab"
      if view.active_window_id == "tab" then
        tab.focused_block_id = args.block_id
      elseif view.active_window_id == "tab2" then
        next_tab.focused_block_id = args.block_id
      end
      return {}
    elseif name == "client.inspect" then
      eq(args.client_id, "client:one")
      return {
        client = { connection_state = "connected", info = { kind = "app" } },
        actions = { { name = "session.select" } },
      }
    elseif name == "client.perform" then
      table.insert(f.selections, args)
      if f.on_select then
        f.on_select()
      end
      if f.fail == "refused" then
        return nil
      end
      return { performed_by = args.client_id }
    elseif name == terminal .. ".input" then
      table.insert(f.inputs, args)
      return { bytes_written = 42 }
    end
    error(name)
  end
  ---@param creator string
  ---@param name string
  ---@param ids {session_id: string, block_id: string}
  ---@return table?
  local function read(creator, name, ids)
    eq(creator, terminal)
    local id = ids.block_id
    eq(ids.session_id, id == "external" and "there" or "here")
    assert(not vim.list_contains({ "remote", "gone", "other" }, id))
    table.insert(f.calls, name .. ":" .. id)
    if name .. ":" .. id == f.fail then
      return nil
    elseif name == "process" then
      if id == "editor" then
        return { foreground = { name = "nvim", pid = 7 } }
      elseif id == "shell" then
        return { foreground = { name = "codex-wrapper", pid = 8 } }
      end
      return { foreground = f.foreground }
    elseif name == "size" then
      local stamp = f.fail == "display" and "0" or tostring(#f.selections)
      return {
        desired = {
          { client_id = "client:two", updated_at = tostring(#f.selections) },
          { client_id = "client:one", updated_at = stamp },
        },
      }
    elseif name == "title" then
      return {
        title = "Conversation",
        owner = id == "second" and { name = "codex", pid = 9 } or owner,
      }
    elseif name == "program_status" then
      return { records = f.records }
    elseif name == "modes" then
      return { modes = { { name = "bracketed_paste", set = f.bracketed } } }
    end
    error(name)
  end
  ---@param params? table
  ---@return gents.rex.Response
  local function run(params)
    local api = {
      args = vim.tbl_extend("force", { pid = 7 }, params or {}),
      session_id = "here",
      block_id = "editor",
      call = call,
      block = { call = read },
      sleep = function() end,
      invoke = function(name, data)
        eq(name, "gents_nvim_return")
        table.insert(f.jumps, data.jump)
      end,
    }
    local script = assert(loadfile("scripts/gents-rex.lua"))
    setfenv(script, setmetatable({ _G = { rex = api } }, { __index = _G }))
    return script()
  end
  f = {
    run = run,
    origin = views.here,
    tab = tab,
    other = next_tab,
    editor = editor,
    bracketed = true,
    foreground = { pid = 42, name = "codex", cwd = "/app" },
    root = root,
    records = { root },
    calls = {},
    inputs = {},
    jumps = {},
    selections = {},
  }
  return f
end

T["only local foreground Codex panes qualify, including floating layers"] = function()
  local f = fixture()
  local result = f.run()
  eq(result.partial, false)
  eq(#result.panes, 2)
  local first, second = result.panes[1], result.panes[2]
  eq(
    { first.id, first.group, first.title, first.client },
    { "rex:local", 2, "Conversation", "client:one" }
  )
  eq(first.status, { state = "working" })
  eq({ second.id, second.group }, { "rex:second", 3 })
  eq(second.title, nil)
  eq(vim.list_contains(f.calls, "session.list"), false)
  eq(vim.list_contains(f.calls, "title:shell"), false)
  f.foreground.name = "nvim"
  eq(f.run().panes, {})
  assert(f.run({ pid = 99 }).error)
end

T["use the verified foreground PID when the Neovim TUI hosts a separate editor"] = function()
  local f = fixture()
  local target = f.run({ pid = 8, tui_pid = 7 }).panes[1]
  local denied = f.run({ pid = 8, tui_pid = 9, target = target, focus = true })
  eq(denied.error, "Rex reports a different foreground process in this Neovim pane")
  eq(f.jumps, {})
  eq(f.run({ pid = 8, tui_pid = 7, target = target, focus = true }).ok, true)
  eq(f.jumps[1].editor_pid, 7)
end

T["a missing foreground process cannot match an absent TUI"] = function()
  local f = fixture()
  f.fail = "process:editor"
  eq(f.run().error, "Rex could not verify this Neovim pane")
end

T["machine scope explicitly attaches other sessions and reports incomplete scans"] = function()
  local f = fixture()
  local target = f.run({ machine = true }).panes[3]
  eq({ target.id, target.group }, { "rex:external", 4 })
  eq(vim.list_contains(f.calls, "session.attach"), true)
  assert(f.run({ target = target, text = "test" }).error)
  eq(f.inputs, {})
  for _, failure in ipairs({ "session.list", "session.attach", "process:second" }) do
    f.fail = failure
    eq(f.run({ machine = true }).partial, true)
  end
end

T["input requires a matching root, bracketed paste and no blocked child"] = function()
  local f = fixture()
  local request = { target = f.run().panes[1], text = "test\n" }
  f.bracketed = false
  assert(f.run(request).error)
  f.bracketed = true
  f.records = {}
  assert(f.run(request).error)
  f.records = {
    f.root,
    { id = "child", state = "blocked", kind = "auth", updated_at = "2", owner = f.root.owner },
  }
  eq(f.run().panes[1].status, { state = "blocked", kind = "auth" })
  assert(f.run(request).error)
  eq(f.inputs, {})
  eq(f.run({ target = request.target, focus = true }).ok, true)
end

T["rejects replacement, movement, a stale owner and a lost origin"] = function()
  local f = fixture()
  local request = { target = f.run().panes[2], text = "test", focus = true }
  f.foreground.pid = 77
  assert(f.run(request).error)
  f.foreground.pid = 42
  f.foreground.cwd = "/elsewhere"
  eq(f.run(request), { changed_cwd = true, cwd = "/elsewhere" })
  f.foreground.cwd = "/app"
  f.other.window_id = "different"
  assert(f.run(request).error)
  f.other.window_id = "tab2"
  f.editor.owner = "client:two"
  assert(f.run(request).error)
  f.editor.owner = "client:one"
  f.tab.focused_block_id = "local"
  assert(f.run(request).error)
  eq(f.inputs, {})
end

T["no-focus bypasses client control and submits only when requested"] = function()
  local f = fixture()
  local request = {
    machine = true,
    target = f.run({ machine = true }).panes[3],
    text = "hello\n",
    focus = true,
    submit = false,
  }
  f.fail = "client.inspect"
  assert(f.run(request).error)
  eq(f.inputs, {})
  request.focus = false
  eq(f.run(request).ok, true)
  eq(
    f.inputs[1],
    { session_id = "there", block_id = "external", args = { parts = { { paste = "hello\n" } } } }
  )
  request.submit = true
  eq(f.run(request).ok, true)
  eq(f.inputs[2].args.parts, { { paste = "hello\n" }, { key = "enter" } })
  eq(vim.list_contains(f.calls, "session.focus_block"), false)
  eq(f.selections, {})
  eq(f.jumps, {})
end

T["a cross-tab jump selects the exact window with the requested pane already focused"] = function()
  local f = fixture()
  local target = f.run().panes[2]
  table.insert(f.other.layers[1].blocks, block("alternate"))
  f.other.focused_block_id = "alternate"
  ---@type string?
  local displayed
  f.on_select = function()
    displayed = f.other.focused_block_id
  end
  eq(f.run({ target = target, focus = true }).ok, true)
  eq(displayed, "second")
  eq(f.selections, {
    {
      action = "session.select",
      session_id = "here",
      block_id = "second",
      args = { session_id = "here", window_id = "tab2" },
      timeout_ms = 1500,
      client_id = "client:one",
    },
  })
  eq(f.origin.active_window_id, "tab2")
  eq(f.jumps[1].editor_window, "tab")
  eq(f.jumps[1].window, "tab2")
  eq(vim.list_contains(f.calls, "session.attach"), false)
end

T["a refused cross-tab jump restores the editor and never replays a paste"] = function()
  local f = fixture()
  local target = f.run().panes[2]
  f.fail = "client.perform"
  local result = f.run({ target = target, focus = true, text = "once" })
  assert(result.error)
  eq(result.sent, true)
  eq(#f.inputs, 1)
  eq(f.origin.active_window_id, "tab")
  eq(f.tab.focused_block_id, "editor")
  eq(f.jumps, {})
end

T["a failed switch cannot restore the editor over a newer pane choice"] = function()
  local f = fixture()
  local target = f.run().panes[2]
  f.fail = "refused"
  f.on_select = function()
    f.other.focused_block_id = "alternate"
  end
  assert(f.run({ target = target, focus = true }).error)
  eq(f.origin.active_window_id, "tab2")
  eq(f.other.focused_block_id, "alternate")
  eq(f.jumps, {})
end

T["a size update from a different app cannot confirm a tab switch"] = function()
  local f = fixture()
  local target = f.run().panes[2]
  f.fail = "display"
  assert(f.run({ target = target, focus = true }).warning)
  eq(f.jumps, {})
end

T["a replaced process or a new pane choice cancels return registration"] = function()
  for _, change in ipairs({ "process", "pane" }) do
    local f = fixture()
    local target = f.run().panes[2]
    f.on_select = function()
      if change == "process" then
        f.foreground.pid = 77
      else
        f.other.focused_block_id = "alternate"
      end
    end
    assert(f.run({ target = target, focus = true }).error)
    eq(f.jumps, {})
  end
end

T["same-tab focus and background sends to another tab need no app control"] = function()
  local f = fixture()
  f.editor.owner = nil
  local panes = f.run().panes
  assert(f.run({ target = panes[2], focus = true, text = "test" }).error)
  eq(f.inputs, {})
  eq(vim.list_contains(f.calls, "session.focus_block"), false)
  eq(f.run({ target = panes[2], focus = false, text = "test" }).ok, true)
  eq(#f.inputs, 1)
  eq(vim.list_contains(f.calls, "session.focus_block"), false)
  eq(f.run({ target = panes[1], focus = true }).ok, true)
  eq(f.tab.focused_block_id, "local")
  eq(vim.list_contains(f.calls, "client.inspect"), false)
  eq(f.selections, {})
end

T["cross-session focus addresses the originating client and exact window"] = function()
  local f = fixture()
  local request = { machine = true, target = f.run({ machine = true }).panes[3], focus = true }
  eq(f.run(request).ok, true)
  eq(#f.jumps, 1)
  eq(f.selections, {
    {
      action = "session.select",
      session_id = "there",
      block_id = "external",
      args = { session_id = "there", window_id = "away" },
      timeout_ms = 1500,
      client_id = "client:one",
    },
  })
end

T["a failed jump after input reports queued delivery"] = function()
  for _, failure in ipairs({ "session.focus_block", "client.perform" }) do
    local f = fixture()
    local target = f.run({ machine = true }).panes[3]
    f.fail = failure
    local result = f.run({ machine = true, target = target, text = "hello", focus = true })
    assert(result.error)
    eq(result.sent, true)
    eq(#f.inputs, 1)
  end
end

T["an unconfirmed display cannot replace a successful return target"] = function()
  local f = fixture()
  local target = f.run({ machine = true }).panes[3]
  f.fail = "size:external"
  local result = f.run({ target = target, machine = true, text = "hello", focus = true })
  assert(result.warning)
  eq(result.sent, true)
  eq(f.jumps, {})
end

return T
