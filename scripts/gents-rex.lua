-- Executed by "rex do" in one short-lived CLI process. Arguments, including
-- paste text, arrive as JSON on stdin. This script has no Neovim runtime.

---@class gents.rex.Block
---@field block_id string
---@field host_id? string
---@field host? string
---@field creator_name string
---@field availability? table
---@field owner? string
---@field label? string

---@class gents.rex.Window
---@field window_id string
---@field focused_block_id? string
---@field label? string
---@field layers {blocks: gents.rex.Block[]}[]

---@class gents.rex.View
---@field session_id? string
---@field label? string
---@field active_window_id? string
---@field windows? gents.rex.Window[]

---@class gents.rex.Process
---@field pid integer
---@field name string
---@field cwd? string

---@class gents.rex.Record: gents.ProgramStatus
---@field owner? gents.rex.Process
---@field id? string
---@field effective_app? string
---@field updated_at string

---@class gents.rex.Terminal
---@field foreground? gents.rex.Process
---@field owner? gents.rex.Process
---@field title? string
---@field records? gents.rex.Record[]
---@field modes? {name: string, set: boolean}[]
---@field desired? {client_id: string, updated_at: string}[]

---@class gents.rex.Api
---@field args gents.rex.Request
---@field session_id string
---@field block_id string
---@field block {call: fun(creator: string, method: string, ids: table): gents.rex.Terminal?}
---@field call fun(method: string, args?: table): table?, string?
---@field sleep fun(seconds: number)
---@field invoke? fun(name: string, args: table): table?, string?

---@type gents.rex.Api
local api = assert(rawget(_G, "rex"))
local args = api.args
local terminal = "com.superlogical.terminal"
---@type {instance_id: string, host_id: string}
local server = assert(api.call("server.status"))
---@type gents.rex.View
local origin = assert(api.call("session.view", { session_id = api.session_id }))
assert(origin.session_id == api.session_id)

---@param session string
---@param block string
---@param method string
---@return gents.rex.Terminal?
local function read(session, block, method)
  return api.block.call(terminal, method, { session_id = session, block_id = block })
end

---@param view gents.rex.View
---@param visit fun(block: gents.rex.Block, window: gents.rex.Window)
local function each_terminal(view, visit)
  for _, window in ipairs(view.windows or {}) do
    for _, layer in ipairs(window.layers or {}) do
      for _, block in ipairs(layer.blocks or {}) do
        if
          block.creator_name == terminal
          and not block.availability
          and not block.host
          and block.host_id
          and block.host_id == server.host_id
        then
          visit(block, window)
        end
      end
    end
  end
end

---@param view gents.rex.View
---@param id string
---@return gents.rex.Block?, gents.rex.Window?
local function find(view, id)
  ---@type gents.rex.Block?, gents.rex.Window?
  local found, parent
  each_terminal(view, function(block, window)
    if block.block_id == id then
      found, parent = block, window
    end
  end)
  return found, parent
end

local editor, tab = find(origin, api.block_id)
local process = editor and read(origin.session_id, api.block_id, "process")
local editor_pid = process and process.foreground and process.foreground.pid
if not editor or not tab or not server.instance_id or not editor_pid then
  return { error = "Rex could not verify this Neovim pane" }
end
if editor_pid ~= args.pid and editor_pid ~= args.tui_pid then
  return { error = "Rex reports a different foreground process in this Neovim pane" }
end

---@param session string
---@return gents.rex.View?
local function view_for(session)
  if session == origin.session_id then
    return origin
  end
  if args.machine then
    ---@type {view: gents.rex.View}?
    local attached = api.call("session.attach", { session_id = session })
    if attached and attached.view and attached.view.session_id == session then
      return attached.view
    end
  end
end

---@param owner? gents.rex.Process
---@param pid integer
---@return boolean
local function owned(owner, pid)
  return owner ~= nil and owner.pid == pid and owner.name == "codex"
end

---Only use reports from this foreground process. Neovim may relay Codex
---records of its own, and a shell can retain a previous program's title.
---@param session string
---@param block string
---@param pid integer
---@return gents.rex.Record?, boolean
local function status(session, block, pid)
  local report = read(session, block, "program_status")
  ---@type gents.rex.Record?, gents.rex.Record?
  local root, blocked
  for _, record in ipairs(report and report.records or {}) do
    if owned(record.owner, pid) then
      if not record.id or record.id == "" then
        root = record
      elseif
        record.state == "blocked" and (not blocked or record.updated_at > blocked.updated_at)
      then
        blocked = record
      end
    end
  end
  local codex = root and (root.effective_app or root.app or ""):lower() == "codex"
  return root and root.state == "blocked" and root or blocked or root, codex == true
