local M = {}
local shared = require("gents.picker")

-- Only the Snacks surface used by this adapter is described here, so Snacks
-- remains optional and its type definitions are not required by LuaLS.
---@class gents.pickers.SnacksItem
---@field text string
---@field gents_index integer
---@field gents_key? string
---@field gents_group? integer
---@field preview? { text: string }

---@class gents.pickers.SnacksList
---@field view fun(self: gents.pickers.SnacksList, index: integer)
---@field update fun(self: gents.pickers.SnacksList, opts?: { force?: boolean })

---@class gents.pickers.SnacksPicker
---@field closed boolean
---@field title string
---@field opts gents.pickers.SnacksOptions
---@field init_opts? table
---@field iter fun(self: gents.pickers.SnacksPicker): fun(): gents.pickers.SnacksItem, integer
---@field current fun(self: gents.pickers.SnacksPicker): gents.pickers.SnacksItem?
---@field find fun(self: gents.pickers.SnacksPicker, opts: { refresh: boolean, on_done: fun() })
---@field update_titles fun(self: gents.pickers.SnacksPicker)
---@field list gents.pickers.SnacksList
---@field close fun(self: gents.pickers.SnacksPicker)

---@alias gents.pickers.SnacksAction fun(picker: gents.pickers.SnacksPicker, item?: gents.pickers.SnacksItem)
---@alias gents.pickers.SnacksKey { [1]: string, mode: string[], desc: string }
---@alias gents.pickers.SnacksHighlight { [1]: string, [2]?: string }
---@alias gents.pickers.SnacksBinding { [1]: string, [2]: string, [3]: string }
---@alias gents.pickers.SnacksBorderChar string|{ [1]: string, [2]?: string }
---@alias gents.pickers.SnacksBorder string|boolean|gents.pickers.SnacksBorderChar[]

---@class gents.pickers.SnacksWindowOptions
---@field keys table<string, gents.pickers.SnacksKey>
---@field border? gents.pickers.SnacksBorder
---@field min_width? number
---@field max_width? number
---@field footer? gents.pickers.SnacksHighlight[]
---@field footer_pos? "left"|"center"|"right"
---@field footer_keys? boolean

---@class gents.pickers.SnacksLayoutNode
---@field win? string
---@field border? gents.pickers.SnacksBorder
---@field box? "horizontal"|"vertical"
---@field width? number|fun(win: gents.pickers.SnacksMeasure): number?
---@field min_width? number
---@field max_width? number
---@field position? string
---@field [integer] gents.pickers.SnacksLayoutNode

---@class gents.pickers.SnacksMeasure
---@field opts gents.pickers.SnacksLayoutNode
---@field dim fun(self: gents.pickers.SnacksMeasure, parent: { width: number, height: number }): { width: number, height: number }
---@field border_size fun(self: gents.pickers.SnacksMeasure): { left: number, right: number }
---@field parent_size fun(self: gents.pickers.SnacksMeasure): { width: number, height: number }

---@class gents.pickers.SnacksLayout
---@field layout? gents.pickers.SnacksLayoutNode
---@field hidden? string[]
---@field preview? string
---@field config? fun(layout: gents.pickers.SnacksLayout): gents.pickers.SnacksLayout?

---@alias gents.pickers.SnacksLayoutResolver fun(source?: string): gents.pickers.SnacksLayout|string

---@class gents.pickers.SnacksLayoutOptions
---@field layout? gents.pickers.SnacksLayout|string|gents.pickers.SnacksLayoutResolver
---@field layouts? table<string, gents.pickers.SnacksLayout>
---@field source? string

---@class gents.pickers.SnacksOptions: gents.pickers.SnacksLayoutOptions
---@field title string
---@field items gents.pickers.SnacksItem[]
---@field auto_confirm? boolean
---@field show_empty? boolean
---@field sort? {fields: string[]}
---@field format fun(item: gents.pickers.SnacksItem): gents.pickers.SnacksHighlight[]
---@field preview string
---@field confirm string
---@field actions table<string, gents.pickers.SnacksAction>
---@field win { input: gents.pickers.SnacksWindowOptions, list: gents.pickers.SnacksWindowOptions }
---@field config? fun(opts: gents.pickers.SnacksOptions)
---@field on_close? fun(picker: gents.pickers.SnacksPicker)

