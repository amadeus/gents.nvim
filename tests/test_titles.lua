local test = require("mini.test")
local H = require("tests.helpers")
local gents = require("gents")
local eq = test.expect.equality

---@type gents.TitleEvent[]
local observed = {}
---@type table<integer, integer>
local requests = {}
local ready_count = 0
---@type integer
local group

---@param title string
---@return string?
local function parse(title)
  if title ~= "reset" then
    return title
  end
end

---@param tool? string
---@param code? integer
---@param terminator? string
---@return gents.test.Session
local function new_stream(tool, code, terminator)
  -- PTY echo can interleave later input with an OSC title mid-sequence.
  -- Wait until the child has disabled it before sending the first batch.
  local cmd = {
    "sh",
    "-c",
    [[
        stty -echo && printf 'ready\n'
        while IFS= read -r title; do
          [ "$title" = "__exit__" ] && exit 0
          printf '\033]%s;%s%b' "$1" "$title" "$2"
        done
      ]],
    "sh",
    tostring(code or 2),
    terminator or "\\007",
  }
  local session = assert(gents.new(tool or "cat", { cmd = cmd }))
  assert(session.job and session.job > 0)
  H.wait(function()
    return vim.api.nvim_buf_get_lines(session.buf, 0, 1, false)[1] == "ready"
  end)
  ---@cast session gents.test.Session
  return session
end

---@param session gents.test.Session
---@param titles string[]
local function send(session, titles)
  local expected = (requests[session.buf] or 0) + #titles
  vim.fn.chansend(session.job, table.concat(titles, "\n") .. "\n")
  H.wait(function()
    return (requests[session.buf] or 0) >= expected
  end)
end

local T = test.new_set({
  hooks = {
    pre_case = function()
      H.reset()
      require("gents.config").get().tools.cat.title = parse
      observed, requests, ready_count = {}, {}, 0
      group = vim.api.nvim_create_augroup("GentsTitlesTest", { clear = true })
      vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "GentsSessionTitle",
        callback = function(ev)
          observed[#observed + 1] = vim.deepcopy(ev.data)
        end,
      })
      vim.api.nvim_create_autocmd("User", {
        group = group,
        pattern = "GentsReady",
        callback = function()
          ready_count = ready_count + 1
        end,
      })
      vim.api.nvim_create_autocmd("TermRequest", {
        group = group,
        callback = function(ev)
          ---@type vim.event.termrequest.data
          local data = ev.data
          if data.sequence:match("^\027%][02];") then
            requests[ev.buf] = (requests[ev.buf] or 0) + 1
          end
        end,
      })
    end,
    post_case = function()
      vim.api.nvim_del_augroup_by_id(group)
      H.reset()
    end,
  },
})

T["OSC title transport"] = test.new_set({
  parametrize = { { 0, "\\007" }, { 0, "\\033\\\\" }, { 2, "\\007" }, { 2, "\\033\\\\" } },
}, {
  ---@param code integer
  ---@param terminator string
  ["updates metadata and the buffer name without signaling ready"] = function(code, terminator)
    local session = new_stream(nil, code, terminator)
    local label = session.label
    local before = gents.status()[1]
    send(session, { "Investigate flaky tests" })
    eq(session.title, "Investigate flaky tests")
    eq(gents.status()[1].title, session.title)
    eq(before.title, nil)
    eq(session.label, label)
    eq(
      vim.api.nvim_buf_get_name(session.buf),
      "gents://" .. session.id .. "/cat · Investigate flaky tests"
    )
    eq(observed, { { id = session.id, title = session.title } })
    eq(ready_count, 0)
  end,
})

T["batched names, renames, resets and resumes emit only actual changes"] = function()
  local session = new_stream()
  send(session, { "First task", "Renamed task", "Renamed task", "reset", "reset", "Resumed task" })
  eq(observed, {
    { id = session.id, title = "First task" },
    { id = session.id, title = "Renamed task" },
    { id = session.id },
    { id = session.id, title = "Resumed task" },
  })
  eq(session.title, "Resumed task")
  eq(ready_count, 0)
end

T["hidden sessions update independently even when their titles match"] = function()
  local first, second = new_stream(), new_stream()
  gents.hide(first.id)
  send(first, { "Shared task" })
  send(second, { "Shared task" })
  send(first, { "Hidden rename" })
  eq({ first.title, second.title }, { "Hidden rename", "Shared task" })
  eq(vim.fn.win_findbuf(first.buf), {})
  eq(observed, {
    { id = first.id, title = "Shared task" },
    { id = second.id, title = "Shared task" },
    { id = first.id, title = "Hidden rename" },
  })
end