end

local target = args.target
if not target then
  ---@type gents.RexPane[]
  local panes = {}
  local partial = false
  ---@param view? gents.rex.View
  local function scan(view)
    if not view or not view.session_id or not view.windows then
      partial = true
      return
    end
    local session = assert(view.session_id)
    each_terminal(view, function(block, window)
      local id = block.block_id
      if id == api.block_id then
        return
      end
      local result = read(session, id, "process")
      if not result then
        partial = true
        return
      end
      local fg = result.foreground
      if not fg or fg.name ~= "codex" then
        return
      end
      local title = read(session, id, "title")
      local record = status(session, id, fg.pid)
      panes[#panes + 1] = {
        id = "rex:" .. id,
        block_id = id,
        session_id = session,
        window_id = window.window_id,
        server = server.instance_id,
        host_id = server.host_id,
        origin = api.block_id,
        origin_session = origin.session_id,
        origin_window = tab.window_id,
        client = editor.owner,
        pid = fg.pid,
        cwd = fg.cwd,
        label = block.label or "",
        tab = window.label or "",
        workspace = view.label or "",
        title = title and owned(title.owner, fg.pid) and title.title or nil,
        status = record and { state = record.state, kind = record.kind } or nil,
        group = session ~= origin.session_id and 4 or window.window_id == tab.window_id and 2 or 3,
      }
    end)
  end
  scan(origin)
  if args.machine then
    ---@type {sessions: {session_id: string}[] }?
    local all = api.call("session.list")
    partial = partial or not (all and all.sessions)
    for _, session in ipairs(all and all.sessions or {}) do
      if session.session_id ~= origin.session_id then
        scan(view_for(session.session_id))
      end
    end
  end
  return {
    panes = panes,
    partial = partial,
    session_id = origin.session_id,
    server = server.instance_id,
  }
end

-- Resolve both ends again after any time spent in the picker. A block ID
-- survives moves, and a shell can outlive the Codex process it launched.
local session, id = target.session_id, target.block_id
if
  target.origin ~= api.block_id
  or target.origin_session ~= origin.session_id
  or target.origin_window ~= tab.window_id
  or target.server ~= server.instance_id
  or target.host_id ~= server.host_id
  or target.id ~= "rex:" .. id
then
  return { error = "The originating Rex pane changed" }
end
local view = view_for(session)
if not view then
  return { error = "Rex session unavailable or outside the requested scope" }
end
local block, window = find(view, id)
if not block or not window or window.window_id ~= target.window_id or id == api.block_id then
  return { error = "The Codex pane moved or closed" }
end
local switch = args.focus and (session ~= origin.session_id or window.window_id ~= tab.window_id)
if
  args.focus
  and (
    editor.owner ~= target.client
    or origin.active_window_id ~= tab.window_id
    or tab.focused_block_id ~= api.block_id
  )
then
  return { error = "Rex focus changed before the operation" }
end
-- A missing size response cannot establish a baseline. A successful read
-- with no previous size from this client can.
---@return string?
local function display_report()
  local size = read(session, id, "size")
  if not size then
    return
  end
  for _, desired in ipairs(size.desired or {}) do
    if desired.client_id == editor.owner then
      return desired.updated_at
    end
  end
  return ""
end

if switch then
  ---@type {client: {connection_state: string, info: {kind: string}}, actions: {name: string}[] }?
  local client = editor.owner and api.call("client.inspect", { client_id = editor.owner })
  local available = false
  if
    client
    and client.client
    and client.client.connection_state == "connected"
    and client.client.info
    and client.client.info.kind == "app"
  then
    for _, action in ipairs(client.actions or {}) do
      available = available or action.name == "session.select"
    end
  end
  if not available then
    return { error = "Cannot show the tab in the originating Rex app. Try --no-focus when sending" }
  end
end
local ids = { session_id = session, block_id = id }
local paste = args.text
if paste then
  local record, interactive = status(session, id, target.pid)
  local modes = read(session, id, "modes")
  local bracketed = false
  for _, mode in ipairs(modes and modes.modes or {}) do
    bracketed = bracketed or mode.name == "bracketed_paste" and mode.set
  end
  if not interactive or not bracketed or record and record.state == "blocked" then
    return { error = "Cannot safely paste into this Codex pane. Focus it to check its prompt" }
  end
