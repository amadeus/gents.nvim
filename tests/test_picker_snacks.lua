local test = require("mini.test")
local T = test.new_set()
if not vim.env.SNACKS_DIR then
  return T
end

-- The optional integration uses this small surface of the real Snacks API.
---@class gents.test.SnacksWindow
---@field win { win?: integer }

---@class gents.test.SnacksList: gents.test.SnacksWindow
---@field count fun(self: gents.test.SnacksList): integer
---@field get fun(self: gents.test.SnacksList, index: integer): gents.pickers.SnacksItem?
---@field move fun(self: gents.test.SnacksList, to: integer, absolute?: boolean, render?: boolean)
---@field current fun(self: gents.test.SnacksList): gents.pickers.SnacksItem?

---@class gents.test.SnacksInput: gents.test.SnacksWindow
---@field filter {pattern: string}
---@field set fun(self: gents.test.SnacksInput, pattern: string)

---@class gents.test.SnacksPicker
---@field title string
---@field shown boolean
---@field closed boolean
---@field input gents.test.SnacksInput
---@field list gents.test.SnacksList
---@field preview gents.test.SnacksWindow
---@field opts gents.pickers.SnacksOptions
---@field close fun(self: gents.test.SnacksPicker)
---@field find fun(self: gents.test.SnacksPicker, opts: { refresh: boolean })
---@field is_active fun(self: gents.test.SnacksPicker): boolean

---@class gents.test.SnacksLayoutNode: gents.pickers.SnacksLayoutNode
---@field box? string
---@field width? number
---@field min_width? integer
---@field height? number
---@field backdrop? boolean
---@field [integer] gents.test.SnacksLayoutNode

---@class gents.test.SnacksLayout
---@field preset? string
---@field layout? gents.test.SnacksLayoutNode
---@field config? fun(opts: gents.test.SnacksLayout)

---@class gents.test.SnacksPickerConfig
---@field layout? gents.test.SnacksLayout|fun(): gents.test.SnacksLayout
---@field win? { list: { footer_keys?: boolean, min_width?: integer, max_width?: integer } }

vim.opt.runtimepath:append(vim.env.SNACKS_DIR)
---@type { setup: fun(opts: { picker: { enabled: boolean, ui_select: boolean } }), picker: { get: fun(): gents.test.SnacksPicker[] }, config: { picker: gents.test.SnacksPickerConfig } }
local snacks = require("snacks")
snacks.setup({ picker = { enabled = true, ui_select = false } })

local H = require("tests.helpers")
local original_input = vim.ui.input
local original_layout = snacks.config.picker.layout
local original_win = snacks.config.picker.win
local original_columns = vim.o.columns
local original_winborder = vim.o.winborder

T = test.new_set({
  hooks = {
    pre_case = function()
      H.reset()
      require("gents").setup({ picker = "snacks" })
      require("gents.config").get().tools = {
        cat = { name = "cat", cmd = { "cat" } },
      }
    end,
    post_case = function()
      for _, picker in ipairs(snacks.picker.get()) do
        picker:close()
      end
      vim.wait(20)
      vim.ui.input = original_input
      snacks.config.picker.layout = original_layout
      snacks.config.picker.win = original_win
      vim.o.columns = original_columns
      vim.o.winborder = original_winborder
      H.reset()
    end,
  },
})

---@return gents.test.SnacksPicker
local function current_picker()
  local picker = assert(snacks.picker.get()[1])
  H.wait(function()
    return picker.shown and picker.list:count() > 0
  end)
  return picker
end

---@param picker gents.test.SnacksPicker
---@param key string
---@param mode string
---@param win "input"|"list"
local function press(picker, key, mode, win)
  vim.api.nvim_set_current_win(assert(picker[win].win.win))
  local mapping = vim.fn.maparg(key, mode, false, true)
  local callback = mapping.callback
  assert(type(callback) == "function")
  callback()
  H.wait(function()
    return picker.closed
  end)
  -- Adapter actions run after Snacks finishes closing its windows.
  vim.wait(20)
end

---@param callback fun(opts: vim.ui.input.Opts?, on_confirm: fun(input?: string))
local function set_input(callback)
  vim.ui.input = callback
end

---@param picker gents.test.SnacksPicker
---@return gents.pickers.SnacksHighlight[]
local function footer_chunks(picker)
  ---@type gents.pickers.SnacksHighlight[]
  local footer = vim.api.nvim_win_get_config(assert(picker.list.win.win)).footer or {}
  return footer
end

