local M = {}

---@class gents.PickerChunk
---@field text string
---@field kind? gents.PickerChunkKind Styling role for rich picker adapters.

---@alias gents.PickerChunkKind
---| "directory"
---| "visible"
---| "hidden"
---| "placeholder"
---| "separator"
---| "description"
---| "status_working"
---| "status_blocked"
---| "status_done"
---| "status_error"

---@class gents.PickerItem<T>
---@field text string
---@field search? string Additional terms for adapters that can match hidden text.
---@field preview? string
---@field data T
---@field key? string Stable destination identity during a scope change.
---@field group? integer Proximity group, nearest first.
---@field hl? string Suggested highlight group for adapters that support item styling.
---@field chunks? gents.PickerChunk[] Styled parts that concatenate to text.

---@class gents.PickerSpec<T>
---@field title string
---@field items gents.PickerItem<T>[]
---@field actions table<string, fun(item: gents.PickerItem<T>)>
---@field default string Action name used for Enter.
---@field scope? gents.Scope Current Rex destination scope.
---@field expand? fun(done: fun(extra?: gents.PickerItem<T>[], warning?: string)) Load other local sessions without confirming a row.
---@field watch? fun(on_change: fun()): fun() Subscribe to in-place item updates; returns a function that stops them.

---@alias gents.PickerAdapter fun<T>(spec: gents.PickerSpec<T>)
---@alias gents.Picker "snacks"|"mini"|"telescope"|"fzf-lua"|gents.PickerAdapter

---Built-in adapter modules by configuration value, loaded when a menu opens.
---@type table<string, string>
local builtin = {
  snacks = "gents.pickers.snacks",
  mini = "gents.pickers.mini",
  telescope = "gents.pickers.telescope",
  ["fzf-lua"] = "gents.pickers.fzf",
}

---Highlight groups for styled chunk kinds, shared by the built-in adapters.
---@type table<string, string>
M.chunk_highlights = {
  directory = "GentsPickerDirectory",
  visible = "GentsPickerVisible",
  hidden = "GentsPickerHidden",
  placeholder = "GentsPickerPlaceholder",
  separator = "GentsPickerSeparator",
  description = "GentsPickerDescription",
  status_working = "GentsPickerWorking",
  status_blocked = "GentsPickerBlocked",
  status_done = "GentsPickerDone",
  status_error = "GentsPickerError",
}

---Define the default picker highlight groups without replacing existing
---definitions. The directory default is a plugin-owned group that follows
---Snacks styling once Snacks has defined its groups, which happens after
---startup, and uses a standard group otherwise.
function M.define_highlights()
  local links = {
    GentsPickerDirectory = "GentsPickerDirectoryDefault",
    GentsPickerVisible = "DiagnosticInfo",
    GentsPickerHidden = "Comment",
    GentsPickerPlaceholder = "Comment",
    GentsPickerSeparator = "Comment",
    GentsPickerDescription = "Comment",
    GentsPickerWorking = "DiagnosticInfo",
    GentsPickerBlocked = "DiagnosticWarn",
    GentsPickerDone = "DiagnosticOk",
    GentsPickerError = "DiagnosticError",
  }
  for name, link in pairs(links) do
    vim.api.nvim_set_hl(0, name, { default = true, link = link })
  end
  vim.api.nvim_set_hl(0, "GentsPickerDirectoryDefault", {
    link = vim.fn.hlexists("SnacksPickerDir") == 1 and "SnacksPickerDir" or "NonText",
  })
end

---The window a menu returns to before running an action. While a mini.pick or
---Telescope picker is active, the window it was opened from is the origin
---rather than the picker window.
---@return integer
function M.origin()
  local adapter = require("gents.config").get().picker
  if adapter == "mini" or adapter == "telescope" then
    ---@type integer?
    local origin = require(builtin[adapter]).origin()
    if origin then
      return origin
    end
  end
  return vim.api.nvim_get_current_win()
end

