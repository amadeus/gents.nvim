# Use existing Codex panes in Rex

Keep Neovim in one [Rex](https://www.superlogical.com/rex) pane and Codex
in another. In Neovim, select a few lines and run `:Gents send line selection`.
The agent receives a file reference followed by the selected code. With one
agent in scope the paste goes straight to it. With several, pick one first.

## Choose how far to look

| Command                        | What it does                                                       |
| ------------------------------ | ------------------------------------------------------------------ |
| `:Gents`                       | List Neovim agents, this Rex tab, then other tabs in this session. |
| `:Gents!`                      | Add agents in other Rex sessions on this machine to that list.     |
| `:Gents send file --no-focus`  | Send to an agent in the ordinary scope and keep editing.           |
| `:Gents! send file --no-focus` | Choose an agent on this machine and keep editing.                  |
| `:Gents! actions`              | Choose Send, Focus or Pick with machine scope.                     |

Use `!` for one invocation. Without an explicit target, machine scope always
asks you to choose, even for one agent. It never searches other hosts or
submits a message. An empty machine search reports no matches. An ordinary
empty search keeps the New Session workflow.

Read the first icon to see where each agent runs. Neovim uses `●` and `○`
for visible and hidden sessions. Rex uses `◫` for this tab, `▤` for another
tab and `▦` for another session. A different session's name follows the
title. In Snacks, mini.pick and Telescope, you can type a tab name to find
its agents even though the rows omit tab names. To change the icons, see
`:help gents-config.icons`.

In the Snacks destination picker, press Alt-A (`<A-a>`) in the input or list
to widen or narrow the search. The title shows the scope. Keep typing while
other sessions load. Your query and highlighted agent survive a switch when
that agent still matches. Press Enter to choose. Resuming a closed gents.nvim
picker in Snacks starts a fresh local browse, so a previous send cannot run
again.

For example, add these mappings to your Neovim config.

```lua
vim.keymap.set("n", "<leader>ab", "<cmd>Gents pick<cr>")
vim.keymap.set("n", "<leader>aA", "<cmd>Gents!<cr>")
vim.keymap.set("n", "<leader>sf", "<cmd>Gents send file<cr>")
vim.keymap.set("n", "<leader>sF", "<cmd>Gents! send file<cr>")
vim.keymap.set("x", "<leader>sV", "<cmd>Gents! send selection<cr>")
```

## Target a specific pane

Use `:Gents! send file --target rex:block:<uuid>`, replacing the selector
with a full ID from completion or the Lua API. Completion uses the last scan
for that scope. Exact Neovim labels take precedence. A pane reference from
`destinations()` identifies the specific process even if a label collides.

```lua
local gents = require("gents")
gents.destinations(function(entries, partial)
  if partial then
    vim.notify("Some Rex panes could not be checked")
  end
  for _, entry in ipairs(entries) do
    if type(entry.id) == "string" then
      print(entry.workspace, entry.tab, entry.title or entry.label, entry.id)
    end
  end
end, { scope = "machine" })
```

Pass the chosen entry as `target`. Omit `scope` for this Rex session.

```lua
require("gents").send({ "file" }, { target = pane, scope = "machine", focus = false })
```

The pane must still be in scope with the same foreground Codex process.
Closing it, moving it or returning to the shell cancels the operation.
Rex owns the terminal. Neovim's layouts, hide and close apply only to
embedded sessions.

## Paste and focus

For a file inside the receiving Codex working directory, gents.nvim sends a
relative reference. For other files, or an unknown working directory, it
sends an absolute path. This applies to file and line references, diagnostics,
quickfix and location lists. Custom text and code stay verbatim.

The receiver must be an interactive foreground Codex process reporting its
own status with bracketed paste enabled. An approval, question or sign-in
prompt can block delivery. Use `:Gents focus` to inspect the pane. Only
Lua's `submit = true` requests an extra Enter. If Rex cannot confirm a
paste, check the composer before trying again.

By default, Rex focuses the chosen pane. To jump to another tab, even in
the same session, enable **Remote Control** in the Rex app that owns the
editor pane. gents.nvim focuses the chosen pane in Rex, then asks that app
to display the exact tab containing it. If the app refuses the switch within
a session, gents.nvim tries to restore editor focus without overriding a
newer pane choice. If you see a warning about the displayed tab, check the
tab before typing. A paste may already have reached Codex.

Focusing a pane in the current tab works without Remote Control. Use
`--no-focus` to send to any eligible pane without switching tabs or changing
the last return destination.

## Optional return shortcut

Once Codex has focus, Rex handles your keys. To jump back to the exact
Neovim pane, load the supplied [custom action](https://www.superlogical.com/rex/docs/customize/actions)
on the local Rex server. In Neovim, find the installed file with
`:lua print(vim.api.nvim_get_runtime_file("scripts/gents-rex-return.lua", false)[1])`.

For a Rex config that already has a `panes` mode on Ctrl-W, add the following
after the mode definition, using the path printed above.

```lua
dofile("/absolute/path/to/gents.nvim/scripts/gents-rex-return.lua")
rex.bind("panes/a", "gents_nvim_return")
```

Run `rex config reload` to load the binding. After a successful jump through
gents.nvim, press Ctrl-W then `a` in Codex. The most recent editor to focus
that pane on this client wins. Rex keeps the IDs in memory for up to twelve
hours and checks both processes before returning. A server restart or config
reload clears the record. This binding is optional. Ordinary Rex navigation
always works.

## Availability

Discovery needs a top-level Neovim in Rex, a nonempty `REX_BLOCK`, the Rex
CLI on `PATH`, and the Codex tool enabled. No setup is needed. Run
`:checkhealth gents` to check local availability. A failed scan never chooses
an agent automatically. Run the command again to retry.

To limit gents.nvim to embedded sessions, use
`require("gents").setup({ disable_rex_sessions = true })`. The
[`rex_pane_title` option](titles.md) and terminal status reporting are
independent.
