local test = require("mini.test")
local eq = test.expect.equality
local H = require("tests.helpers")
local R = require("tests.rex")
local gents = require("gents")
local config = require("gents.config")
local namespace = vim.api.nvim_create_namespace("gents_test_destinations")
---@type gents.PickerSpec<unknown>[]
local pickers
---@type string
local source
local T = test.new_set({
  hooks = {
    pre_case = function()
      R.start()
      pickers = {}
      config.get().picker = function(spec)
        table.insert(pickers, spec)
      end
      source = vim.fn.getcwd() .. "/example file.lua"
      vim.api.nvim_buf_set_name(0, source)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, { "first", "  hello 🌈", "third" })
      vim.bo.filetype = "lua"
    end,
    post_case = function()
      vim.diagnostic.reset(namespace)
      vim.fn.setqflist({}, "r")
      vim.fn.setloclist(0, {}, "r")
      R.stop()
    end,
  },
})

---@param index? integer
---@return gents.PickerSpec<unknown>
local function menu(index)
  H.wait(function()
    return pickers[index or 1] ~= nil
  end)
  return pickers[index or 1]
end

---@param spec gents.PickerSpec<unknown>
---@param name string
local function choose(spec, name)
  for _, item in ipairs(spec.items) do
    if item.text:match("^%S+") == name then
      spec.actions[spec.default](item)
      return
    end
  end
  error("missing " .. name)
end

---@return gents.Session
local function hidden()
  local session = H.new()
  gents.hide(session.id)
  return session
end