---@param origin integer
---@param kind string
---@return boolean
local function restore_origin(origin, kind)
  if not vim.api.nvim_win_is_valid(origin) then
    vim.notify(
      "gents.nvim: the window that opened the " .. kind .. " picker no longer exists",
      vim.log.levels.ERROR
    )
    return false
  end
  vim.api.nvim_set_current_win(origin)
  return true
end

---@generic T
---@param spec gents.PickerSpec<T>
function M.open(spec)
  local adapter = require("gents.config").get().picker
  local module = type(adapter) == "string" and builtin[adapter] or nil
  -- Custom adapters may style rows with the same groups as the built-in ones.
  M.define_highlights()
  if module then
    require(module).open(spec)
    return
  elseif adapter then
    adapter(spec)
    return
  end

  vim.ui.select(
    spec.items,
    {
      prompt = spec.title,
      ---@param item { text: string }
      ---@return string
      format_item = function(item)
        return item.text
      end,
    },
    ---@param item? gents.PickerItem<unknown>
    function(item)
      if item then
        spec.actions[spec.default](item)
      end
    end
  )
end

---@generic T
---@param items gents.PickerItem<T>[]
---@param descriptions table<integer, string>
local function describe_items(items, descriptions)
  local width = 0
  for _, item in ipairs(items) do
    width = math.max(width, vim.fn.strdisplaywidth(item.text))
  end
  for index, item in ipairs(items) do
    local description = descriptions[index]
    if description and description ~= "" then
      local label = item.text .. string.rep(" ", width - vim.fn.strdisplaywidth(item.text))
      item.chunks = {
        { text = label },
        { text = " · ", kind = "separator" },
        { text = description, kind = "description" },
      }
      item.text = label .. " · " .. description
    end
  end
end

