local M = {}

-- Only the mini.pick surface used by this adapter is described here, so
-- mini.pick remains optional and its type definitions are not required by LuaLS.
---@class gents.pickers.MiniItem
---@field text string
---@field gents_index integer

---@class gents.pickers.MiniMapping
---@field char string
---@field func fun(): boolean?

---@alias gents.pickers.MiniMappings table<string, string|gents.pickers.MiniMapping>

---@class gents.pickers.MiniSource
---@field name string
---@field items gents.pickers.MiniItem[]
---@field show fun(buf: integer, items: gents.pickers.MiniItem[], query: string[])
---@field choose fun(item: gents.pickers.MiniItem): boolean?

---@class gents.pickers.MiniOptions
---@field source gents.pickers.MiniSource
---@field mappings gents.pickers.MiniMappings

---@class gents.pickers.MiniPick
---@field config { mappings: gents.pickers.MiniMappings }
---@field start fun(opts: gents.pickers.MiniOptions)
---@field default_show fun(buf: integer, items: gents.pickers.MiniItem[], query: string[])
---@field get_picker_matches fun(): { all?: gents.pickers.MiniItem[], current?: gents.pickers.MiniItem }?
---@field get_picker_state fun(): { windows: { target: integer } }?
---@field is_picker_active fun(): boolean
---@field get_picker_items fun(): gents.pickers.MiniItem[]?
---@field get_querytick fun(): number
---@field refresh fun()
---@field set_picker_items fun(items: gents.pickers.MiniItem[])

---Built-in mini.pick placement actions replaced by gents.nvim placement, keyed
---by the gents.nvim action that takes over their key.
---@type table<string, string>
local native = {
  vsplit = "choose_in_vsplit",
  split = "choose_in_split",
  tabnew = "choose_in_tabpage",
}

---Adapter actions in binding order: gents.nvim action, the mapping name shown
---in the info view, and the key for actions without a mini.pick counterpart.
---Names carry a prefix so they never replace a user's own custom mappings.
---@type { [1]: string, [2]: string, [3]?: string }[]
local bindings = {
  { "vsplit", "gents_open_in_vsplit" },
  { "split", "gents_open_in_split" },
  { "tabnew", "gents_open_in_tabpage" },
  { "float", "gents_open_in_float", "<M-f>" },
  { "current", "gents_open_here", "<C-CR>" },
  { "edit_args", "gents_edit_command", "<C-e>" },
  { "hide", "gents_hide_session", "<M-h>" },
  { "close", "gents_close_session", "<C-d>" },
}

local namespace = vim.api.nvim_create_namespace("gents.pickers.mini")

---mini.pick must be set up before use, as its integration guide recommends.
---@return gents.pickers.MiniPick?
function M.instance()
  ---@type gents.pickers.MiniPick?
  local mini = rawget(_G, "MiniPick")
  return mini
end

---The window an active mini.pick picker returns to. A menu requested from a
---mini.pick action returns there rather than to the picker window.
---@return integer?
function M.origin()
  local mini = M.instance()
  if mini and mini.is_picker_active() then
    local state = mini.get_picker_state()
    return state and state.windows.target
  end
  return nil
end

---@param key string
---@return string
local function termcodes(key)
  return vim.api.nvim_replace_termcodes(key, true, true, true)
end

---@param mapping string|gents.pickers.MiniMapping
---@return string
local function mapping_key(mapping)
  if type(mapping) == "string" then
    return mapping
  end
  return mapping.char
end

---The mappings mini.pick resolves for a picker started from the current buffer.
---@param mini gents.pickers.MiniPick
---@return gents.pickers.MiniMappings
local function configured_mappings(mini)
  ---@type { mappings?: gents.pickers.MiniMappings }?
  local buffer = vim.b.minipick_config
  return vim.tbl_deep_extend("force", mini.config.mappings, buffer and buffer.mappings or {})
end

---@param text string
---@return integer Byte length of text as MiniPick.default_show renders it.
local function rendered_length(text)
  local rendered =
    text:gsub("%z", "│"):gsub("[\r\n]", " "):gsub("\t", string.rep(" ", vim.o.tabstop))
  return #rendered
end