end
local now = read(session, id, "process")
local fg = now and now.foreground
if not fg or not owned(fg, target.pid) then
  return { error = "Codex exited or was replaced" }
end
if paste then
  if fg.cwd ~= target.cwd then
    return { changed_cwd = true, cwd = fg.cwd }
  end
  ---@type {paste?: string, key?: string}[]
  local parts = { { paste = paste } }
  if args.submit then
    parts[2] = { key = "enter" }
  end
  ---@type {bytes_written: integer}?
  local sent = api.call("com.superlogical.terminal.input", {
    session_id = session,
    block_id = id,
    args = { parts = parts },
  })
  if not sent or not sent.bytes_written or sent.bytes_written < 1 then
    return { error = "Rex did not confirm delivery. Check the pane before resending" }
  end
end
if args.focus then
  ---@param source gents.rex.View
  ---@return boolean
  local function same_editor(source)
    local current, current_window = find(source, api.block_id)
    return current ~= nil
      and current.owner == target.client
      and current_window ~= nil
      and current_window.window_id == tab.window_id
      and current_window.focused_block_id == api.block_id
  end

  -- The user may have left the editor during the preflight or paste.
  ---@type gents.rex.View?
  local latest = api.call("session.view", { session_id = api.session_id })
  if not latest or latest.active_window_id ~= tab.window_id then
    return { error = "Rex changed tabs before focus", sent = paste ~= nil }
  end
  if not same_editor(latest) then
    return { error = "Rex changed panes before focus", sent = paste ~= nil }
  end
  ---@param snapshot gents.rex.View?
  ---@return boolean
  local function on_target(snapshot)
    if not snapshot or snapshot.session_id ~= session then
      return false
    end
    local _, active = find(snapshot, id)
    return active ~= nil
      and active.window_id == target.window_id
      and active.window_id == snapshot.active_window_id
      and active.focused_block_id == id
  end

  -- Rex opens a tab on its remembered pane. Set that pane first, then
  -- explicitly show the tab in the editor's app, even in the same session.
  local before = switch and display_report()
  local focused = api.call("session.focus_block", ids)
  ---@type gents.rex.View?
  local after = focused and api.call("session.view", { session_id = session })
  if not on_target(after) then
    return { error = "Rex could not confirm pane focus", sent = paste ~= nil }
  end
  if switch then
    ---@type {performed_by: string}?
    local selected, reason = api.call("client.perform", {
      client_id = editor.owner,
      action = "session.select",
      session_id = session,
      block_id = id,
      args = { session_id = session, window_id = window.window_id },
      timeout_ms = 1500,
    })
    if not selected or selected.performed_by ~= editor.owner then
      -- An app can advertise session.select with Remote Control off. Undo
      -- our server-side tab change only if neither end has changed since.
      if session == api.session_id then
        ---@type gents.rex.View?
        local current = api.call("session.view", { session_id = session })
        if current and on_target(current) and same_editor(current) then
          api.call("session.focus_block", { session_id = session, block_id = api.block_id })
        end
      end
      return {
        error = reason or "Rex could not show the selected tab. Check client Remote Control",
        sent = paste ~= nil,
      }
    end
    local visible = false
    for _ = 1, 12 do
      local reported = display_report()
      if before and reported and reported ~= "" and reported ~= before then
        visible = true
        break
      end
      api.sleep(0.025)
    end
    if not on_target(api.call("session.view", { session_id = session })) then
      return { error = "Rex focus changed during the tab switch", sent = paste ~= nil }
    end
    local process_now = read(session, id, "process")
    if not process_now or not owned(process_now.foreground, target.pid) then
      return { error = "Codex exited or was replaced", sent = paste ~= nil }
    end
    if not visible then
      return {
        warning = "Rex accepted the switch but could not confirm the displayed tab",
        sent = paste ~= nil,
      }
    end
  end

  -- The optional Rex-side action stores IDs only. An unconfigured action is
  -- harmless and the success of a jump never depends on return navigation.
  if editor.owner and api.invoke then
    pcall(api.invoke, "gents_nvim_return", {
      jump = {
        server = server.instance_id,
        host_id = server.host_id,
        client = editor.owner,
        editor = api.block_id,
        editor_pid = editor_pid,
        editor_session = api.session_id,
        editor_window = tab.window_id,
        block = id,
        pid = fg.pid,
        session = session,
        window = window.window_id,
      },
    })
  end
end
return { ok = true }