T["normalization rejects project-only and empty titles after parsing"] = function()
  require("gents.config").get().tools.cat.title = function(title, session)
    eq(type(session.id), "number")
    eq(title, vim.trim(title))
    if title == "controls" then
      return "Control\tcharacters"
    end
    return title == "whitespace" and " \t\r\n " or "  " .. title .. "  "
  end
  local session = new_stream()
  send(
    session,
    { "  Trim this title  ", session.cwd, "Another task", vim.fs.basename(session.cwd) }
  )
  send(session, { "controls", "whitespace" })
  eq(observed, {
    { id = session.id, title = "Trim this title" },
    { id = session.id },
    { id = session.id, title = "Another task" },
    { id = session.id },
    { id = session.id, title = "Control characters" },
    { id = session.id },
  })
  eq(session.title, nil)
end

T["tool title parsers"] = test.new_set({
  parametrize = {
    { "claude", { "✳ First task", "◐ Renamed task", "Claude Code", "◑ Resumed task" } },
    { "opencode", { "OC | First task", "OC | Renamed task", "OpenCode", "OC | Resumed task" } },
    { "omp", { "π > First task", "π ⠋ Renamed task", "π", "π: Resumed task" } },
    {
      "codex",
      { "First task", "Renamed task", "019c6e27-e55b-73d1-87d8-4e01f1f75043", "Resumed task" },
    },
  },
}, {
  ---@param tool string
  ---@param titles string[]
  ["track naming, reset and resume through the terminal"] = function(tool, titles)
    local session = new_stream(tool)
    send(session, titles)
    eq(observed, {
      { id = session.id, title = "First task" },
      { id = session.id, title = "Renamed task" },
      { id = session.id },
      { id = session.id, title = "Resumed task" },
    })
  end,
})