---@param picker gents.test.SnacksPicker
---@return string
local function footer_text(picker)
  ---@type string[]
  local text = {}
  for _, chunk in ipairs(footer_chunks(picker)) do
    text[#text + 1] = chunk[1]
  end
  return table.concat(text)
end

T["Snacks shows other-tab sessions as hidden with their titles and preserves selection"] = function()
  local session = H.new({ label = "review" })
  session.title = "Investigate flaky tests"
  local session_tab = vim.api.nvim_get_current_tabpage()
  vim.cmd.tabnew()
  require("gents").pick()
  local picker = current_picker()
  local item = picker.opts.items[1]
  local directory = vim.fn.fnamemodify(session.cwd, ":~")
  local text = "○  cat · Investigate flaky tests · " .. directory
  test.expect.equality(item.text, text)
  test.expect.equality(picker.opts.format(item), {
    { "○", "GentsPickerHidden" },
    { "  cat" },
    { " · ", "GentsPickerSeparator" },
    { "Investigate flaky tests" },
    { "" },
    { " · ", "GentsPickerSeparator" },
    { directory, "GentsPickerDirectory" },
  })
  local buf = vim.api.nvim_win_get_buf(assert(picker.list.win.win))
  ---@type { [1]: integer, [2]: integer, [3]: integer, [4]: { hl_group?: string, end_col?: integer, end_row?: integer } }[]
  local marks = vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })
  local directory_highlighted, marker_highlighted = false, false
  local separators_highlighted = 0
  for _, mark in ipairs(marks) do
    local details = mark[4]
    if
      details.hl_group == "GentsPickerDirectory"
      or details.hl_group == "GentsPickerHidden"
      or details.hl_group == "GentsPickerSeparator"
    then
      local highlighted = vim.api.nvim_buf_get_text(
        buf,
        mark[2],
        mark[3],
        assert(details.end_row),
        assert(details.end_col),
        {}
      )
      if details.hl_group == "GentsPickerHidden" then
        test.expect.equality(highlighted, { "○" })
        marker_highlighted = true
      elseif details.hl_group == "GentsPickerSeparator" then
        test.expect.equality(highlighted, { " · " })
        separators_highlighted = separators_highlighted + 1
      else
        test.expect.equality(highlighted, { directory })
        directory_highlighted = true
      end
    end
  end
  test.expect.equality(directory_highlighted, true)
  test.expect.equality(marker_highlighted, true)
  test.expect.equality(separators_highlighted, 2)
  picker.input:set("no-such-session-or-directory")
  picker:find({ refresh = false })
  H.wait(function()
    return not picker:is_active() and picker.list:count() == 0
  end)
  picker.input:set(directory)
  picker:find({ refresh = false })
  H.wait(function()
    return not picker:is_active() and picker.list:count() == 1
  end)
  press(picker, "<CR>", "i", "input")
  test.expect.equality(require("gents").current(), session)
  test.expect.equality(session.label, "review")
  test.expect.equality(vim.api.nvim_get_current_tabpage(), session_tab)
end

T["Snacks updates status glyphs while open and keeps the current row"] = function()
  local first, second = H.new(), H.new()
  require("gents").pick()
  local picker = current_picker()
  local buf = vim.api.nvim_win_get_buf(assert(picker.list.win.win))
  picker.list:move(2, true)
  local selected = assert(picker.list:current())
  test.expect.equality(
    picker.opts.items[selected.gents_index].text:find(" · ", 1, true) ~= nil,
    true
  )

  local status = require("gents.terminal_status")
  status.receive(first, "\027]7501;state=working")
  status.receive(second, "\027]7501;state=blocked:kind=question")
  ---@param glyph string
  ---@return boolean
  local function shown(glyph)
    for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if line:find(" " .. glyph .. " ", 1, true) then
        return true
      end
    end
    return false
  end
  H.wait(function()
    return shown("⋯") and shown("?")
  end)
  test.expect.equality(rawequal(picker.list:current(), selected), true)
  test.expect.equality(
    picker.opts.items[selected.gents_index].text:find(" ? ", 1, true) ~= nil,
    true
  )
  test.expect.equality(
    picker.opts.format(picker.opts.items[1])[3],
    { " ⋯ ", "GentsPickerWorking" }
  )

  picker:close()
  H.wait(function()
    return picker.closed
  end)
  test.expect.equality(
    vim.api.nvim_get_autocmds({ event = "User", pattern = "GentsStatusChanged" }),
    {}
  )
end

