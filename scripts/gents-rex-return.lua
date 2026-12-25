-- Optional Rex configuration. Load with dofile, then bind gents_nvim_return
-- to a key in a Rex mode. Never send a keystroke to the Codex terminal.

---@class gents.rex.Jump
---@field server string
---@field host_id string
---@field client string
---@field editor string
---@field editor_pid integer
---@field editor_session string
---@field editor_window string
---@field block string
---@field pid integer
---@field session string
---@field window string

---@class gents.rex.ActionContext
---@field client_id? string
---@field block_id? string
---@field session_id? string

---@class gents.rex.ConfigApi
---@field action fun(action: {name: string, title: string, args: table, run: fun(ctx: gents.rex.ActionContext, args: {jump?: gents.rex.Jump})})
---@field on fun(event: string, handler: fun(ctx: gents.rex.ActionContext))
---@field call fun(method: string, args?: table): table?, string?
---@field block {call: fun(creator: string, method: string, args: table): gents.rex.Terminal?}
---@field client {queue: fun(action: string, args: table)}

---@type gents.rex.ConfigApi
local api = assert(rawget(_G, "rex"))
---@type table<string, {jump: gents.rex.Jump, expires: number}>
local jumps = {}
local terminal = "com.superlogical.terminal"

---@param block? string
local function forget(block)
  for key, record in pairs(jumps) do
    if record.expires <= os.time() or block == record.jump.block or block == record.jump.editor then
      jumps[key] = nil
    end
  end
end

api.on("block_closed", function(ctx)
  forget(ctx.block_id)
end)
api.on("terminal.child_exited", function(ctx)
  forget(ctx.block_id)
end)

---@param view gents.rex.View
---@param jump gents.rex.Jump
---@param editor boolean
local function verify(view, jump, editor)
  local window_id = editor and jump.editor_window or jump.window
  local block_id = editor and jump.editor or jump.block
  local pid = editor and jump.editor_pid or jump.pid
  for _, window in ipairs(view.windows or {}) do
    if window.window_id == window_id then
      assert(
        editor or (view.active_window_id == window_id and window.focused_block_id == block_id),
        "The Codex pane no longer has focus"
      )
      for _, layer in ipairs(window.layers) do
        for _, block in ipairs(layer.blocks) do
          if
            block.block_id == block_id
            and block.creator_name == terminal
            and block.host_id == jump.host_id
            and not block.availability
            and not block.host
          then
            local process = api.block.call(
              terminal,
              "process",
              { session_id = view.session_id, block_id = block_id }
            )
            local fg = process and process.foreground
            assert(
              fg and fg.pid == pid and fg.name == (editor and "nvim" or "codex"),
              "The original process is no longer running here"
            )
            return
          end
        end
      end
    end
  end
  error("The original pane moved or closed")
end

---@param client string
---@param block string
---@return string
local function key(client, block)
  return client .. "/" .. block
end

api.action({
  name = "gents_nvim_return",
  title = "Return to Neovim",
  args = { jump = "object?" },
  run = function(ctx, args)
    forget()
    local server = assert(api.call("server.status"))
    local jump = args.jump
    if jump then
      -- Called by the short-lived CLI client, on behalf of the owning app.
      assert(
        jump.server == server.instance_id
          and jump.host_id == server.host_id
          and ctx.block_id == jump.editor
          and ctx.session_id == jump.editor_session,
        "Invalid editor origin"
      )
      jumps[key(jump.client, jump.block)] = { jump = jump, expires = os.time() + 12 * 60 * 60 }
      return
    end
    local record = ctx.client_id and ctx.block_id and jumps[key(ctx.client_id, ctx.block_id)]
    assert(record, "No recent gents.nvim jump to this pane")
    jump = record.jump
    assert(
      jump.server == server.instance_id
        and jump.host_id == server.host_id
        and ctx.session_id == jump.session,
      "This pane changed servers or sessions"
    )
    ---@type gents.rex.View
    local current = assert(api.call("session.view", { session_id = jump.session }))
    verify(current, jump, false)
    local editor = current
    if jump.editor_session ~= jump.session then
      ---@type {view: gents.rex.View}
      local attached = assert(api.call("session.attach", { session_id = jump.editor_session }))
      editor = assert(attached.view)
    end
    assert(editor.session_id == jump.editor_session, "The editor session changed")
    verify(editor, jump, true)
    assert(
      api.call("session.focus_block", { session_id = jump.editor_session, block_id = jump.editor })
    )
    if jump.editor_session ~= jump.session or jump.editor_window ~= jump.window then
      api.client.queue(
        "session.select",
        { session_id = jump.editor_session, window_id = jump.editor_window }
      )
    end
  end,
})