T["OMP activity changes preserve the conversation title"] = function()
  local session = new_stream("omp", 0)
  local markers = { ">", "!", ":" }
  for codepoint = 0x2800, 0x28FF do
    markers[#markers + 1] = vim.fn.nr2char(codepoint)
  end
  ---@type string[]
  local titles = {}
  for _, marker in ipairs(markers) do
    titles[#titles + 1] = "π " .. marker .. " Keep π > in this title"
  end
  send(session, titles)
  send(session, { "π: Keep π > in this title" })
  eq(observed, { { id = session.id, title = "Keep π > in this title" } })
  eq(
    vim.api.nvim_buf_get_name(session.buf),
    "gents://" .. session.id .. "/omp · Keep π > in this title"
  )
  eq(ready_count, 0)
end

T["OMP placeholders and directory fallbacks clear the title"] = function()
  local session = new_stream("omp")
  for _, raw in ipairs({
    "π",
    "π:",
    "π >",
    "π !",
    "π :",
    "π ⠋",
    "π ⠙",
    "π ⠹",
    "π ⠸",
    "π ⠼",
    "π ⠴",
    "π ⠦",
    "π ⠧",
    "π ⠇",
    "π ⠏",
    "π:   ",
    "π > " .. vim.fs.basename(session.cwd),
    "π: " .. session.cwd,
    "Other π > title",
    "π ? Unknown state",
    "π " .. vim.fn.nr2char(0x27FF) .. " Before braille block",
    "π " .. vim.fn.nr2char(0x2900) .. " After braille block",
    "π ⠁⠋ Multiple markers",
  }) do
    send(session, { "π > Task" })
    eq(session.title, "Task")
    send(session, { raw })
    eq(session.title, nil)
  end
  eq(ready_count, 0)
end

T["built-in parsers only remove known anchored prefixes"] = function()
  local session = new_stream()
  local tools = require("gents.tools").defaults
  local claude, opencode, codex = tools.claude.title, tools.opencode.title, tools.codex.title
  assert(type(claude) == "function" and type(opencode) == "function" and type(codex) == "function")
  eq(claude("Keep ✳ and ◐ in this title", session), "Keep ✳ and ◐ in this title")
  eq(claude("✳ Claude Code", session), nil)
  eq(opencode("Not OC | a conversation", session), nil)
  eq(opencode("OC | Keep OC | in this title", session), "Keep OC | in this title")
  session.cmd = vim.deepcopy(tools.codex.cmd)
  eq(codex("Codex", session), nil)
  eq(codex("019C6E27-E55B-73D1-87D8-4E01F1F75043", session), nil)
  eq(
    codex("Debug 019c6e27-e55b-73d1-87d8-4e01f1f75043", session),
    "Debug 019c6e27-e55b-73d1-87d8-4e01f1f75043"
  )
end

T["Codex accepts configured titles without command-line overrides"] = function()
  local session = new_stream()
  local parser = require("gents.tools").defaults.codex.title
  assert(type(parser) == "function")
  for _, cmd in ipairs({ { "codex" }, { "codex", "resume", "--last" } }) do
    session.cmd = cmd
    eq(parser("Conversation", session), "Conversation")
    eq(parser("Codex", session), nil)
    eq(parser("019c6e27-e55b-73d1-87d8-4e01f1f75043", session), nil)
  end
end

T["Codex title generation spinners preserve the conversation title"] = function()
  local session = new_stream("codex")
  for _, frame in ipairs({ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }) do
    send(session, { frame .. " Keep ⠋ in this title" })
    eq(session.title, "Keep ⠋ in this title")
    send(session, { "Keep ⠋ in this title " .. frame })
    eq(session.title, "Keep ⠋ in this title")
  end
  send(session, { "Keep ⠋ in this title" })
  eq(observed, { { id = session.id, title = "Keep ⠋ in this title" } })
  eq(
    vim.api.nvim_buf_get_name(session.buf),
    "gents://" .. session.id .. "/codex · Keep ⠋ in this title"
  )
  eq(ready_count, 0)
end

T["Codex title generation spinners do not turn placeholders into titles"] = function()
  local session = new_stream("codex")
  for _, frame in ipairs({ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }) do
    for _, placeholder in ipairs({
      "",
      "Codex",
      "019C6E27-E55B-73D1-87D8-4E01F1F75043",
      session.cwd,
      vim.fs.basename(session.cwd),
    }) do
      send(session, { "Task", frame .. " " .. placeholder })
      eq(session.title, nil)
      send(session, { "Task", placeholder .. " " .. frame })
      eq(session.title, nil)
    end
  end
  eq(vim.api.nvim_buf_get_name(session.buf), "gents://" .. session.id .. "/" .. session.label)
  eq(ready_count, 0)
end

T["Codex only removes known spinners separated from the title at its edges"] = function()
  local parser = require("gents.titles").codex
  for _, title in ipairs({
    "Keep ⠋ inside",
    "⠋Attached",
    "Attached⠋",
    "⠁ Other braille",
    "Other braille ⠁",
  }) do
    eq(parser(title), title)
  end
  eq(parser("⠋ Keep this title"), "Keep this title")
  eq(parser("Keep ⠋ ⠙"), "Keep ⠋")
end

T["built-in and custom tools without parsers use cleaned terminal titles"] = function()
  require("gents.config").get().tools.cat.title = nil
  local custom, builtin = new_stream(), new_stream("gemini")
  eq(custom.title, nil)
  eq(builtin.title, nil)
  eq(observed, {})
  send(custom, { "  Custom conversation  " })
  send(builtin, { "Another conversation" })
  eq(custom.title, "Custom conversation")
  eq(builtin.title, "Another conversation")
  eq(observed, {
    { id = custom.id, title = "Custom conversation" },
    { id = builtin.id, title = "Another conversation" },
  })
  send(custom, { custom.cwd })
  eq(custom.title, nil)
  eq(observed[3], { id = custom.id })
end

T["explicit parser opt-outs disable both generic and built-in title reporting"] = function()
  require("gents.config").get().tools.cat.title = false
  require("gents.config").get().tools.claude.title = false
  local custom, builtin = new_stream(), new_stream("claude")
  send(custom, { "Disabled terminal title" })
  send(builtin, { "✳ Disabled title" })
  eq(custom.title, nil)
  eq(builtin.title, nil)
  eq(observed, {})
end

T["exited sessions retain their final title and ignore late requests"] = function()
  local session = H.new({
    cmd = { "sh", "-c", [[printf '\033]2;Final conversation\007\033]2;\007']] },
  })
  H.wait(function()
    return session.state == "exited"
  end)
  vim.api.nvim_exec_autocmds("TermRequest", {
    buffer = session.buf,
    data = { sequence = "\027]2;Late title", terminator = "\007", cursor = { 1, 0 } },
  })
  eq(session.title, "Final conversation")
  eq(gents.status()[1].title, session.title)
  eq(observed, { { id = session.id, title = "Final conversation" } })
end

T["closing a session discards remaining title updates in the same output"] = function()
  local session = H.new({
    cmd = {
      "sh",
      "-c",
      [[read signal; printf '\033]2;Close now\007\033]2;Late title\007'; exec cat]],
    },
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "GentsSessionTitle",
    once = true,
    callback = function()
      gents.close(session.id)
    end,
  })
  vim.fn.chansend(session.job, "go\n")
  H.wait(function()
    return session.state == "exited"
  end)
  eq(gents.sessions(), {})
  eq(requests[session.buf], 2)
  eq(session.title, "Close now")
  eq(observed, { { id = session.id, title = "Close now" } })
end

T["ordinary terminal titles do not emit plugin events"] = function()
  local buf = vim.api.nvim_get_current_buf()
  local job = vim.fn.jobstart(
    { "sh", "-c", [[printf '\033]2;Ordinary terminal\007']] },
    { term = true }
  )
  eq(vim.fn.jobwait({ job }, 2000), { 0 })
  H.wait(function()
    return (requests[buf] or 0) == 1
  end)
  eq(observed, {})
  eq(ready_count, 0)
end

return T
