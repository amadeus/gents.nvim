local M = {}

---@param tool string
---@param opts? gents.NewOptions
---@param cwd? string
---@return gents.Session
local function new_session(tool, opts, cwd)
  local definition = require("gents.config").get().tools[tool]
  assert(definition, "gents: unknown tool: " .. tostring(tool))
  return require("gents.session").new(definition, opts, cwd)
end

---@param opts? gents.SetupOptions
function M.setup(opts)
  local config = require("gents.config").setup(opts)
  if config.rex_pane_title or package.loaded["gents.rex_pane_title"] then
    require("gents.rex_pane_title").setup(config.rex_pane_title)
  end
  if package.loaded["gents.terminal_status"] then
    require("gents.terminal_status").setup(config.terminal_status)
  elseif config.terminal_status then
    -- Neovim's idle record needs an attached UI; wait for one to keep startup lazy.
    if #vim.api.nvim_list_uis() > 0 then
      require("gents.terminal_status").setup(true)
    else
      vim.api.nvim_create_autocmd("UIEnter", {
        group = vim.api.nvim_create_augroup("gents_terminal_status_start", { clear = true }),
        once = true,
        desc = "Report Neovim's idle status once a UI attaches",
        callback = function()
          if
            require("gents.config").get().terminal_status
            and not package.loaded["gents.terminal_status"]
          then
            require("gents.terminal_status").setup(true)
          end
        end,
      })
    end
  end
  -- Keymap support loads once keys are configured, and stays active so a later
  -- setup call can remove them again.
  if next(config.keys) ~= nil or package.loaded["gents.keys"] then
    require("gents.keys").setup(config.keys)
  end
  if config.extend_gf or package.loaded["gents.gf"] then
    require("gents.gf").setup(config.extend_gf)
  end
end

---@param tool? string
---@param opts? gents.NewOptions
---@return gents.Session?
function M.new(tool, opts)
  if tool == nil then
    return require("gents.picker").tools(function(selected, launch_opts, cwd)
      new_session(selected.name, launch_opts, cwd)
    end, opts)
  end
  return new_session(tool, opts)
end

---Resume the conversation reference under the cursor; nil means no reference.
---@param opts? gents.ResumeAtCursorOptions
---@return gents.Session?
function M.resume_at_cursor(opts)
  local reference = require("gents.references").parse(
    vim.api.nvim_get_current_line(),
    vim.api.nvim_win_get_cursor(0)[2],
    require("gents.config").get().tools
  )
  if not reference then
    return
  end
  ---@type gents.NewOptions
  local launch_opts = vim.deepcopy(opts or {})
  assert(launch_opts.cmd == nil, "gents: resume_at_cursor does not accept a cmd override")
  assert(launch_opts.resume == nil, "gents: resume_at_cursor uses the identifier under the cursor")
  launch_opts.resume = reference.identifier
  return M.new(reference.tool, launch_opts)
end

---@return gents.Session[]
function M.sessions()
  return require("gents.session").list()
end

---List native sessions and existing Codex panes in picker order.
---@param callback fun(destinations: gents.Destination[], partial: boolean)
---@param opts? gents.ScopeOptions
function M.destinations(callback, opts)
  require("gents.destinations").list(callback, opts)
end

---@return gents.Session?
function M.current()
  return require("gents.session").current()
end

---@return gents.Status[]
function M.status()
  ---@type gents.Status[]
  local result = {}
  for _, session in ipairs(M.sessions()) do
    result[#result + 1] = {
      id = session.id,
      tool = session.tool.name,
      label = session.label,
      title = session.title,
      visible = require("gents.window").visible(session),
      state = session.state,
      cwd = session.cwd,
    }
  end
  return result
end

---Omitting items opens the context picker.
---@param items? gents.Item[]
---@param opts? gents.SendOptions
---@return gents.Session?
function M.send(items, opts)
  return require("gents.send").run(items, opts)
end

---@param name string
---@param spec gents.Provider
function M.provider(name, spec)
  require("gents.providers").register(name, spec)
end

---Choose the session whose conversation title appears in the Rex pane, or pass false to reset.
---@param target? integer|string|false
---@return gents.Session?
function M.rex_title(target)
  return require("gents.rex_pane_title").select(target)
end

---@param target? gents.DestinationTarget
---@param opts? gents.ShowOptions
---@return gents.Session?
function M.show(target, opts)
  local layout = opts and opts.layout
  local scope = require("gents.rex").scope(opts)
  assert(not layout or scope == "session", "gents: explicit layouts are Neovim-only")
  return require("gents.destinations").with(target, function(session)
    return require("gents.window").show(session, layout)
  end, { scope = scope, native_only = layout ~= nil })