---@param has_panes? boolean
---@return gents.CommandName[]
local function contextual_commands(has_panes)
  local registry = require("gents.session")
  local running = false
  for _, session in ipairs(registry.list()) do
    if session.state ~= "exited" then
      running = true
      break
    end
  end
  if not running then
    if has_panes then
      return { "send", "toggle", "focus", "pick", "new" }
    end
    return { "new", "send" }
  end
  local current = registry.current()
  ---@type gents.CommandName[]
  local commands
  if current and current.state ~= "exited" then
    commands = { "focus", "hide", "toggle", "close", "pick", "send", "new" }
  else
    commands = { "send", "toggle", "focus", "pick", "hide", "close", "new" }
  end
  if require("gents.rex_pane_title").available() then
    commands[#commands + 1] = "rex-title"
  end
  return commands
end

---@param callback fun(command: gents.CommandName)
---@param names gents.CommandName[]
---@param scope gents.Scope
local function commands(callback, names, scope)
  local origin = M.origin()
  ---@type gents.PickerItem<gents.CommandName>[]
  local items = {}
  ---@type table<gents.CommandName, string>
  local descriptions = {
    close = "Hide and kill a session",
    focus = "Switch focus between a session and your last buffer",
    hide = "Hide a session without killing it",
    new = "Start a new session",
    pick = "Existing session picker",
    ["rex-title"] = "Choose the session for the Rex pane title",
    send = "Pick context to send to a session",
    toggle = "Show or hide a session",
  }
  ---@type string[]
  local details = {}
  for _, command in ipairs(names) do
    items[#items + 1] = { text = command, data = command }
    details[#items] = assert(descriptions[command])
  end
  describe_items(items, details)
  M.open({
    title = scope == "machine" and "Gents: Actions · This machine" or "Gents: Actions",
    items = items,
    default = "run",
    actions = {
      ---@param item gents.PickerItem<gents.CommandName>
      run = function(item)
        if restore_origin(origin, "actions") then
          callback(item.data)
        end
      end,
    },
  })
end

---@param callback fun(command: gents.CommandName)
---@param scope? gents.Scope
function M.commands(callback, scope)
  if scope == "machine" then
    commands(callback, { "send", "focus", "pick" }, scope)
    return
  end
  local names = contextual_commands()
  if names[1] == "new" and require("gents.rex").available() then
    require("gents.destinations").discover("session", function(result, _, superseded)
      if superseded then
        return
      end
      if result.partial then
        local reason = result.error or "Rex discovery incomplete"
        vim.notify("gents.nvim: " .. reason .. ". Choose Pick to retry", vim.log.levels.WARN)
      end
      commands(callback, contextual_commands(#result.panes > 0 or result.partial), "session")
    end)
  else
    commands(callback, names, "session")
  end
end

---@param callback fun(tool: gents.Tool, opts: gents.NewOptions, cwd: string)
---@param opts? gents.NewOptions
function M.tools(callback, opts)
  local config = require("gents.config").get()
  local origin = M.origin()
  local cwd = vim.api.nvim_win_call(origin, function()
    return vim.fn.getcwd(0)
  end)
  ---@type gents.PickerItem<gents.Tool>[]
  local items = {}
  ---@type gents.PickerItem<gents.Tool>[]
  local unavailable = {}
  ---@type table<integer, string>
  local descriptions = {}
  for _, name in ipairs(require("gents.tools").names(config.tools)) do
    local tool = config.tools[name]
    if tool.enabled ~= false then
      local missing = vim.fn.executable(tool.cmd[1]) == 0
      local group = missing and unavailable or items
      group[#group + 1] = {
        text = name,
        data = tool,
        hl = missing and "Comment" or nil,
      }
    end
  end
  for _, item in ipairs(unavailable) do
    items[#items + 1] = item
  end
  for index, item in ipairs(items) do
    local missing = vim.fn.executable(item.data.cmd[1]) == 0
    local unsupported = opts and opts.resume ~= nil and type(item.data.resume) ~= "function"
    local no_resume_last = opts and opts.auto_resume and type(item.data.resume_last) ~= "table"
    descriptions[index] = missing and "Not installed" or ""
    if unsupported or no_resume_last then
      descriptions[index] = (missing and "Not installed; " or "")
        .. (unsupported and "Resume unsupported" or "Auto-resume unsupported")
      item.hl = "Comment"
    end
  end
  describe_items(items, descriptions)

  ---@param item gents.PickerItem<gents.Tool>
  ---@param launch_opts gents.NewOptions
  local function launch(item, launch_opts)
    if not restore_origin(origin, "tool") then
      return
    end
    local tool = item.data
    assert(
      launch_opts.resume == nil or type(tool.resume) == "function",
      "gents: tool does not support resume: " .. tool.name
    )
    assert(
      not launch_opts.auto_resume or type(tool.resume_last) == "table",
      "gents: tool does not support auto_resume: " .. tool.name
    )
    local cmd = launch_opts.cmd or tool.cmd
    if vim.fn.executable(cmd[1]) == 0 then
      vim.notify("gents.nvim: executable not found: " .. cmd[1], vim.log.levels.ERROR)
      if tool.url then
        vim.ui.open(tool.url)
      end
      return
    end
    callback(tool, launch_opts, cwd)
  end

  ---@type gents.PickerSpec<gents.Tool>
  local spec = {
    title = "Gents: New Session",
    items = items,
    default = "new",
    actions = {
      ---@param item gents.PickerItem<gents.Tool>
      new = function(item)
        launch(item, vim.deepcopy(opts or {}))
      end,
      ---@param item gents.PickerItem<gents.Tool>
      edit_args = function(item)
        if not restore_origin(origin, "tool") then
          return
        end
        local launch_opts = vim.deepcopy(opts or {})
        local cmd = require("gents.tools").command(item.data, launch_opts, cwd)
        vim.ui.input(
          { prompt = "Gents: command: ", default = table.concat(cmd, " ") .. " " },
          function(value)
            if value == nil then
              return
            end
            ---@type string[]
            local edited = {}
            for word in value:gmatch("%S+") do
              edited[#edited + 1] = word
            end
            if #edited == 0 then
              vim.notify("gents.nvim: command must not be empty", vim.log.levels.ERROR)
              return
            end
            -- The edited command already contains any generated arguments.
            launch_opts.cmd, launch_opts.args, launch_opts.resume = edited, nil, nil
            launch_opts.auto_resume = nil
            launch(item, launch_opts)
          end
        )
      end,
    },
  }
  for _, layout in ipairs({ "vsplit", "split", "tabnew", "float", "current" }) do
    ---@param item gents.PickerItem<gents.Tool>
    spec.actions[layout] = function(item)
      local launch_opts = vim.deepcopy(opts or {})
      launch_opts.layout = layout
      launch(item, launch_opts)
    end
  end
  M.open(spec)
end

---@param title string
---@return string
local function display_title(title)
  if vim.fn.strdisplaywidth(title) <= 60 then
    return title
  end
  local length = 57
  local shortened = vim.fn.strcharpart(title, 0, length, true)
  while vim.fn.strdisplaywidth(shortened) > 57 do
    length = length - 1
    shortened = vim.fn.strcharpart(title, 0, length, true)
  end
  return shortened .. "..."
end

---@param icons gents.Icons
---@return integer Display cells reserved for every status glyph.
local function status_width(icons)
  local width = 0
  for _, icon in ipairs({
    icons.idle,
    icons.working,
    icons.blocked,
    icons.question,
    icons.permission,
    icons.auth,
    icons.done,
    icons.error,
  }) do
    width = math.max(width, vim.fn.strdisplaywidth(icon))
  end
  return width
end

---The status glyph that replaces the separator between a session's name and
---title. Idle sessions and sessions without native status keep the separator.
---@param status? {state: gents.ProgramState, kind?: gents.ProgramKind}
---@param icons gents.Icons
---@param width integer
---@return gents.PickerChunk
local function status_chunk(status, icons, width)
  ---@type string, gents.PickerChunkKind
  local glyph, kind = icons.idle, "separator"
  if status and status.state == "blocked" then
    kind = "status_blocked"
    if status.kind == "question" then
      glyph = icons.question
    elseif status.kind == "permission" then
      glyph = icons.permission
    elseif status.kind == "auth" then
      glyph = icons.auth
    else
      glyph = icons.blocked
    end
  elseif status and status.state == "working" then
    glyph, kind = icons.working, "status_working"
  elseif status and status.state == "done" then
    glyph, kind = icons.done, "status_done"
  elseif status and status.state == "error" then
    glyph, kind = icons.error, "status_error"
  end
  local padding = string.rep(" ", width - vim.fn.strdisplaywidth(glyph))
  return { text = " " .. glyph .. padding .. " ", kind = kind }
end

---@param chunks gents.PickerChunk[]
---@return string
local function chunk_text(chunks)
  ---@type string[]
  local parts = {}
  for _, chunk in ipairs(chunks) do
    parts[#parts + 1] = chunk.text
  end
  return table.concat(parts)
end

---@param item gents.PickerItem<unknown>
---@return string
function M.match_text(item)
  return item.search and item.text .. " " .. item.search or item.text
end

---@param candidates gents.Session[]
---@param current_last? boolean
---@return gents.Session[]
function M.ordered(candidates, current_last)
  local current = current_last and require("gents.session").current()
  ---@type gents.Session[]
  local ordered = vim.list_extend({}, candidates)
  ---@param a gents.Session
  ---@param b gents.Session
  ---@return boolean
  table.sort(ordered, function(a, b)
    if current and (a == current or b == current) then
      return b == current and a ~= current
    end
    return a.last_focus > b.last_focus
  end)

  return ordered
end

---@class gents.SessionColumns
---@field marker integer
---@field label integer
---@field status integer

---@param marker string
---@param label string
---@param columns gents.SessionColumns
---@return string
local function session_label(marker, label, columns)
  return string.rep(" ", columns.marker - vim.fn.strdisplaywidth(marker) + 2)
    .. label
    .. string.rep(" ", columns.label - vim.fn.strdisplaywidth(label))
end

local rex_label = "codex"

---@param panes gents.RexPane[]
---@param icons gents.Icons
---@param columns gents.SessionColumns
---@param outside_only? boolean
---@return gents.PickerItem<gents.Destination>[]
local function rex_items(panes, icons, columns, outside_only)
  ---@type gents.PickerItem<gents.Destination>[]
  local items = {}
  ---@type table<string, integer>
  local counts = {}
  for _, pane in ipairs(panes) do
    if not outside_only or pane.group == 4 then
      local marker = pane.group == 2 and icons.rex_same_tab
        or pane.group == 3 and icons.rex_other_tab
        or icons.rex_other_session
      local search = pane.tab ~= "" and pane.tab or pane.window_id:sub(-8)
      if pane.title and pane.label ~= "" and pane.label ~= "shell" and pane.label ~= pane.title then
        search = search .. " " .. pane.label
      end
      local title = pane.title or (pane.label ~= "" and pane.label or "Untitled")
      ---@type gents.PickerChunk[]
      local chunks = {
        { text = marker, kind = pane.group == 2 and "visible" or "hidden" },
        { text = session_label(marker, rex_label, columns) },
        status_chunk(pane.status, icons, columns.status),
        {
          text = display_title(title),
          kind = title == "Untitled" and "placeholder" or nil,
        },
      }
      if pane.group == 4 then
        chunks[#chunks + 1] = { text = " · ", kind = "separator" }
        chunks[#chunks + 1] = {
          text = pane.workspace ~= "" and pane.workspace or pane.session_id:sub(-8),
          kind = "description",
        }
      end
      if pane.cwd then
        chunks[#chunks + 1] = { text = " · ", kind = "separator" }
        chunks[#chunks + 1] = {
          text = require("gents.rex").clean(vim.fn.fnamemodify(pane.cwd, ":~")),
          kind = "directory",
        }
      end
      local text = chunk_text(chunks)
      counts[text] = (counts[text] or 0) + 1
      items[#items + 1] = {
        text = text,
        search = search,
        data = pane,
        chunks = chunks,
        group = pane.group,
        key = pane.server .. ":" .. pane.id .. ":" .. pane.pid,
      }
    end
  end
  for _, item in ipairs(items) do
    if counts[item.text] > 1 then
      -- Keep the distinguishing ID next to the title, ahead of long paths.
      local chunks = assert(item.chunks)
      table.insert(
        chunks,
        5,
        { text = "  #" .. tostring(item.data.id):sub(-8), kind = "separator" }
      )
      item.text = chunk_text(chunks)
    end
  end
  return items
end

---@class gents.SessionPickerOptions: gents.ScopeOptions
---@field snapshot? gents.rex.Snapshot
---@field external? fun(pane: gents.RexPane, scope: gents.Scope)
---@field select_prompt? string Open a selection-only picker with this prompt.
---@field current_last? boolean List the session under the cursor last, for switching away from it.

---Sessions appear most recently focused first.
---@param candidates gents.Session[]
---@param callback fun(session: gents.Session)
---@param on_place? fun(session: gents.Session, layout: gents.Layout)
---@param opts? gents.SessionPickerOptions
function M.sessions(candidates, callback, on_place, opts)
  local window = require("gents.window")
  local tab = vim.api.nvim_get_current_tabpage()
  local origin = M.origin()
  local ordered = M.ordered(candidates, opts and opts.current_last)
  ---@type gents.PickerItem<gents.Destination>[]
  local items = {}
  ---@type { session: gents.Session, marker: string, visible: boolean, label: string, title: string }[]
  local rows = {}
  local title_width = 0
  local icons = require("gents.config").get().icons
  local snapshot = opts and opts.scope and opts.snapshot
  ---@type gents.SessionColumns
  local columns = { marker = 0, label = 0, status = status_width(icons) }
  if snapshot then
    -- Expanding the scope adds rows without rebuilding the local ones.
    columns.marker = math.max(
      vim.fn.strdisplaywidth(icons.rex_same_tab),
      vim.fn.strdisplaywidth(icons.rex_other_tab),
      vim.fn.strdisplaywidth(icons.rex_other_session)
    )
    columns.label = vim.fn.strdisplaywidth(rex_label)
  end
  for _, session in ipairs(ordered) do
    local visible = window.visible(session, tab)
    local marker = visible and icons.visible or icons.hidden
    local label = session.title and session.tool.name or session.label
    local title = session.title and display_title(session.title) or "Untitled"
    if session.state == "exited" then
      title = title .. "  [exited]"
    end
    rows[#rows + 1] = {
      session = session,
      marker = marker,
      visible = visible,
      label = label,
      title = title,
    }
    columns.marker = math.max(columns.marker, vim.fn.strdisplaywidth(marker))
    columns.label = math.max(columns.label, vim.fn.strdisplaywidth(label))
    title_width = math.max(title_width, vim.fn.strdisplaywidth(title))
  end

  ---@type table<integer, gents.PickerItem<gents.Session>>
  local by_id = {}
  for _, row in ipairs(rows) do
    local session = row.session
    local padding = string.rep(" ", title_width - vim.fn.strdisplaywidth(row.title))
    local directory = vim.fn.fnamemodify(session.cwd, ":~")
    ---@type gents.PickerChunk[]
    local chunks = {
      { text = row.marker, kind = row.visible and "visible" or "hidden" },
      { text = session_label(row.marker, row.label, columns) },
      status_chunk(require("gents.terminal_status").display(session), icons, columns.status),
      { text = row.title, kind = not session.title and "placeholder" or nil },
      { text = padding },
      { text = " · ", kind = "separator" },
      { text = directory, kind = "directory" },
    }
    if not vim.deep_equal(session.cmd, session.tool.cmd) then
      chunks[#chunks + 1] = { text = "  " .. table.concat(session.cmd, " ") }
    end
    ---@type gents.PickerItem<gents.Session>
    local item = { text = chunk_text(chunks), data = session, chunks = chunks }
    if opts and opts.scope then
      item.group, item.key = 1, "nvim:" .. session.id
      item.search = "Neovim"
    end
    items[#items + 1] = item
    by_id[session.id] = item
  end
  if snapshot then
    vim.list_extend(items, rex_items(snapshot.panes, icons, columns))
  end

  ---@param item gents.PickerItem<gents.Destination>
  ---@param action fun(session: gents.Session)
  ---@param allow_external? boolean
  local function select(item, action, allow_external)
    local destination = item.data
    if type(destination.id) == "string" then
      ---@cast destination gents.RexPane
      if not allow_external or not opts or not opts.external then
        vim.notify("gents.nvim: this action requires a Neovim session", vim.log.levels.WARN)
      elseif restore_origin(origin, "session") then
        opts.external(destination, destination.group == 4 and "machine" or "session")
      end
      return
    end
    ---@cast destination gents.Session
    local session = require("gents.session").get(destination.id)
    if session and restore_origin(origin, "session") then
      action(session)
    end
  end

  local prompt = opts and opts.select_prompt
  local default = prompt and "select" or "show"
  ---@type gents.PickerSpec<gents.Destination>
  local spec = {
    title = prompt or "Gents: Sessions",
    items = items,
    default = default,
    actions = {
      [default] = function(item)
        select(item, callback, true)
      end,
    },
  }
  if opts and opts.scope and snapshot then
    spec.scope = opts.scope
    spec.title = opts.scope == "session" and "Gents · This session" or "Gents · This machine"
    spec.expand = function(done)
      require("gents.rex").list("machine", function(result)
        if
          result.server ~= snapshot.server
          or result.session_id ~= snapshot.session_id
          or not result.server
        then
          local reason = result.error or "cannot expand this Rex picker"
          done(nil, "gents.nvim: " .. reason .. ". Reopen it to retry")
          return
        end
        -- Local rows stay in place across a scope change. A block moved
        -- into another session must not appear twice with different targets.
        ---@type table<string, boolean>
        local local_ids = {}
        for _, pane in ipairs(snapshot.panes) do
          if pane.group ~= 4 then
            local_ids[pane.id] = true
          end
        end
        for _, pane in ipairs(result.panes) do
          if pane.group == 4 and local_ids[pane.id] then
            done(nil, "gents.nvim: a Rex pane changed sessions. Reopen the picker to refresh")
            return
          end
        end
        done(
          rex_items(result.panes, icons, columns, true),
          result.partial and "gents.nvim: some Rex sessions could not be checked" or nil
        )
      end)
    end
  end
  if not prompt and #candidates > 0 then
    spec.actions.hide = function(item)
      select(item, function(session)
        window.hide(session, tab)
      end)
    end
    spec.actions.close = function(item)
      select(item, require("gents.session").close)
    end
    for _, layout in ipairs({ "vsplit", "split", "tabnew", "float", "current" }) do
      spec.actions[layout] = function(item)
        select(item, function(session)
          (on_place or window.show)(session, layout)
        end)
      end
    end
  end

  -- Only status glyphs change in place; rows keep their order and identity.
  spec.watch = function(on_change)
    local scheduled, stopped = false, false
    -- Each watcher compares with what it last drew, since another watcher on
    -- the same spec may already have updated the shared chunks.
    ---@type table<integer, gents.PickerChunk>
    local drawn = {}
    for id, item in pairs(by_id) do
      drawn[id] = item.chunks and item.chunks[3]
    end
    local autocmd = vim.api.nvim_create_autocmd("User", {
      pattern = "GentsStatusChanged",
      desc = "Update session picker status glyphs",
      callback = function(ev)
        ---@type gents.StatusChangedEvent
        local data = ev.data
        local item = by_id[data.id]
        local chunks = item and item.chunks
        if not item or not chunks then
          return
        end
        local chunk =
          status_chunk(require("gents.terminal_status").display(item.data), icons, columns.status)
        if vim.deep_equal(drawn[data.id], chunk) then
          return
        end
        drawn[data.id] = chunk
        chunks[3] = chunk
        item.text = chunk_text(chunks)
        if not scheduled then
          scheduled = true
          -- One redraw covers every report from the same PTY read.
          vim.schedule(function()
            scheduled = false
            if not stopped then
              on_change()
            end
          end)
        end
      end,
    })
    return function()
      if not stopped then
        stopped = true
        vim.api.nvim_del_autocmd(autocmd)
      end
    end
  end
  M.open(spec)
end

---@param ctx gents.Context
---@return gents.PickerItem<gents.Part[]>[]
function M.context_items(ctx)
  local render = require("gents.render")
  local providers = require("gents.providers")
  ---@type gents.PickerItem<gents.Part[]>[]
  local items = {}
  ---@type string[]
  local descriptions = {}

  ---@param label string
  ---@param description string
  ---@param source gents.Item[]
  local function add(label, description, source)
    local parts = render.resolve(source, ctx)
    if parts then
      items[#items + 1] = { text = label, preview = render.text(parts, ctx), data = parts }
      descriptions[#items] = description
    end
  end

  local prompts = require("gents.config").get().prompts
  ---@type string[]
  local names = vim.tbl_keys(prompts)
  table.sort(names)
  for _, name in ipairs(names) do
    add(name, "Saved prompt", prompts[name])
  end
  for _, name in ipairs(providers.names()) do
    add(name, assert(providers.get(name)).desc, { name })
  end
  describe_items(items, descriptions)
  return items
end

---@param ctx gents.Context
---@param callback fun(parts: gents.Part[])
---@param prepared? gents.PickerItem<gents.Part[]>[]
function M.context(ctx, callback, prepared)
  local origin = M.origin()
  M.open({
    title = "Gents: Send Context",
    items = prepared or M.context_items(ctx),
    default = "send",
    actions = {
      ---@param item gents.PickerItem<gents.Part[]>
      send = function(item)
        if restore_origin(origin, "context") then
          callback(item.data)
        end
      end,
    },
  })
end

return M
