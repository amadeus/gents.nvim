local test = require("mini.test")
local eq = test.expect.equality
local H = require("tests.helpers")
local R = require("tests.rex")
local rex = require("gents.rex")
local gents = require("gents")
local T = test.new_set({ hooks = { pre_case = R.start, post_case = R.stop } })

---@param scope gents.Scope
---@return gents.rex.Snapshot
local function list(scope)
  ---@type gents.rex.Snapshot?
  local result
  rex.list(scope, function(snapshot)
    result = snapshot
  end)
  H.wait(function()
    return result ~= nil
  end)
  return assert(result)
end

T["available by default with a block alone, skips unavailable or disabled Rex"] = function()
  eq(rex.available(), true)
  vim.env.NVIM = "parent"
  eq(list("session"), { panes = {} })
  vim.env.NVIM, vim.env.REX_BLOCK = nil, nil
  eq(list("machine"), { panes = {} })
  vim.env.REX_BLOCK = "block:editor"
  gents.setup({ disable_rex_sessions = true })
  eq(list("session"), { panes = {} })
  gents.setup({ tools = { codex = false } })
  eq(list("machine"), { panes = {} })
  gents.setup({ tools = { codex = { enabled = false } } })
  eq(list("session"), { panes = {} })
  eq(R.calls(), {})
end

T["a real Neovim TUI identifies its foreground process for discovery and dispatch"] = function()
  R.inventory({ R.pane("right", 2) })
  -- Start the built-in TUI on its own PTY. Clear the test runner's $NVIM
  -- so the child behaves like a top-level editor in the fake Rex pane.
  local job = vim.fn.jobstart({
    vim.v.progpath,
    "--clean",
    "-n",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "-c",
    [[lua vim.env.NVIM = nil; vim.opt.rtp:prepend(vim.fn.getcwd()); require("gents").focus()]],
  }, { pty = true, env = { TERM = "xterm-256color" } })
  assert(job > 0)
  local pid = vim.fn.jobpid(job)
  local sent = vim.wait(4000, function()
    return #R.calls() >= 2
  end, 10)
  vim.fn.jobstop(job)
  vim.fn.jobwait({ job }, 2000)
  assert(sent, "TUI did not finish discovery and dispatch")
  local calls = R.calls()
  eq(calls[1].tui_pid, pid)
  eq(calls[2].tui_pid, pid)
  eq(calls[2].focus, true)
end

T["scope limits discovery, sanitizes titles and never starts a process for completion"] = function()
  local pane = R.pane("right", 2)
  pane.title, pane.label = "⠋ Fix\nthis", "\t\194\128shell"
  R.inventory({ R.pane("outside", 4), R.pane("tests", 3), pane })
  local snapshot = list("session")
  eq(#snapshot.panes, 2)
  eq(snapshot.panes[1].title, "Fix this")
  eq(snapshot.panes[1].label, "shell")
  eq(rex.complete("session"), { pane.id, "rex:block:tests" })
  eq(rex.complete("machine"), {})
  eq(R.calls(), { { pid = vim.fn.getpid(), machine = false } })
  eq(#list("machine").panes, 3)
  eq(rex.complete("machine"), { pane.id, "rex:block:tests", "rex:block:outside" })
  eq(#rex.complete("session"), 2)
  eq(#R.calls(), 2)
  gents.setup()
  eq(rex.complete("machine"), {})
end

T["concurrent lookups share a scope and ignore results after setup changes"] = function()
  local count = 0
  local function done()
    count = count + 1
  end
  rex.list("session", done)
  rex.list("session", done)
  rex.list("machine", done)
  H.wait(function()
    return count == 3
  end)
  eq(#R.calls(), 2)
  R.write("session-delay", {})
  rex.list("session", done)
  gents.setup({ disable_rex_sessions = true })
  R.wait(3)
  vim.wait(180)
  eq(count, 3)
end

T["a broken lookup cannot be mistaken for an empty scan"] = function()
  R.write("session", { error = "origin unavailable" })
  eq(list("session"), { panes = {}, partial = true, error = "origin unavailable" })
  R.write("machine", {})
  eq(list("machine"), { panes = {}, partial = true })
end

T["malformed rows cannot reach a picker or populate completion"] = function()
  local pane = R.pane("invalid", 3)
  for key, value in pairs({
    block_id = "block:editor",
    pid = 0,
    session_id = "elsewhere",
    window_id = false,
    group = 4,
    title = {},
    status = "working",
    cwd = 12,
  }) do
    R.write("session", {
      server = pane.server,
      session_id = pane.origin_session,
      panes = { vim.tbl_extend("force", pane, { [key] = value }) },
    })
    eq(list("session"), { panes = {}, partial = true })
    eq(rex.complete("session"), {})
  end
end

T["rapid sends are ordered and re-render only when Rex explicitly declined to paste"] = function()
  local pane = R.pane("one", 2)
  R.write("operation-once", { changed_cwd = true, cwd = "/changed" })
  R.write("operation-delay", {})
  rex.dispatch(pane, "session", function(cwd)
    return "a\n" .. assert(cwd)
  end, { focus = false })
  rex.dispatch(pane, "session", function()
    return "b\n"
  end, { submit = true })
  local first = R.wait(1)
  eq(first.text, "a\n/app")
  eq(first.focus, false)
  eq(R.wait(2).text, "a\n/changed")
  local second = R.wait(3)
  eq(second.text, "b\n")
  eq(second.submit, true)
  eq(second.focus, true)
  eq(pane.cwd, "/app")
  vim.wait(150)
  eq(#R.calls(), 3)
end

T["only confirmed focus promotes an agent within its own group"] = function()
  local pane = R.pane("second", 3)
  R.inventory({ R.pane("first", 3), pane, R.pane("sibling", 2) })
  rex.dispatch(pane, "session")
  R.wait(1)
  H.wait(function()
    return list("session").panes[2].id == pane.id
  end)
  R.write("operation", { sent = true, error = "Client focus failed" })
  rex.dispatch(R.pane("first", 3), "session", function()
    return "private"
  end)
  H.wait(function()
    return #R.messages == 1
  end)
  assert(R.messages[1]:find("Paste queued", 1, true))
  eq(list("session").panes[2].id, pane.id)
end

return T