T["session scope counts hidden native agents and every tab before auto-selecting"] = function()
  local session = hidden()
  local tab, other = R.pane("right", 2), R.pane("near", 3)
  R.inventory({ R.pane("outside", 4), other, tab })
  vim.cmd("Gents send file --no-focus")
  local spec = menu()
  eq(spec.scope, "session")
  eq(#spec.items, 3)
  eq(spec.items[1].data, session)
  eq(spec.items[2].data, tab)
  eq(spec.items[3].data, other)
  eq(spec.items[1].group, 1)
  assert(vim.startswith(spec.items[1].text, "○  cat   · Untitled"))
  eq(spec.items[2].text, "◫  codex · right · /app")
  eq(spec.items[3].text, "▤  codex · near · /app")
  eq(R.calls()[1].machine, false)
  eq(#R.calls(), 1)
  spec.actions.show(spec.items[3])
  local request = R.wait(2)
  eq(request.target, other)
  eq(request.text, "@" .. source .. "\n")
  eq(request.focus, false)
  eq(request.submit, false)
  eq(gents.sessions(), { session })
  eq(#gents.status(), 1)
  eq(gents.current(), nil)
end

T["titles align across Neovim and Rex even when expansion adds a wide icon"] = function()
  local icons = config.get().icons
  icons.rex_same_tab, icons.rex_other_tab, icons.rex_other_session = "界", "T", "[far]"
  icons.working = "..."
  local session = H.new({ label = "review-long" })
  gents.hide(session.id)
  local current, other, outside = R.pane("one", 2), R.pane("two", 3), R.pane("three", 4)
  other.status = { state = "working" }
  other.title, other.label = nil, "Label fallback"
  outside.title, outside.label = nil, ""
  R.inventory({ outside, current, other })
  vim.cmd("Gents")
  local spec = menu()
  ---@type gents.PickerItem<unknown>[]
  local rows = vim.list_extend({}, spec.items)
  assert(spec.expand)(function(extra)
    vim.list_extend(rows, assert(extra))
  end)
  H.wait(function()
    return #rows == 4
  end)
  local titles = { "Untitled", "one", "Label fallback", "Untitled" }
  local markers = { "○", "界", "T", "[far]" }
  for i, item in ipairs(rows) do
    local chunks = assert(item.chunks)
    eq(chunks[1].text, markers[i])
    eq(chunks[4].text, titles[i])
    local start = assert(item.text:find(titles[i], 1, true))
    eq(vim.fn.strdisplaywidth(item.text:sub(1, start - 1)), #"[far]  review-long ... ")
    ---@type string[]
    local parts = {}
    for _, chunk in ipairs(chunks) do
      parts[#parts + 1] = chunk.text
    end
    eq(table.concat(parts), item.text)
  end
end

T["identical Rex rows in different tabs stay distinguishable without showing tab names"] = function()
  local left, right = R.pane("aaaaaaaa", 3), R.pane("bbbbbbbb", 3)
  left.title, right.title = "Same", "Same"
  left.tab, right.tab = "First", "Second"
  right.window_id = "second"
  R.inventory({ left, right })
  vim.cmd("Gents")
  local rows = menu().items
  eq(rows[1].text, "▤  codex · Same  #aaaaaaaa · /app")
  eq(rows[2].text, "▤  codex · Same  #bbbbbbbb · /app")
end

T["a sole same-session pane accepts send, focus, show and summon without a picker"] = function()
  local pane = R.pane("only", 3)
  R.inventory({ R.pane("outside", 4), pane })
  vim.cmd("Gents send line")
  eq(R.wait(2).text, "@" .. source .. ":1\n")
  gents.focus()
  eq(R.wait(4).target, pane)
  gents.show()
  eq(R.wait(6).target, pane)
  gents.toggle()
  eq(R.wait(8).target, pane)
  eq(#pickers, 0)
  eq(gents.sessions(), {})
  vim.cmd("Gents")
  local spec = menu()
  eq(#spec.items, 1)
  eq(vim.tbl_keys(spec.actions), { "show" })
end

T["machine scope is deliberate even with one match and never leaks to a later command"] = function()
  local outside = R.pane("outside", 4)
  R.inventory({ outside })
  vim.cmd("Gents! send file")
  local spec = menu()
  eq(spec.scope, "machine")
  eq(spec.items[1].data, outside)
  eq(#R.calls(), 1)
  spec.actions.show(spec.items[1])
  local request = R.wait(2)
  eq(request.machine, true)
  eq(request.focus, true)
  eq(request.target, outside)
  vim.cmd("Gents send file")
  eq(menu(2).title, "Gents: New Session")
  eq(R.calls()[3].machine, false)
  gents.show()
  R.wait(4)
  vim.cmd("Gents! focus")
  eq(menu(3).items[1].data, outside)
end

T["a sole native agent auto-selects after discovery unless the machine was requested"] = function()
  local session = hidden()
  R.inventory({ R.pane("away", 4) })
  eq(gents.focus(), nil)
  H.wait(function()
    return gents.current() == session
  end)
  eq(#pickers, 0)
  gents.focus()
  eq(gents.current(), nil)
  gents.toggle()
  eq(#vim.fn.win_findbuf(session.buf), 0)
  eq(#R.calls(), 1)
  R.inventory({})
  vim.cmd("Gents! focus")
  eq(menu().items[1].data, session)
  eq(gents.current(), nil)
end

T["empty or incomplete discovery never widens, launches or sends by mistake"] = function()
  vim.cmd("Gents!")
  H.wait(function()
    return #R.messages == 1
  end)
  assert(R.messages[1]:find("No agents", 1, true))
  R.inventory({}, true)
  vim.cmd("Gents send file")
  H.wait(function()
    return #R.messages == 2
  end)
  assert(R.messages[2]:find("retry", 1, true))
  eq(#pickers, 0)
  local session = hidden()
  vim.cmd("Gents send file")
  eq(menu().items[1].data, session)
  eq(#R.calls(), 3)
  eq(#vim.fn.win_findbuf(session.buf), 0)
end

T["an unverifiable editor explains the failure and never auto-sends"] = function()
  local session = hidden()
  local reason = "Rex reports a different foreground process in this Neovim pane"
  R.write("session", { error = reason })
  vim.cmd("Gents send file")
  eq(menu().items[1].data, session)
  eq(R.messages, { "gents.nvim: " .. reason })
  eq(#vim.fn.win_findbuf(session.buf), 0)
  eq(#R.calls(), 1)
end

T["Actions offers a fresh local lookup after a failed scan"] = function()
  R.write("session-once", { error = "temporary failure" })
  vim.cmd("Gents actions")
  local actions = menu()
  assert(R.messages[1]:find("retry", 1, true))
  local pane = R.pane("right", 2)
  R.inventory({ pane })
  choose(actions, "pick")
  eq(menu(2).items[1].data, pane)
  eq(R.calls(), {
    { pid = vim.fn.getpid(), machine = false },
    { pid = vim.fn.getpid(), machine = false },
  })
end

T["expanding cannot duplicate a pane that moved to another Rex session"] = function()
  R.inventory({ R.pane("moving", 2) })
  vim.cmd("Gents")
  local spec = menu()
  R.inventory({ R.pane("moving", 4) })
  ---@type string?
  local warning
  assert(spec.expand)(function(items, message)
    eq(items, nil)
    warning = message
  end)
  H.wait(function()
    return warning ~= nil
  end)
  assert(assert(warning):find("changed sessions", 1, true))
  eq(#spec.items, 1)
  eq(#R.calls(), 2)
end

T["the public list and picker put the current native agent last within its group"] = function()
  local a, b = H.new(), H.new()
  local near, far = R.pane("one", 2), R.pane("two", 4)
  R.inventory({ far, near })
  ---@type gents.Destination[]?
  local rows
  gents.destinations(function(result, partial)
    eq(partial, false)
    rows = result
  end, { scope = "machine" })
  vim.cmd("Gents!")
  local spec = menu()
  eq(rows, { a, b, near, far })
  eq(spec.items[1].data, a)
  eq(spec.items[2].data, b)
  eq(spec.items[3].data, near)
  eq(spec.items[4].data, far)
  eq(#R.calls(), 1)
  eq(gents.current(), b)
end

T["native labels win including a Rex-shaped label and explicit layouts stay native"] = function()
  local pane = R.pane("target", 2)
  R.inventory({ pane })
  local session = H.new({ label = pane.id })
  eq(gents.focus(pane.id), session)
  eq(gents.pick(session.id, { scope = "machine" }), session)
  eq(
    gents.show(function(candidate)
      return candidate == session
    end),
    session
  )
  eq(gents.show(nil, { layout = "vsplit" }), session)
  eq(R.calls(), {})
  gents.focus(pane)
  eq(R.wait(1).target, pane)
  test.expect.error(function()
    gents.show(pane, { layout = "split" })
  end, "Neovim layouts")
end

T["out-of-scope selectors are refused, even after a machine picker or via Lua"] = function()
  local pane = R.pane("away", 4)
  R.inventory({ pane })
  vim.cmd("Gents!")
  menu()
  eq(vim.fn.getcompletion("Gents! send --target rex:", "cmdline"), { pane.id })
  eq(vim.fn.getcompletion("Gents focus rex:", "cmdline"), {})
  eq(vim.fn.getcompletion("Gents close rex:", "cmdline"), {})
  eq(#R.calls(), 1)
  gents.focus(pane)
  eq(#R.messages, 1)
  vim.cmd("Gents send file --target " .. pane.id)
  H.wait(function()
    return #R.messages == 2
  end)
  eq(#R.calls(), 2)
  vim.cmd("Gents! send file --no-focus --target " .. pane.id)
  local request = R.wait(4)
  eq(request.target, pane)
  eq(request.focus, false)
  eq(request.machine, true)
  eq(#pickers, 1)
end

T["native-only actions on mixed Rex rows do nothing, including during send"] = function()
  local session = hidden()
  R.inventory({ R.pane("right", 2) })
  vim.cmd("Gents send file")
  local spec = menu()
  for _, key in ipairs({ "hide", "close", "split", "vsplit", "float", "tabnew", "current" }) do
    spec.actions[key](spec.items[2])
  end
  eq(#R.messages, 7)
  for _, message in ipairs(R.messages) do
    eq(message, "gents.nvim: this action requires a Neovim session")
  end
  eq(#R.calls(), 1)
  eq(gents.sessions(), { session })
  eq(#vim.fn.win_findbuf(session.buf), 0)
end

T["Rex-only actions omit native management and carry scope through both send pickers"] = function()
  R.inventory({ R.pane("right", 2), R.pane("outside", 4) })
  vim.cmd("Gents actions")
  local names = {}
  for _, item in ipairs(menu().items) do
    table.insert(names, item.data)
  end
  eq(names, { "send", "toggle", "focus", "pick", "new" })
  vim.cmd("Gents! actions")
  local spec = menu(2)
  eq(#spec.items, 3)
  choose(spec, "send")
  choose(menu(3), "file")
  local target = menu(4)
  eq(target.scope, "machine")
  eq(#target.items, 2)
  target.actions.show(target.items[2])
  eq(R.wait(3).text, "@" .. source .. "\n")
end

T["ranged Actions captures the source before deferral and leaves submission disabled"] = function()
  R.inventory({ R.pane("outside", 4) })
  vim.cmd("2Gents! actions")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
  choose(menu(), "send")
  local spec = menu(2)
  eq(spec.scope, "machine")
  spec.actions.show(spec.items[1])
  local request = R.wait(2)
  eq(request.text, "```lua\nhello 🌈\n```\n")
  eq(request.submit, false)
end

T["resolution snapshots custom providers once and re-renders relative paths on cwd change"] = function()
  local count = 0
  local pane = R.pane("other", 2)
  pane.cwd = nil
  R.inventory({ pane })
  local cwd = vim.fn.getcwd()
  R.write("operation-once", { changed_cwd = true, cwd = cwd })
  config.get().tools.codex.location = function(path)
    return "<" .. path .. ">"
  end
  gents.send({
    function()
      count = count + 1
      return { { path = "example file.lua" }, { text = "a\r\nb 🌈" } }
    end,
  }, { submit = true, focus = false })
  vim.api.nvim_buf_set_name(0, cwd .. "/changed.lua")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "changed" })
  local first = R.wait(2)
  eq(first.text, "<" .. source .. ">\na\nb 🌈\n")
  local second = R.wait(3)
  eq(second.text, "<example file.lua>\na\nb 🌈\n")
  eq(second.submit, true)
  eq(count, 1)
end

T["diagnostics and lists rebase only their structured locations"] = function()
  R.inventory({ R.pane("other", 2) })
  local buf = vim.api.nvim_get_current_buf()
  vim.diagnostic.set(namespace, buf, {
    {
      lnum = 1,
      col = 1,
      message = "example file.lua:2:2",
      severity = vim.diagnostic.severity.ERROR,
    },
  })
  vim.fn.setqflist({ { bufnr = buf, lnum = 2, col = 1, text = "example file.lua:2" } }, "r")
  vim.fn.setloclist(0, { { bufnr = buf, lnum = 1, text = "detail" }, { text = "summary" } }, "r")
  vim.cmd("Gents send diagnostics quickfix locationlist")
  vim.diagnostic.reset(namespace)
  vim.fn.setqflist({}, "r")
  eq(
    R.wait(2).text,
    source
      .. ":2:2: ERROR: example file.lua:2:2\n"
      .. source
      .. ":2:1: example file.lua:2\n"
      .. source
      .. ":1: detail\nsummary\n"
  )
end

T["a changed native set forces a choice, losing the origin cancels discovery"] = function()
  R.write("session-delay", {})
  vim.cmd("Gents send file")
  local session = hidden()
  eq(menu().items[1].data, session)
  gents.pick()
  vim.cmd("new")
  R.wait(2)
  vim.wait(150)
  eq(#pickers, 1)
end

T["the bang is only valid for destination commands"] = function()
  for _, command in ipairs({ "new", "close", "hide --all", "toggle", "rex-title", "actions new" }) do
    test.expect.error(function()
      vim.cmd("Gents! " .. command)
    end, "Gents!")
  end
  eq(vim.fn.getcompletion("Gents! ", "cmdline"), { "actions", "focus", "pick", "send" })
  eq(vim.fn.getcompletion("Gents! actions ", "cmdline"), { "focus", "pick", "send" })
  eq(R.calls(), {})
end

T["a superseded lookup cannot replace a newer destination picker"] = function()
  R.write("session-delay", {})
  R.inventory({ R.pane("here", 2), R.pane("far", 4) })
  gents.pick()
  gents.pick(nil, { scope = "machine" })
  eq(menu().scope, "machine")
  R.wait(2)
  vim.wait(30)
  eq(#pickers, 1)
end

T["coalescing a sole destination keeps both background sends in order"] = function()
  R.inventory({ R.pane("here", 2) })
  gents.send({ { text = "one" } }, { focus = false })
  gents.send({ { text = "two" } }, { focus = false })
  eq(R.wait(2).text, "one\n")
  eq(R.wait(3).text, "two\n")
  eq(#pickers, 0)
end

T["Actions keeps the original source across the menu and both send choices"] = function()
  R.inventory({ R.pane("far", 4) })
  local count = 0
  config.get().prompts["saved"] = {
    function()
      count = count + 1
      return { { text = vim.api.nvim_get_current_line() } }
    end,
  }
  vim.cmd("Gents! actions")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "new text" })
  choose(menu(), "send")
  choose(menu(2), "saved")
  local spec = menu(3)
  spec.actions.show(spec.items[1])
  eq(R.wait(2).text, "first\n")
  eq(count, 1)
end

T["a non-Rex machine shortcut still requires an explicit choice among native sessions"] = function()
  vim.env.REX_BLOCK = nil
  local session = hidden()
  vim.cmd("Gents! send file")
  local spec = menu()
  eq(spec.items[1].data, session)
  assert(vim.startswith(spec.items[1].text, "○  cat · Untitled"))
  eq(spec.expand, nil)
  eq(R.calls(), {})
  eq(gents.focus(), session)
end

return T