---@param border? gents.pickers.SnacksBorder
---@return gents.pickers.SnacksBorder
local function footer_border(border)
  if border == true and vim.o.winborder:find(",") then
    border = vim.split(vim.o.winborder, ",", { plain = true })
  end
  if not border or border == "" or border == "none" then
    return "bottom"
  end
  ---@type table<string, gents.pickers.SnacksBorderChar[]>
  local edges = {
    top = { "", "─", "", "", "", "─", "", "" },
    left = { "", "", "", "", "", "─", " ", "│" },
    right = { "", "", "", "│", " ", "─", "", "" },
    hpad = { "", "", "", " ", " ", "─", " ", " " },
  }
  if type(border) == "string" then
    return edges[border] or border
  elseif type(border) ~= "table" then
    return border
  elseif #border == 0 then
    return "bottom"
  end
  local bottom = border[5 % #border + 1]
  if bottom == "" or (type(bottom) == "table" and bottom[1] == "") then
    ---@type gents.pickers.SnacksBorderChar[]
    local expanded = {}
    for i = 1, 8 do
      expanded[i] = border[(i - 1) % #border + 1]
    end
    expanded[6] = "─"
    -- Neovim requires a corner where a side edge meets the new bottom edge.
    for _, side in ipairs({ 4, 8 }) do
      local edge, corner = expanded[side], expanded[side == 4 and 5 or 7]
      local edge_text = type(edge) == "table" and edge[1] or edge
      local corner_text = type(corner) == "table" and corner[1] or corner
      if edge_text ~= "" and corner_text == "" then
        if type(corner) == "table" then
          expanded[side == 4 and 5 or 7] = { " ", corner[2] }
        else
          expanded[side == 4 and 5 or 7] = " "
        end
      end
    end
    return expanded
  end
  return border
end

---@param node? gents.pickers.SnacksLayoutNode
---@param inherited? gents.pickers.SnacksBorder
local function list_border(node, inherited)
  if not node then
    return
  end
  local border = node.border == nil and inherited or node.border
  if node.win == "list" then
    node.border = footer_border(border)
  end
  for _, child in ipairs(node) do
    list_border(child, inherited)
  end
end

---@param layout gents.pickers.SnacksLayout
---@param cells integer
---@param defaults table<string, gents.pickers.SnacksWindowOptions>
local function help_width(layout, cells, defaults)
  local root = layout.layout
  if not root then
    return
  end
  ---@type gents.pickers.SnacksMeasure
  local native = require("snacks.win")
  local available = vim.o.columns
  ---@type table<gents.pickers.SnacksLayoutNode, gents.pickers.SnacksMeasure>
  local windows = {}
  ---@type table<gents.pickers.SnacksLayoutNode, number>
  local minimums = {}

  ---@param node gents.pickers.SnacksLayoutNode
  ---@return gents.pickers.SnacksMeasure
  local function measure(node)
    if not windows[node] then
      local opts = vim.deepcopy(node)
      local inherited = node.win and defaults[node.win] or nil
      if inherited then
        opts.min_width = opts.min_width or inherited.min_width
        opts.max_width = opts.max_width or inherited.max_width
        if opts.border == nil then
          opts.border = inherited.border
        end
      end
      -- Snacks uses the same options-only measurement for its layout boxes.
      local win = setmetatable({ opts = opts }, native)
      ---@cast win gents.pickers.SnacksMeasure
      windows[node] = win
    end
    return windows[node]
  end

  ---@param node gents.pickers.SnacksLayoutNode
  ---@return boolean
  local function included(node)
    return not node.win
      or not (
        vim.list_contains(layout.hidden or {}, node.win)
        or (node.win == "preview" and layout.preview == "main")
      )
  end

  ---@param node gents.pickers.SnacksLayoutNode
  ---@return number? Required outer width, only for the path containing the list.
  local function required(node)
    if not included(node) then
      return
    end
    ---@type number?
    local needed = node.win == "list" and cells or nil
    ---@type gents.pickers.SnacksLayoutNode?
    local target
    for _, child in ipairs(node) do
      local width = required(child)
      if width then
        target, needed = child, width
      end
    end
    if not needed then
      return
    end
    if target and node.box == "horizontal" then
      local width = needed
      while width <= available do
        local fixed, flex, share = 0, 0, 1
        for _, child in ipairs(node) do
          if included(child) then
            local win = measure(child)
            local option = win.opts.width
            local size = 0
            if type(option) == "function" then
              size = option(win) or 0
            elseif type(option) == "number" then
              size = option
            end
            local border = win:border_size()
            local edges = border.left + border.right
            if size > 0 then
              fixed = fixed + win:dim({ width = width, height = vim.o.lines }).width + edges
            else
              flex = flex + 1
              share =
                math.max(share, child == target and needed or (win.opts.min_width or 1) + edges)
            end
          end
        end
        local next_width = math.ceil(fixed + flex * share)
        if next_width <= width then
          break
        end
        width = next_width
      end
      needed = width
    end
    local win = measure(node)
    needed = math.max(needed, win.opts.min_width or 0)
    minimums[node] = needed
    win.opts.min_width = needed
    if win.opts.max_width then
      win.opts.max_width = math.max(win.opts.max_width, needed)
    end
    local border = win:border_size()
    return needed + border.left + border.right
  end

  local total = required(root)
  if not total then
    return
  end
  -- Oversized descendant minima can overflow their allocated share after borders.
  -- On small screens enlarge only the root and let Snacks clip the footer.
  if total <= available then
    for node, minimum in pairs(minimums) do
      node.min_width = minimum
      node.max_width = measure(node).opts.max_width
    end
  end
  local border = measure(root):border_size()
  local limit = math.max(1, available - border.left - border.right)
  root.min_width = math.min(limit, math.max(root.min_width or 0, assert(minimums[root])))
  root.max_width = math.min(limit, math.max(root.max_width or limit, root.min_width))
  if root.position and root.position ~= "float" then
    -- Snacks wraps split roots and carries width, but not their minimum/maximum.
    local original = root.width
    root.width = function(win)
      local width = 0
      if type(original) == "function" then
        width = original(win) or 0
      elseif type(original) == "number" then
        width = original
      end
      local parent = win:parent_size().width
      width = width == 0 and parent or (width < 1 and math.floor(parent * width) or width)
      return math.min(parent, math.max(width, total))
    end
  end
end

---@generic T
---@param sources gents.PickerItem<T>[]
---@return gents.pickers.SnacksItem[]
local function rows(sources)
  ---@type gents.pickers.SnacksItem[]
  local items = {}
  for index, item in ipairs(sources) do
    items[index] = {
      text = shared.match_text(item),
      gents_index = index,
      gents_group = item.group,
      gents_key = item.key,
      preview = item.preview and { text = item.preview } or nil,
    }
  end
  return items
end

---Keep the local rows (including their live native status) while loading.
---Only replace the finder after a successful, still-current expansion.
---@generic T
---@param spec gents.PickerSpec<T>
---@param sources gents.PickerItem<T>[]
---@return gents.pickers.SnacksAction
local function scope_action(spec, sources)
  local expand = assert(spec.expand)
  local machine = spec.scope == "machine"
  local version = 0
  local local_count = #sources
  while local_count > 0 and sources[local_count].group == 4 do
    local_count = local_count - 1
  end
  ---@type string?
  local previous

  return function(picker)
    version = version + 1
    local request = version
    machine = not machine

    ---@param extra? gents.PickerItem<unknown>[]
    ---@param warning? string
    local function refresh(extra, warning)
      if picker.closed or request ~= version then
        return
      end
      if warning then
        vim.notify(warning, vim.log.levels.WARN)
      end
      if not extra then
        machine = false
      end
      picker.title = machine and "Gents · This machine" or "Gents · This session"
      if not extra and #sources == local_count then
        picker:update_titles()
        return
      end

      -- Read the selection now. Typing and cursor movement during discovery
      -- take precedence over the row at the time the key was pressed.
      local current = picker:current()
      if current and current.gents_group ~= 4 then
        previous = current.gents_key
      end
      for i = #sources, local_count + 1, -1 do
        sources[i] = nil
      end
      vim.list_extend(sources, extra or {})
      picker.opts.items = rows(sources)
      picker:find({
        refresh = true,
        on_done = function()
          if picker.closed or request ~= version then
            return
          end
          for item, index in picker:iter() do
            if item.gents_key == previous then
              picker.list:view(index)
              return
            end
          end
          picker.list:view(1)
        end,
      })
    end

    if machine then
      picker.title = "Gents · Checking this machine…"
      picker:update_titles()
      expand(refresh)
    else
      refresh()
    end
  end
end

-- Snacks keeps init_opts (and with it action closures) for resume. Release the
-- captured context on close. Resume always starts a new session-local browse.
---@param picker gents.pickers.SnacksPicker
local function resume(picker)
  vim.schedule(function()
    if not picker.closed then
      picker:close()
      require("gents").pick()
    end
  end)
end

---@generic T
---@param spec gents.PickerSpec<T>
function M.open(spec)
  ---@type boolean, { picker: fun(opts: gents.pickers.SnacksOptions): gents.pickers.SnacksPicker? }
  local ok, snacks = pcall(require, "snacks")
  if not ok then
    vim.notify(
      'gents.nvim: picker = "snacks" requires snacks.nvim; install and configure Snacks with picker.enabled = true',
      vim.log.levels.ERROR
    )
    return
  end

  ---@type gents.PickerItem<unknown>[]
  local sources = vim.list_extend({}, spec.items)
  local items = rows(sources)
  ---@type table<string, gents.pickers.SnacksAction>
  local actions = {}
  ---@type table<string, gents.pickers.SnacksKey>
  local keys = {}
  ---@type table<string, string>
  local labels = { new = "start", show = "show", run = "run", send = "send" }
  ---@type gents.pickers.SnacksBinding[]
  local bindings = {
    { spec.default, "<CR>", labels[spec.default] or spec.default },
    { "vsplit", "<C-v>", "vsplit" },
    { "split", "<C-x>", "split" },
    { "tabnew", "<C-t>", "tab" },
    { "float", "<C-f>", "float" },
    { "current", "<C-CR>", "here" },
    { "edit_args", "<C-e>", "args" },
    { "hide", "<C-h>", "hide" },
    { "close", "<C-d>", "close" },
    { "scope", "<A-a>", "scope" },
  }
  ---@param item gents.pickers.SnacksItem
  ---@return gents.PickerItem<unknown>?
  local function source_for(item)
    local source = sources[item.gents_index]
    if source and source.key == item.gents_key then
      return source
    end
  end
  if spec.expand then
    actions.gents_scope = scope_action(spec, sources)
  end
  for name, action in pairs(spec.actions) do
    local id = "gents_" .. name
    actions[id] = function(picker, item)
      local source = item and source_for(item)
      if not source or picker.closed then
        return
      end
      picker:close()
      vim.schedule(function()
        action(source)
      end)
    end
  end
  ---@type gents.pickers.SnacksHighlight[]
  local footer = {}
  local help = require("gents.config").get().picker_help
  for _, binding in ipairs(bindings) do
    local name, key, label = binding[1], binding[2], binding[3]
    if actions["gents_" .. name] then
      keys[key] = { "gents_" .. name, mode = { "n", "i" }, desc = label }
      if help and key ~= "<CR>" then
        if #footer > 0 then
          footer[#footer + 1] = { " ", "SnacksFooter" }
        end
        footer[#footer + 1] = { " " .. key:sub(2, -2):gsub("CR", "Ent") .. " ", "SnacksFooterKey" }
        footer[#footer + 1] = { " " .. label .. " ", "SnacksFooterDesc" }
      end
    end
  end
  if #footer > 0 then
    table.insert(footer, 1, { " ", "SnacksFooter" })
    footer[#footer + 1] = { " ", "SnacksFooter" }
  end
  ---@type string[]
  local hints = {}
  for _, chunk in ipairs(footer) do
    hints[#hints + 1] = chunk[1]
  end
  local footer_width = vim.fn.strdisplaywidth(table.concat(hints)) + 2
  ---@type fun()?
  local stop
  local picker = snacks.picker({
    title = spec.title,
    items = items,
    auto_confirm = false,
    show_empty = spec.scope ~= nil,
    sort = spec.scope and { fields = { "gents_group", "score:desc", "idx" } } or nil,
    format = function(item)
      local source = source_for(item)
      if not source then
        return {}
      end
      if not source.chunks then
        return { { source.text, source.hl } }
      end
      ---@type gents.pickers.SnacksHighlight[]
      local chunks = {}
      for _, chunk in ipairs(source.chunks) do
        chunks[#chunks + 1] = {
          chunk.text,
          chunk.kind and shared.chunk_highlights[chunk.kind] or source.hl,
        }
      end
      return chunks
    end,
    preview = "preview",
    confirm = "gents_" .. spec.default,
    actions = actions,
    config = function(opts)
      local on_close = opts.on_close
      opts.on_close = function(closed)
        closed.init_opts =
          { title = "Gents", items = {}, show_empty = true, auto_confirm = false, on_show = resume }
        if stop then
          stop()
        end
        if on_close then
          on_close(closed)
        end
      end
      ---@type gents.pickers.SnacksLayoutOptions
      local original = { layout = opts.layout, layouts = opts.layouts, source = opts.source }
      opts.layout = function()
        ---@type { layout: fun(opts: gents.pickers.SnacksLayoutOptions): gents.pickers.SnacksLayout }
        local config = require("snacks.picker.config")
        local layout = vim.deepcopy(config.layout(original))
        if #footer > 0 then
          list_border(layout.layout, opts.win.list.border)
          help_width(layout, footer_width, opts.win)
        end
        -- The original layout callback has already run during resolution.
        layout.config = nil
        return layout
      end
    end,
    win = {
      input = { keys = keys },
      list = {
        keys = keys,
        footer = #footer > 0 and footer or nil,
        footer_pos = "center",
        footer_keys = false,
      },
    },
  })
  if picker and spec.watch then
    stop = spec.watch(function()
      if picker.closed then
        return
      end
      -- Matching uses the new text from the next query change; redraw now.
      for index, item in ipairs(sources) do
        picker.opts.items[index].text = shared.match_text(item)
      end
      picker.list:update({ force = true })
    end)
  end
end

return M
