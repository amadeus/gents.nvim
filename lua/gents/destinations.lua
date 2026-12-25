local M = {}
local registry = require("gents.session")
local rex = require("gents.rex")

---@class gents.destinations.Options: gents.ScopeOptions
---@field browse? boolean
---@field native_only? boolean
---@field empty? fun()
---@field place? fun(session: gents.Session, layout: gents.Layout)
---@field external? fun(pane: gents.RexPane, scope: gents.Scope)

---@param callback fun(destinations: gents.Destination[], partial: boolean)
---@param opts? gents.ScopeOptions
function M.list(callback, opts)
  rex.list(rex.scope(opts), function(snapshot)
    ---@type gents.Destination[]
    local entries = require("gents.picker").ordered(registry.list(), true)
    vim.list_extend(entries, snapshot.panes)
    callback(entries, snapshot.partial == true)
  end)
end

local latest = 0

---An outstanding scan must never open a menu in an unrelated editor window.
---@param scope gents.Scope
---@param callback fun(snapshot: gents.rex.Snapshot, changed: boolean, superseded: boolean)
function M.discover(scope, callback)
  latest = latest + 1
  local request = latest
  local win = require("gents.picker").origin()
  local buf = vim.api.nvim_win_get_buf(win)
  local tab = vim.api.nvim_get_current_tabpage()
  local sessions = registry.list()
  rex.list(scope, function(snapshot)
    if
      vim.api.nvim_get_current_tabpage() ~= tab
      or not vim.api.nvim_win_is_valid(win)
      or require("gents.picker").origin() ~= win
      or vim.api.nvim_win_get_buf(win) ~= buf
    then
      return
    end
    local current = registry.list()
    local changed = #current ~= #sessions
    for i, session in ipairs(sessions) do
      changed = changed or session ~= current[i]
    end
    callback(snapshot, changed, request ~= latest)
  end)
end

---@param name string
---@return boolean
local function external_id(name)
  if not name:match("^rex:block:[%w%-]+$") then
    return false
  end
  for _, session in ipairs(registry.list()) do
    if name == session.label then
      return false
    end
  end
  return true
end

---@param message string
local function warn(message)
  vim.notify("gents.nvim: " .. message, vim.log.levels.WARN)
end

---@param target? gents.DestinationTarget
---@param native fun(session: gents.Session): gents.Session?
---@param opts gents.destinations.Options
---@return gents.Session?
function M.with(target, native, opts)
  latest = latest + 1
  local scope = rex.scope(opts)
  local choose = opts.external or rex.dispatch
  if type(target) == "table" then
    assert(
      type(target.block_id) == "string"
        and target.id == "rex:" .. target.block_id
        and target.server
        and target.pid,
      "gents: target must be a session id, label, filter, or Rex pane"
    )
    assert(not opts.native_only, "gents: Neovim layouts cannot be applied to a Rex pane")
    if not rex.available() or scope == "session" and target.session_id ~= target.origin_session then
      warn("Rex pane unavailable in this scope")
    else
      choose(target, scope)
    end
    return
  end
  ---@cast target gents.Target?
  if target ~= nil and (type(target) ~= "string" or not external_id(target)) then
    return require("gents.target").with(target, native, opts.place)
  end

  if opts.native_only and target then
    warn("Neovim layouts cannot be applied to a Rex pane")
    return
  end
  local available = not opts.native_only and rex.available()
  if not available and target then
    warn("Rex pane unavailable in this scope")
    return
  end
  if not available and scope == "session" then
    local sessions = registry.list()
    if #sessions == 0 then
      if opts.empty then
        opts.empty()
      end
    elseif opts.browse then
      require("gents.picker").sessions(sessions, native, opts.place, { current_last = true })
    else
      return require("gents.target").with(nil, native, opts.place)
    end
    return
  end

  M.discover(scope, function(snapshot, changed, superseded)
    if superseded and not opts.external then
      return
    end
    if target then
      for _, pane in ipairs(snapshot.panes) do
        if target == pane.id then
          choose(pane, scope)
          return
        end
      end
      warn(snapshot.error or "Rex pane unavailable in this scope")
      return
    end
    local sessions = registry.list()
    local count = #sessions + #snapshot.panes
    local direct = scope == "session"
      and not opts.browse
      and not changed
      and not snapshot.partial
      and count == 1
    -- Coalesced sends to a single unambiguous agent still run in order.
    -- Only the most recent request may open a picker.
    if superseded and not direct then
      return
    end
    if snapshot.partial then
      warn(snapshot.error or "Rex discovery incomplete. Run the command again to retry")
    end
    if count == 0 then
      if not snapshot.partial then
        if scope == "machine" then
          warn("No agents found on this machine")
        elseif not changed and opts.empty then
          opts.empty()
        end
      end
    elseif direct then
      if sessions[1] then
        native(sessions[1])
      else
        choose(snapshot.panes[1], scope)
      end
    else
      require("gents.picker").sessions(sessions, native, opts.place, {
        current_last = opts.browse,
        scope = available and scope or nil,
        snapshot = snapshot,
        external = choose,
      })
    end
  end)
end

return M
