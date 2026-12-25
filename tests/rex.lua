-- A real executable checks argv, stdin and delayed completion. The packaged
-- Rex script has separate API-level tests in test_rex_script.lua.
local M = {}
local H = require("tests.helpers")
---@type string?, string?, string?, string?
local path, session, block, parent
---@type string
local dir
local notify = vim.notify
---@type string[]
M.messages = {}

local fake = [=[#!/bin/sh
cd "${0%/*}" || exit 1
[ "$#" = 10 ] && [ "$1 $2 $3 $4 $5 $6 $7 $8 $9" = "--autostart=false do -s block:editor -b block:editor --json --args -" ] || exit 2
[ -f "${10}" ] && [ "${10##*/}" = "gents-rex.lua" ] || exit 3
data=$(cat)
case "$data" in
  *'"target":'*) kind=operation ;;
  *'"machine":true'*) kind=machine ;;
  *) kind=session ;;
esac
if [ -f "$kind-delay" ]; then sleep 0.1; fi
if [ -f "$kind-once" ]; then
  cat "$kind-once"
  mv "$kind-once" "$kind-done"
else
  cat "$kind"
fi
printf '%s\n' "$data" >> calls]=]

---@param name string
---@param data table
function M.write(name, data)
  vim.fn.writefile({ vim.json.encode(data) }, dir .. "/" .. name)
end

---@param id string
---@param group integer
---@return gents.RexPane
function M.pane(id, group)
  return {
    id = "rex:block:" .. id,
    block_id = "block:" .. id,
    group = group,
    origin = "block:editor",
    origin_session = "here",
    origin_window = "main",
    window_id = group == 2 and "main" or "other",
    session_id = group == 4 and "there" or "here",
    server = dir,
    host_id = "local",
    pid = 57,
    cwd = "/app",
    label = "Pane",
    tab = group == 2 and "Source" or "Tests",
    workspace = group == 4 and "Work" or "Home",
    title = id,
  }
end

---@param panes gents.RexPane[]
---@param partial? boolean
function M.inventory(panes, partial)
  local result = { panes = panes, server = dir, session_id = "here", partial = partial == true }
  M.write("machine", result)
  result.panes = {}
  for _, pane in ipairs(panes) do
    if pane.group ~= 4 then
      table.insert(result.panes, pane)
    end
  end
  M.write("session", result)
end

---@param msg string
local function capture(msg)
  table.insert(M.messages, msg)
end

function M.start()
  H.reset()
  dir = vim.fn.tempname()
  vim.fn.mkdir(dir)
  vim.fn.writefile(vim.split(fake, "\n", { plain = true }), dir .. "/rex")
  vim.fn.setfperm(dir .. "/rex", "rwx------")
  path, block, session, parent = vim.env.PATH, vim.env.REX_BLOCK, vim.env.REX_SESSION, vim.env.NVIM
  vim.env.PATH = dir .. ":" .. assert(path)
  vim.env.REX_BLOCK, vim.env.REX_SESSION, vim.env.NVIM = "block:editor", nil, nil
  notify, M.messages = vim.notify, {}
  vim.notify = capture
  M.write("operation", { ok = true })
  M.inventory({})
end

function M.stop()
  vim.env.PATH, vim.env.REX_BLOCK, vim.env.REX_SESSION, vim.env.NVIM = path, block, session, parent
  vim.notify = notify
  vim.fn.delete(dir, "rf")
  H.reset()
end

---@return gents.rex.Request[]
function M.calls()
  local calls = {}
  if vim.fn.filereadable(dir .. "/calls") == 1 then
    for _, line in ipairs(vim.fn.readfile(dir .. "/calls")) do
      table.insert(calls, vim.json.decode(line))
    end
  end
  return calls
end

---@param index integer
---@return gents.rex.Request
function M.wait(index)
  H.wait(function()
    return #M.calls() >= index
  end)
  return M.calls()[index]
end

return M