---@generic T
---@param spec gents.PickerSpec<T>
function M.open(spec)
  local mini = M.instance()
  if not mini then
    vim.notify(
      'gents.nvim: picker = "mini" requires mini.pick; install mini.nvim or mini.pick and call require("mini.pick").setup()',
      vim.log.levels.ERROR
    )
    return
  end
  if mini.is_picker_active() then
    -- Like MiniPick.ui_select, wait for the active picker instead of interrupting it.
    vim.api.nvim_create_autocmd("User", {
      pattern = "MiniPickStop",
      once = true,
      callback = vim.schedule_wrap(function()
        M.open(spec)
      end),
    })
    return
  end

  local shared = require("gents.picker")
  ---@type gents.pickers.MiniItem[]
  local items = {}
  for index, item in ipairs(spec.items) do
    items[index] = { text = shared.match_text(item), gents_index = index }
  end
  ---@type { action: string, index: integer }?
  local pending

  ---@param action string
  ---@param item? gents.pickers.MiniItem
  local function request(action, item)
    if item then
      pending = { action = action, index = item.gents_index }
    end
  end

  -- Keys used by the configured mini.pick mappings stay theirs, except the
  -- placement actions that gents.nvim provides itself.
  local configured = configured_mappings(mini)
  ---@type table<string, boolean>
  local rerouted = {}
  for _, name in pairs(native) do
    rerouted[name] = true
  end
  ---@type table<string, boolean>
  local taken = {}
  for name, mapping in pairs(configured) do
    if not rerouted[name] then
      taken[termcodes(mapping_key(mapping))] = true
    end
  end
  -- Menus act on one row and have no preview, so marking and previews are off.
  ---@type gents.pickers.MiniMappings
  local mappings = {
    choose_in_split = "",
    choose_in_tabpage = "",
    choose_in_vsplit = "",
    choose_marked = "",
    mark = "",
    mark_all = "",
    refine_marked = "",
    toggle_preview = "",
  }
  for _, binding in ipairs(bindings) do
    local action, name = binding[1], binding[2]
    local char = binding[3]
    if not char then
      local placement = configured[assert(native[action])]
      char = type(placement) == "string" and placement or ""
    end
    local key = termcodes(char)
    if spec.actions[action] and key ~= "" and not taken[key] then
      taken[key] = true
      mappings[name] = {
        char = char,
        func = function()
          local matches = mini.get_picker_matches()
          request(action, matches and matches.current)
          return true
        end,
      }
    end
  end

  -- start() blocks until the picker stops, so updates apply only meanwhile.
  -- Replacing mini.pick's items rematches, possibly asynchronously, and moves
  -- the cursor to the first row. A status update therefore only repaints the
  -- rows from these items, keeping the matches and the current row. The new
  -- text reaches mini.pick once the query changes, which resets the cursor.
  ---@type number? Query tick when the shown text first differed from mini.pick's.
  local stale
  local stop = spec.watch
    and spec.watch(function()
      if not mini.is_picker_active() then
        return
      end
      for index, item in ipairs(spec.items) do
        items[index].text = shared.match_text(item)
      end
      stale = stale or mini.get_querytick()
      mini.refresh()
    end)
  local function replace()
    -- The tick also changes when edits return the query to the same text.
    if not stale or not mini.is_picker_active() or mini.get_querytick() == stale then
      return
    end
    stale = nil
    -- Keep any refined subset of the items.
    ---@type gents.pickers.MiniItem[]
    local current = {}
    for _, item in ipairs(mini.get_picker_items() or {}) do
      current[#current + 1] = items[item.gents_index]
    end
    mini.set_picker_items(current)
  end
  local matched = stop
    and vim.api.nvim_create_autocmd("User", {
      pattern = "MiniPickMatch",
      desc = "Match updated session status glyphs after a query change",
      callback = function()
        -- The event can fire inside mini.pick's coroutines, so act after it.
        if stale then
          vim.schedule(replace)
        end
      end,
    })
  local ok, err = pcall(mini.start, {
    source = {
      name = spec.title,
      items = items,
      show = function(buf, shown, query)
        -- Draw the latest labels without the extra terms used for matching.
        ---@type gents.pickers.MiniItem[]
        local current = {}
        for index, item in ipairs(shown) do
          local source = spec.items[item.gents_index]
          current[index] = { text = source.text, gents_index = item.gents_index }
        end
        mini.default_show(buf, current, query)
        vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
        for row, item in ipairs(current) do
          local source = spec.items[item.gents_index]
          local col = 0
          for _, chunk in ipairs(source.chunks or { { text = source.text } }) do
            local length = rendered_length(chunk.text)
            local group = chunk.kind and shared.chunk_highlights[chunk.kind] or source.hl
            if group and length > 0 then
              pcall(vim.api.nvim_buf_set_extmark, buf, namespace, row - 1, col, {
                end_col = col + length,
                hl_group = group,
                -- Below mini.pick's match, current, and marked highlights.
                priority = 100,
              })
            end
            col = col + length
          end
        end
      end,
      choose = function(item)
        request(spec.default, item)
      end,
    },
    mappings = mappings,
  })
  if stop then
    stop()
  end
  if matched then
    vim.api.nvim_del_autocmd(matched)
  end
  if not ok then
    error(err, 0)
  end
  -- mini.pick has restored the target window once start() returns.
  if pending then
    local action = assert(spec.actions[pending.action])
    action(spec.items[pending.index])
  end
end

return M