T["Snacks explicit placement"] = test.new_set({
  parametrize = {
    { "input", "i", "<C-CR>", "current" },
    { "list", "n", "<C-CR>", "current" },
    { "input", "i", "<C-f>", "float" },
    { "list", "n", "<C-f>", "float" },
  },
}, {
  ---@param from "input"|"list"
  ---@param mode "i"|"n"
  ---@param key string
  ---@param layout string
  ["uses the invoking tab and preserves the session view in another tab"] = function(
    from,
    mode,
    key,
    layout
  )
    local session = H.new()
    local win = vim.api.nvim_get_current_win()
    vim.cmd.tabnew()
    local origin, tab = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage()
    require("gents").pick()
    press(current_picker(), key, mode, from)
    test.expect.equality(vim.api.nvim_get_current_win() == origin, layout == "current")
    test.expect.equality(vim.api.nvim_get_current_tabpage(), tab)
    test.expect.equality(vim.api.nvim_get_current_buf(), session.buf)
    if layout == "float" then
      test.expect.equality(vim.api.nvim_win_get_config(0).relative, "editor")
      test.expect.equality(vim.api.nvim_win_get_buf(origin) == session.buf, false)
    end
    test.expect.equality(vim.api.nvim_win_get_buf(win), session.buf)
    test.expect.equality(#vim.fn.win_findbuf(session.buf), 2)
    test.expect.equality(require("gents").sessions(), { session })
    test.expect.equality(vim.fn.jobwait({ session.job }, 0), { -1 })
  end,
})

T["built-in tool shortcuts"] = test.new_set({
  parametrize = {
    { "<CR>", "botright vsplit" },
    { "<C-v>", "vsplit" },
    { "<C-x>", "split" },
    { "<C-t>", "tabnew" },
    { "<C-f>", "float" },
    { "<C-CR>", "current" },
    { "<C-e>", "botright vsplit" },
  },
}, {
  ---@param key string
  ---@param layout string
  ["launch a real session from input and list mappings"] = function(key, layout)
    if layout == "float" then
      require("gents.config").get().float = {
        width = 0.5,
        height = 0.25,
        row = 1,
        col = 2,
        border = "single",
      }
    end
    ---@type { [1]: "input"|"list", [2]: "i"|"n" }[]
    local windows = { { "input", "i" }, { "list", "n" } }
    for _, from in ipairs(windows) do
      local origin, tab = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage()
      set_input(function(opts, callback)
        test.expect.equality(assert(opts).default, "cat ")
        callback("cat -u")
      end)
      require("gents").new()
      press(current_picker(), key, from[2], from[1])
      local session = assert(require("gents").current())
      test.expect.equality(vim.api.nvim_get_current_win() == origin, layout == "current")
      test.expect.equality(vim.api.nvim_get_current_tabpage() == tab, layout ~= "tabnew")
      test.expect.equality(session.cmd, key == "<C-e>" and { "cat", "-u" } or { "cat" })
      test.expect.equality(vim.fn.jobwait({ session.job }, 0), { -1 })
      if layout == "float" then
        local config = vim.api.nvim_win_get_config(0)
        test.expect.equality(config.relative, "editor")
        test.expect.equality(config.width, math.floor(vim.o.columns * 0.5))
        test.expect.equality(config.height, math.floor(vim.o.lines * 0.25))
        test.expect.equality({ config.row, config.col }, { 1, 2 })
        test.expect.equality(
          config.border,
          { "┌", "─", "┐", "│", "┘", "─", "└", "│" }
        )
      end
      require("gents").close(session.id)
    end
  end,
})

T["built-in session shortcuts"] = test.new_set({
  parametrize = {
    { "<CR>", "botright vsplit" },
    { "<C-v>", "vsplit" },
    { "<C-x>", "split" },
    { "<C-t>", "tabnew" },
    { "<C-f>", "float" },
    { "<C-CR>", "current" },
    { "<C-h>", "hide" },
    { "<C-d>", "close" },
  },
}, {
  ---@param key string
  ---@param action string
  ["show hide or close a real session through both windows"] = function(key, action)
    ---@type { [1]: "input"|"list", [2]: "i"|"n" }[]
    local windows = { { "input", "i" }, { "list", "n" } }
    for _, from in ipairs(windows) do
      local session = H.new()
      if action ~= "hide" then
        require("gents").hide(session.id)
      end
      local origin, tab = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_tabpage()
      require("gents").pick()
      local picker = current_picker()
      if action == "hide" then
        test.expect.equality(picker.opts.format(picker.opts.items[1]), {
          { "●", "GentsPickerVisible" },
          { "  " .. session.label },
          { " · ", "GentsPickerSeparator" },
          { "Untitled", "GentsPickerPlaceholder" },
          { "" },
          { " · ", "GentsPickerSeparator" },
          { vim.fn.fnamemodify(session.cwd, ":~"), "GentsPickerDirectory" },
        })
      end
      press(picker, key, from[2], from[1])
      if action == "close" then
        test.expect.equality(require("gents.session").get(session.id), nil)
        H.wait(function()
          return not vim.api.nvim_buf_is_valid(session.buf)
        end)
      elseif action == "hide" then
        test.expect.equality(vim.fn.win_findbuf(session.buf), {})
        test.expect.equality(vim.fn.jobwait({ session.job }, 0), { -1 })
      else
        test.expect.equality(vim.api.nvim_get_current_buf(), session.buf)
        test.expect.equality(vim.api.nvim_get_current_win() == origin, action == "current")
        test.expect.equality(vim.api.nvim_get_current_tabpage() == tab, action ~= "tabnew")
        if action == "float" then
          test.expect.equality(vim.api.nvim_win_get_config(0).relative, "editor")
        end
      end
      if action ~= "close" then
        require("gents").close(session.id)
      end
    end
  end,
})

T["actions ordering"] = test.new_set({
  parametrize = {
    { "empty", { "new", "send" } },
    { "session", { "focus", "hide", "toggle", "close", "pick", "send", "new" } },
    { "editor", { "send", "toggle", "focus", "pick", "hide", "close", "new" } },
  },
}, {
  ---@param context string
  ---@param expected string[]
  ["preserves context order in the visible Snacks list"] = function(context, expected)
    if context ~= "empty" then
      local session = H.new()
      if context == "editor" then
        require("gents").hide(session.id)
      end
    end
    require("gents").actions()
    local picker = current_picker()
    H.wait(function()
      return not picker:is_active()
    end)
    ---@type string[]
    local names = {}
    for index = 1, picker.list:count() do
      local item = assert(picker.list:get(index))
      names[#names + 1] = assert(item.text:match("^(%w+)"))
    end
    test.expect.equality(names, expected)
  end,
})

T["actions picker runs the chosen command in the invoking window"] = function()
  local origin = vim.api.nvim_get_current_win()
  local session = H.new()
  require("gents").hide(session.id)
  require("gents").actions()
  local picker = current_picker()
  test.expect.equality(picker.opts.title, "Gents: Actions")
  test.expect.equality(picker.opts.confirm, "gents_run")
  test.expect.equality(picker.opts.items[1].text, "send   · Pick context to send to a session")
  test.expect.equality(picker.opts.format(picker.opts.items[1]), {
    { "send  " },
    { " · ", "GentsPickerSeparator" },
    { "Pick context to send to a session", "GentsPickerDescription" },
  })
  picker.input:set("and kill")
  picker:find({ refresh = false })
  H.wait(function()
    return not picker:is_active() and picker.list:count() == 1
  end)
  press(picker, "<CR>", "i", "input")
  test.expect.equality(require("gents.session").get(session.id), nil)
  test.expect.equality(vim.api.nvim_get_current_win(), origin)
end

T["send target float shortcut"] = test.new_set({ parametrize = { { true }, { false } } }, {
  ---@param focus boolean
  ["delivers context and honors focus after closing the picker"] = function(focus)
    local gents = require("gents")
    local origin = vim.api.nvim_get_current_win()
    local source = vim.api.nvim_get_current_buf()
    local selected = H.new({
      cmd = { "sh", "-c", "printf '1\\n2\\n3\\n4\\n5\\n6\\n'; exec cat" },
    })
    gents.hide(selected.id)
    local other = H.new()
    gents.hide(other.id)
    vim.api.nvim_set_current_win(origin)
    gents.send({ { text = "Context from the float shortcut" } }, { focus = focus })
    local picker = current_picker()
    -- The other session was focused last. Select the older target explicitly.
    picker.list:move(2, true)
    test.expect.equality(assert(picker.list:current()).gents_index, 2)
    press(picker, "<C-f>", "i", "input")
    local destination = assert(vim.fn.win_findbuf(selected.buf)[1])
    test.expect.equality(vim.api.nvim_get_current_win(), focus and destination or origin)
    test.expect.equality(vim.api.nvim_get_current_buf(), focus and selected.buf or source)
    test.expect.equality(vim.api.nvim_win_get_config(destination).relative, "editor")
    H.wait(function()
      local text = table.concat(vim.api.nvim_buf_get_lines(selected.buf, 0, -1, false), "\n")
      return text:find("Context from the float shortcut", 1, true) ~= nil
    end)
    test.expect.equality(vim.api.nvim_get_current_win(), focus and destination or origin)
  end,
})

T["context picker preserves previews and closes before sending the selected parts"] = function()
  local origin = vim.api.nvim_get_current_win()
  local parts = { { text = "Explain this" } }
  require("gents.config").get().prompts = { buffer = parts }
  ---@type gents.Part[]?
  local received
  ---@type boolean?
  local closed_before_action
  require("gents.picker").context(require("gents.context").capture(), function(selected)
    received = selected
    closed_before_action = #snacks.picker.get() == 0
  end)
  local picker = current_picker()
  test.expect.equality(picker.opts.confirm, "gents_send")
  local item = picker.opts.items[1]
  local chunks = picker.opts.format(item)
  test.expect.equality(vim.trim(chunks[1][1]), "buffer")
  test.expect.equality(chunks[2], { " · ", "GentsPickerSeparator" })
  test.expect.equality(chunks[3], { "Saved prompt", "GentsPickerDescription" })
  test.expect.equality(item.text, chunks[1][1] .. " · Saved prompt")
  test.expect.equality(item.preview, { text = "Explain this" })
  picker.input:set("Copy entire buffer text")
  picker:find({ refresh = false })
  H.wait(function()
    return not picker:is_active() and picker.list:count() == 1
  end)
  picker.input:set("Saved prompt")
  picker:find({ refresh = false })
  H.wait(function()
    return not picker:is_active() and picker.list:count() == 1
  end)
  press(picker, "<CR>", "n", "list")
  test.expect.equality(received, parts)
  test.expect.equality(closed_before_action, true)
  test.expect.equality(vim.api.nvim_get_current_win(), origin)
end

T["item formatting preserves the suggested highlight"] = function()
  require("gents.picker").open({
    title = "Highlighted item",
    items = { { text = "Missing tool", data = 1, hl = "Comment" } },
    default = "new",
    actions = { new = function() end },
  })
  local picker = current_picker()
  test.expect.equality(picker.opts.format(picker.opts.items[1]), { { "Missing tool", "Comment" } })
  test.expect.equality(picker.opts.actions.gents_vsplit, nil)
end

T["chunk formatting preserves plain highlights and returns fresh arrays"] = function()
  ---@type gents.PickerChunk[]
  local chunks = {
    { text = "v", kind = "visible" },
    { text = "  Example  " },
    { text = "/tmp/project", kind = "directory" },
    { text = "  custom args" },
  }
  local original = vim.deepcopy(chunks)
  require("gents.picker").open({
    title = "Styled item",
    items = {
      { text = "v  Example  /tmp/project  custom args", data = 1, hl = "Comment", chunks = chunks },
    },
    default = "show",
    actions = { show = function() end },
  })
  local picker = current_picker()
  local item = picker.opts.items[1]
  local expected = {
    { "v", "GentsPickerVisible" },
    { "  Example  ", "Comment" },
    { "/tmp/project", "GentsPickerDirectory" },
    { "  custom args", "Comment" },
  }
  local formatted = picker.opts.format(item)
  test.expect.equality(formatted, expected)
  -- Snacks may trim or resolve the returned chunks while rendering a row.
  formatted[1][1] = "changed"
  table.remove(formatted)
  test.expect.equality(picker.opts.format(item), expected)
  test.expect.equality(chunks, original)
end

T["binding footer"] = test.new_set({
  parametrize = {
    { "tools" },
    { "sessions" },
    { "actions" },
    { "context" },
    { "actions", true },
    { "context", true },
  },
}, {
  ---@param kind string
  ---@param bordered? boolean
  ["shows only non-default picker actions and omits empty footers"] = function(kind, bordered)
    if bordered then
      snacks.config.picker.layout = {
        layout = {
          box = "vertical",
          width = 30,
          height = 10,
          border = "none",
          { win = "input", height = 1, border = "bottom" },
          { win = "list", border = "bottom" },
        },
      }
    end
    if kind == "tools" then
      require("gents").new()
    elseif kind == "sessions" then
      H.new()
      require("gents").pick()
    elseif kind == "actions" then
      require("gents").actions()
    else
      require("gents.config").get().prompts = { explain = { { text = "Explain this" } } }
      require("gents.picker").context(require("gents.context").capture(), function() end)
    end
    local picker = current_picker()
    local footer = footer_text(picker)
    ---@type table<string, string>
    local expected = {
      tools = "  C-v  vsplit   C-x  split   C-t  tab   C-f  float   C-Ent  here   C-e  args  ",
      sessions = "  C-v  vsplit   C-x  split   C-t  tab   C-f  float   C-Ent  here   C-h  hide   C-d  close  ",
      actions = "",
      context = "",
    }
    test.expect.equality(footer, expected[kind])
    local chunks = footer_chunks(picker)
    if #chunks > 0 then
      test.expect.equality(
        vim.api.nvim_win_get_config(assert(picker.list.win.win)).footer_pos,
        "center"
      )
      test.expect.equality(
        { chunks[1], chunks[#chunks] },
        { { " ", "SnacksFooter" }, { " ", "SnacksFooter" } }
      )
    end
    for _, chunk in ipairs(chunks) do
      if chunk[2] == "SnacksFooterKey" or chunk[2] == "SnacksFooterDesc" then
        test.expect.equality(chunk[1], " " .. vim.trim(chunk[1]) .. " ")
      else
        test.expect.equality(chunk, { " ", "SnacksFooter" })
      end
    end
    -- Snacks' complete keybinding help remains available from the list.
    vim.api.nvim_set_current_win(assert(picker.list.win.win))
    test.expect.equality(vim.fn.maparg("?", "n", false, true).desc, "toggle_help_list")
    test.expect.equality(type(vim.fn.maparg("<CR>", "n", false, true).callback), "function")
    if kind == "actions" or kind == "context" then
      local config = vim.api.nvim_win_get_config(assert(picker.list.win.win))
      test.expect.equality(config.footer, nil)
      test.expect.equality(
        config.border,
        bordered and { "", "", "", "", "", "─", "", "" } or "none"
      )
      if bordered then
        test.expect.equality(config.width, 30)
      end
    end
  end,
})

T["binding footer preserves wider dropdown sizing and borders across resizing"] = function()
  vim.o.columns = 200
  local input_border = { "┌", "─", "┐", "│", "┤", "─", "├", "│" }
  local list_border = { "", "", "", "│", "┘", "─", "└", "│" }
  snacks.config.picker.layout = {
    preset = "dropdown",
    layout = {
      backdrop = false,
      width = 0.5,
      min_width = 80,
      height = 10,
      border = "none",
      box = "vertical",
      { win = "input", height = 1, border = input_border },
      { win = "list", border = list_border },
    },
  }
  H.new()
  require("gents").pick()
  local picker = current_picker()
  local list_win, input_win = assert(picker.list.win.win), assert(picker.input.win.win)
  local footer = footer_text(picker)
  local width = vim.api.nvim_win_get_width(list_win)
  test.expect.equality(width, 98)
  test.expect.equality(width >= vim.fn.strdisplaywidth(footer) + 2, true)
  test.expect.equality(vim.api.nvim_win_get_config(list_win).border, list_border)
  test.expect.equality(vim.api.nvim_win_get_config(input_win).border, input_border)

  vim.o.columns = 240
  vim.api.nvim_exec_autocmds("VimResized", {})
  H.wait(function()
    return vim.api.nvim_win_get_width(assert(picker.list.win.win)) > width
  end)
  test.expect.equality(vim.api.nvim_win_get_width(assert(picker.list.win.win)), 118)
  test.expect.equality(footer_text(picker), footer)
  test.expect.equality(vim.api.nvim_win_get_config(assert(picker.list.win.win)).border, list_border)
end

T["binding footer widens a narrow dropdown and remains bounded across screen resizing"] = function()
  vim.o.columns = 200
  local border = { "", "", "", "│", "┘", "─", "└", "│" }
  snacks.config.picker.layout = {
    preset = "dropdown",
    layout = {
      box = "vertical",
      width = 0.2,
      min_width = 30,
      height = 10,
      border = "none",
      { win = "input", height = 1, border = "bottom" },
      { win = "list", border = border },
    },
  }
  H.new()
  require("gents").pick()
  local picker = current_picker()
  local footer = footer_text(picker)
  local required = vim.fn.strdisplaywidth(footer) + 2
  test.expect.equality(vim.api.nvim_win_get_width(assert(picker.list.win.win)) >= required, true)

  vim.o.columns = 40
  vim.api.nvim_exec_autocmds("VimResized", {})
  H.wait(function()
    return vim.api.nvim_win_get_width(assert(picker.list.win.win)) <= 38
  end)
  test.expect.equality(footer_text(picker), footer)
  test.expect.equality(vim.api.nvim_win_get_config(assert(picker.list.win.win)).border, border)

  vim.o.columns = 200
  vim.api.nvim_exec_autocmds("VimResized", {})
  H.wait(function()
    return vim.api.nvim_win_get_width(assert(picker.list.win.win)) >= required
  end)
  test.expect.equality(footer_text(picker), footer)
  test.expect.equality(vim.api.nvim_win_get_config(assert(picker.list.win.win)).border, border)
end

T["binding footer with a horizontal preview"] = test.new_set({
  parametrize = { { 0.5 }, { 60 }, { 0 } },
}, {
  ---@param preview_width number
  ["fits when possible and keeps both panes inside a smaller screen"] = function(preview_width)
    vim.o.columns = 240
    snacks.config.picker.layout = {
      layout = {
        box = "horizontal",
        width = 0.5,
        height = 10,
        border = "none",
        {
          box = "vertical",
          border = "rounded",
          { win = "input", height = 1, border = "bottom" },
          { win = "list", border = "none" },
        },
        { win = "preview", width = preview_width, border = "rounded" },
      },
    }
    H.new()
    require("gents").pick()
    local picker = current_picker()
    local required = vim.fn.strdisplaywidth(footer_text(picker)) + 2

    ---@return boolean
    local function inside_screen()
      -- Floating-window screen positions refresh on redraw after replacing the layout root.
      vim.cmd.redraw()
      local list_win, preview_win = assert(picker.list.win.win), assert(picker.preview.win.win)
      local list_col = vim.api.nvim_win_get_position(list_win)[2]
      local preview_col = vim.api.nvim_win_get_position(preview_win)[2]
      return list_col >= 0
        and preview_col > list_col + vim.api.nvim_win_get_width(list_win)
        and preview_col + vim.api.nvim_win_get_width(preview_win) + 2 <= vim.o.columns
    end

    test.expect.equality(vim.api.nvim_win_get_width(assert(picker.list.win.win)) >= required, true)
    test.expect.equality(inside_screen(), true)
    vim.o.columns = 80
    vim.api.nvim_exec_autocmds("VimResized", {})
    H.wait(inside_screen)
    test.expect.equality(vim.api.nvim_win_get_width(assert(picker.preview.win.win)) > 0, true)
    vim.o.columns = 240
    vim.api.nvim_exec_autocmds("VimResized", {})
    H.wait(function()
      return vim.api.nvim_win_get_width(assert(picker.list.win.win)) >= required
    end)
    test.expect.equality(inside_screen(), true)
  end,
})

T["binding footer widens the sidebar preset while keeping the source editor"] = function()
  vim.o.columns = 200
  local origin, source = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  snacks.config.picker.layout = { preset = "sidebar" }
  require("gents").new()
  local picker = current_picker()
  test.expect.equality(
    vim.api.nvim_win_get_width(assert(picker.list.win.win))
      >= vim.fn.strdisplaywidth(footer_text(picker)) + 2,
    true
  )
  test.expect.equality(vim.api.nvim_win_is_valid(origin), true)
  test.expect.equality(vim.api.nvim_win_get_buf(origin), source)
  test.expect.equality(vim.api.nvim_win_get_width(origin) > 0, true)
end

T["binding footer lifts a conflicting list window width limit"] = function()
  vim.o.columns = 200
  snacks.config.picker.win = { list = { min_width = 30, max_width = 40 } }
  snacks.config.picker.layout = {
    layout = {
      box = "vertical",
      width = 100,
      height = 10,
      border = "none",
      { win = "input", height = 1, border = "bottom" },
      { win = "list", border = "none" },
    },
  }
  require("gents").new()
  local picker = current_picker()
  test.expect.equality(
    vim.api.nvim_win_get_width(assert(picker.list.win.win))
      >= vim.fn.strdisplaywidth(footer_text(picker)) + 2,
    true
  )
end

T["binding footer preserves a dynamic layout and runs its configuration hook once"] = function()
  vim.o.columns = 200
  local resolved, configured = 0, 0
  local layout = {
    box = "vertical",
    width = 80,
    height = 10,
    border = "none",
    { win = "input", height = 1, border = "bottom" },
    { win = "list", border = "none" },
  }
  snacks.config.picker.layout = function()
    resolved = resolved + 1
    return {
      layout = layout,
      ---@param opts gents.test.SnacksLayout
      config = function(opts)
        configured = configured + 1
        assert(opts.layout).width = 30
      end,
    }
  end
  require("gents").new()
  local picker = current_picker()
  test.expect.equality({ resolved, configured }, { 1, 1 })
  test.expect.equality(
    vim.api.nvim_win_get_width(assert(picker.list.win.win))
      >= vim.fn.strdisplaywidth(footer_text(picker)) + 2,
    true
  )
  test.expect.equality(
    footer_text(picker),
    "  C-v  vsplit   C-x  split   C-t  tab   C-f  float   C-Ent  here   C-e  args  "
  )
  test.expect.equality(layout[2].border, "none")
end

T["binding footer border"] = test.new_set({
  parametrize = {
    { "", { "", "", "", "", "", "─", "", "" } },
    { "hpad", { "", "", "", " ", " ", "─", " ", " " } },
    { "top", { "", "─", "", "", "", "─", "", "" } },
    {
      { "╭", "━", "╮", "┃", "", "", "", "┃" },
      { "╭", "━", "╮", "┃", " ", "─", " ", "┃" },
    },
    { true, { "╭", "━", "╮", "┃", " ", "─", " ", "┃" } },
  },
}, {
  ---@param border string|string[]|boolean
  ---@param expected string[]
  ["adds a missing bottom edge while preserving existing edges"] = function(border, expected)
    if border == true then
      local supported = pcall(function()
        vim.o.winborder = "╭,━,╮,┃,,,,┃"
      end)
      if not supported then
        test.skip("This Neovim version rejects empty entries in the winborder option")
      end
    end
    snacks.config.picker.layout = {
      layout = {
        box = "vertical",
        width = 70,
        height = 10,
        border = "none",
        { win = "input", height = 1, border = "bottom" },
        { win = "list", border = border },
      },
    }
    require("gents").new()
    local picker = current_picker()
    test.expect.equality(
      footer_text(picker),
      "  C-v  vsplit   C-x  split   C-t  tab   C-f  float   C-Ent  here   C-e  args  "
    )
    test.expect.equality(vim.api.nvim_win_get_config(assert(picker.list.win.win)).border, expected)
  end,
})

T["binding footer takes precedence over Snacks automatic key hints"] = function()
  snacks.config.picker.win = { list = { footer_keys = true } }
  require("gents").new()
  test.expect.equality(
    footer_text(current_picker()),
    "  C-v  vsplit   C-x  split   C-t  tab   C-f  float   C-Ent  here   C-e  args  "
  )
end

T["hidden binding hints preserve layout and shortcuts"] = function()
  require("gents.config").get().picker_help = false
  snacks.config.picker.win = { list = { footer_keys = true } }
  snacks.config.picker.layout = {
    layout = {
      box = "vertical",
      width = 40,
      height = 10,
      border = "none",
      { win = "input", height = 1, border = "bottom" },
      { win = "list", border = "none" },
    },
  }
  local session = H.new()
  require("gents").pick()
  local picker = current_picker()
  local config = vim.api.nvim_win_get_config(assert(picker.list.win.win))
  test.expect.equality(config.footer, nil)
  test.expect.equality(config.border, "none")
  test.expect.equality(config.width, 40)
  for _, win in ipairs({ picker.input.win, picker.list.win }) do
    vim.api.nvim_set_current_win(assert(win.win))
    for _, mode in ipairs({ "n", "i" }) do
      for _, key in ipairs({
        "<CR>",
        "<C-v>",
        "<C-x>",
        "<C-t>",
        "<C-f>",
        "<C-CR>",
        "<C-h>",
        "<C-d>",
      }) do
        test.expect.equality(type(vim.fn.maparg(key, mode, false, true).callback), "function")
      end
    end
  end
  test.expect.equality(vim.fn.maparg("?", "n", false, true).desc, "toggle_help_list")
  press(picker, "<C-h>", "i", "input")
  test.expect.equality(require("gents.window").visible(session), false)
  test.expect.equality(require("gents.session").get(session.id), session)
end

local R = require("tests.rex")
local eq = test.expect.equality
local rex = test.new_set({
  hooks = {
    pre_case = function()
      R.start()
      require("gents.config").get().picker = "snacks"
      R.inventory({ R.pane("sibling", 2), R.pane("nearby", 3), R.pane("distant", 4) })
    end,
    post_case = function()
      for _, picker in ipairs(snacks.picker.get()) do
        picker:close()
      end
      R.stop()
    end,
  },
})
T["Rex destinations"] = rex

---@param count integer
---@return gents.test.SnacksPicker
local function wait_picker(count)
  H.wait(function()
    local picker = snacks.picker.get()[1]
    return picker ~= nil
      and picker.shown
      and not picker:is_active()
      and picker.list:count() == count
  end)
  return assert(snacks.picker.get()[1])
end

---@param picker gents.test.SnacksPicker
---@param win "input"|"list"
local function toggle_scope(picker, win)
  vim.api.nvim_set_current_win(assert(picker[win].win.win))
  local mapping = vim.fn.maparg("<A-a>", win == "list" and "n" or "i", false, true)
  assert(type(mapping.callback) == "function")
  mapping.callback()
  assert(not picker.closed)
end

rex["aligns Codex titles and matches the hidden tab name without repeating the pane label"] = function()
  local current, other = R.pane("sibling", 2), R.pane("nearby", 3)
  current.title = "Plan Rex tab Codex support"
  other.tab = "Homepage Concept"
  other.label, other.title = "Homepage Iteration", "Homepage Iteration"
  other.status = { state = "working" }
  R.inventory({ current, other })
  require("gents").pick()
  local picker = wait_picker(2)
  local buf = vim.api.nvim_win_get_buf(assert(picker.list.win.win))
  local function rendered()
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  end
  H.wait(function()
    return rendered():find("Homepage Iteration", 1, true) ~= nil
  end)
  assert(rendered():find("◫  codex · Plan Rex tab Codex support · /app", 1, true))
  assert(rendered():find("▤  codex ⋯ Homepage Iteration · /app", 1, true))
  assert(not rendered():find("Homepage Concept", 1, true))
  picker.input:set("Concept")
  picker:find({ refresh = false })
  wait_picker(1)
  eq(assert(picker.list:current()).gents_group, 3)
  assert(not rendered():find("Concept", 1, true))
  press(picker, "<CR>", "i", "input")
  eq(R.wait(2).target, other)
end

rex["preserves the filter and selected identity through expansion and collapse"] = function()
  require("gents").pick()
  local picker = wait_picker(2)
  assert(footer_text(picker):find("A-a", 1, true))
  eq(picker.opts.auto_confirm, false)
  eq(picker.title, "Gents · This session")
  picker.input:set("codex")
  picker:find({ refresh = false })
  wait_picker(2)
  picker.list:move(2, true)
  local key = assert(picker.list:current()).gents_key
  toggle_scope(picker, "input")
  eq(wait_picker(3), picker)
  eq(picker.title, "Gents · This machine")
  H.wait(function()
    local current = picker.list:current()
    return current ~= nil and current.gents_key == key
  end)
  eq(assert(picker.list:current()).gents_key, key)
  picker.list:move(3, true)
  eq(assert(picker.list:current()).gents_group, 4)
  toggle_scope(picker, "list")
  wait_picker(2)
  H.wait(function()
    local current = picker.list:current()
    return current ~= nil and current.gents_key == key
  end)
  eq(assert(picker.list:current()).gents_key, key)
  eq(picker.input.filter.pattern, "codex")
  eq(picker.title, "Gents · This session")
  eq(#R.calls(), 2)
end

rex["a zero-match search can expand, narrow to zero, and confirm the original payload"] = function()
  require("gents.config").get().picker_help = false
  require("gents").send({ { text = "captured 🌈" } }, { focus = false })
  local picker = wait_picker(2)
  picker.input:set("distant")
  picker:find({ refresh = false })
  wait_picker(0)
  toggle_scope(picker, "input")
  wait_picker(1)
  eq(picker.title, "Gents · This machine")
  eq(assert(picker.list:current()).gents_group, 4)
  toggle_scope(picker, "input")
  wait_picker(0)
  toggle_scope(picker, "input")
  wait_picker(1)
  eq(#R.calls(), 3)
  press(picker, "<CR>", "i", "input")
  local request = R.wait(4)
  eq(assert(request.target).id, "rex:block:distant")
  eq(request.text, "captured 🌈\n")
  eq(request.focus, false)
end

rex["moving and typing while checking the machine takes precedence"] = function()
  R.write("machine-delay", {})
  require("gents").pick()
  local picker = wait_picker(2)
  toggle_scope(picker, "input")
  picker.input:set("nearby")
  picker:find({ refresh = false })
  H.wait(function()
    return picker.title == "Gents · This machine"
  end)
  wait_picker(1)
  eq(assert(picker.list:current()).gents_group, 3)
  eq(#R.calls(), 2)
end

rex["cancelled lookups cannot affect a collapsed or closed picker"] = function()
  R.write("machine-delay", {})
  require("gents").pick()
  local picker = wait_picker(2)
  toggle_scope(picker, "input")
  toggle_scope(picker, "input")
  R.wait(2)
  vim.wait(30)
  eq(picker.title, "Gents · This session")
  eq(picker.list:count(), 2)
  toggle_scope(picker, "list")
  picker:close()
  R.wait(3)
  vim.wait(30)
  eq(#snacks.picker.get(), 0)
  eq(#R.calls(), 3)
end

rex["a failed expansion retains local rows and allows retry"] = function()
  R.write("machine-once", { error = "gone" })
  require("gents").pick()
  local picker = wait_picker(2)
  toggle_scope(picker, "list")
  H.wait(function()
    return #R.messages > 0
  end)
  eq(picker.title, "Gents · This session")
  eq(picker.list:count(), 2)
  toggle_scope(picker, "input")
  wait_picker(3)
end

rex["native status redraws and proximity sorting survive a fresh finder"] = function()
  local session = H.new({ label = "c-o-d-e-x" })
  require("gents").hide(session.id)
  require("gents").pick()
  local picker = wait_picker(3)
  toggle_scope(picker, "input")
  wait_picker(4)
  picker.input:set("codex")
  picker:find({ refresh = false })
  wait_picker(4)
  for i = 1, 4 do
    eq(assert(picker.list:get(i)).gents_group, i)
  end
  picker.list:move(4, true)
  require("gents.terminal_status").receive(session, "\027]7501;state=working")
  H.wait(function()
    return picker.opts.items[1].text:find(" ⋯ ", 1, true) ~= nil
  end)
  eq(assert(picker.list:current()).gents_group, 4)
  toggle_scope(picker, "list")
  wait_picker(3)
  assert(picker.opts.items[1].text:find(" ⋯ ", 1, true))
end

rex["a machine-only picker can collapse to an empty list and resume safely"] = function()
  R.inventory({ R.pane("distant", 4) })
  require("gents").send({ { text = "never replay" } }, { scope = "machine" })
  local picker = wait_picker(1)
  toggle_scope(picker, "input")
  wait_picker(0)
  toggle_scope(picker, "input")
  wait_picker(1)
  picker:close()
  R.inventory({ R.pane("sibling", 2), R.pane("distant", 4) })
  require("snacks.picker.resume").resume()
  local fresh = wait_picker(1)
  eq(fresh.title, "Gents · This session")
  press(fresh, "<CR>", "i", "input")
  local request = R.wait(4)
  eq(assert(request.target).id, "rex:block:sibling")
  eq(request.text, nil)
  eq(request.machine, false)
end

return T