end

---@param target? gents.DestinationTarget
---@param opts? gents.ScopeOptions
---@return gents.Session?
function M.focus(target, opts)
  if target ~= nil then
    return M.show(target, { scope = require("gents.rex").scope(opts) })
  end
  local scope = require("gents.rex").scope(opts)
  if scope == "session" and M.current() then
    vim.cmd.wincmd("p")
    local destination = M.current()
    if
      require("gents.config").get().insert_on_focus
      and destination
      and destination.state ~= "exited"
      and vim.bo[destination.buf].buftype == "terminal"
    then
      vim.cmd.startinsert()
    else
      vim.cmd.stopinsert()
    end
    return
  end
  return require("gents.destinations").with(nil, require("gents.window").show, {
    scope = scope,
    empty = M.new,
  })
end

---@param target? gents.Target
---@param opts? gents.HideOptions
---@return gents.Session?
function M.hide(target, opts)
  local window = require("gents.window")
  local tab = vim.api.nvim_get_current_tabpage()
  ---@param session gents.Session
  ---@return boolean
  local function visible(session)
    return window.visible(session, tab)
  end
  ---@param session gents.Session
  ---@return gents.Session?
  local function hide(session)
    if visible(session) then
      return window.hide(session, tab)
    end
  end
  if opts and opts.all then
    assert(target == nil, "gents: hide all cannot be combined with a target")
    for _, session in ipairs(M.sessions()) do
      hide(session)
    end
    return
  end
  return require("gents.target").with(target, hide, nil, visible)
end

---@param target? gents.Target
---@return gents.Session?
function M.close(target)
  return require("gents.target").with(target, require("gents.session").close)
end

---@param target? gents.DestinationTarget
---@param opts? gents.ScopeOptions
---@return gents.Session?
function M.pick(target, opts)
  return require("gents.destinations").with(target, require("gents.window").show, {
    browse = true,
    scope = require("gents.rex").scope(opts),
    empty = M.new,
  })
end

---Open a picker for the top-level commands.
---@param range? { line1: integer, line2: integer } Explicit Ex range for send.
---@param opts? gents.ScopeOptions
---@return nil
function M.actions(range, opts)
  local scope = require("gents.rex").scope(opts)
  local mode = vim.fn.mode()
  local visual = mode == "v"
    or mode == "V"
    or mode == "\22"
    or mode == "s"
    or mode == "S"
    or mode == "\19"
  local external = require("gents.rex").available()
  local ctx = (range or external or visual and not M.current())
      and require("gents.context").capture(range)
    or nil
  if visual then
    vim.cmd.normal({ args = { "\27" }, bang = true })
  end
  -- Capture provider results before discovery or either picker can change
  -- the source. An invalid provider should only prevent the Send action.
  local picker = require("gents.picker")
  ---@type gents.PickerItem<gents.Part[]>[]?
  local prepared
  ---@type string?
  local prepare_error
  if external and ctx and not range and not M.current() then
    local ok, items = pcall(picker.context_items, ctx)
    if ok then
      prepared = items
    else
      prepare_error = tostring(items)
    end
  end
  picker.commands(function(command)
    if command == "send" and prepare_error then
      error(prepare_error, 0)
    end
    require("gents.commands").run({
      args = command,
      bang = scope == "machine",
      context = ctx,
      prepared = prepared,
      range = range and 1 or nil,
      line1 = range and range.line1,
      line2 = range and range.line2,
    })
  end, scope)
end

---@param target? gents.DestinationTarget
---@param opts? gents.ToggleOptions
---@return gents.Session?
function M.toggle(target, opts)
  local window = require("gents.window")
  local tab = vim.api.nvim_get_current_tabpage()
  local layout = opts and opts.layout
  if target == nil then
    local current = M.current()
    if current then
      return window.hide(current, tab)
    end
    for _, session in ipairs(M.sessions()) do
      if window.visible(session, tab) then
        return M.hide(nil, { all = true })
      end
    end
  end
  return require("gents.destinations").with(target, function(session)
    if window.visible(session, tab) then
      return window.hide(session, tab)
    end
    if layout then
      return window.show(session, layout)
    end
    if layout == nil and session.last_float and #vim.fn.win_findbuf(session.buf) == 0 then
      return window.show(session, "float")
    end
    return window.show(session)
  end, {
    native_only = layout ~= nil and layout ~= false,
    empty = function()
      M.new(nil, { layout = layout or nil })
    end,
  })
end

return M
