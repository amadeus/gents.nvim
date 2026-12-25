---@meta

---Normalize a CLI terminal title; nil means the current conversation is unnamed.
---@alias gents.TitleParser fun(title: string, session: gents.Session): string?

---Build arguments selecting a saved conversation in the launch directory.
---@alias gents.ResumeArgs fun(identifier: string, cwd: string): string[]

---@class gents.Tool
---@field name string
---@field cmd string[]
---@field env? table<string, string|false>
---@field url? string
---@field location? fun(path: string, range?: gents.Range): string
---@field title? gents.TitleParser|false Uses the terminal title without a parser; false disables reporting.
---@field resume? gents.ResumeArgs|false Select a saved conversation; false disables support.
---@field resume_last? string[]|false Continue the most recent conversation in the launch directory.
---@field enabled? boolean

---Tool fields supplied to setup; the table key supplies the name.
---@class gents.ToolOverride
---@field cmd? string[]
---@field env? table<string, string|false>
---@field url? string
---@field location? fun(path: string, range?: gents.Range): string
---@field title? gents.TitleParser|false Uses the terminal title without a parser; false disables reporting.
---@field resume? gents.ResumeArgs|false Select a saved conversation; false disables support.
---@field resume_last? string[]|false Continue the most recent conversation in the launch directory.
---@field enabled? boolean

---Evaluated when a float opens and on VimResized.
---@alias gents.FloatValue number|fun(): number

---Partial float defaults. Width/height in (0, 1] are screen proportions; cell sizes round down.
---@class gents.FloatOptions: vim.api.keyset.win_config
---@field width? gents.FloatValue
---@field height? gents.FloatValue
---@field row? gents.FloatValue
---@field col? gents.FloatValue

---An inline float layout, or the complete floating-window defaults after setup.
---@class gents.FloatConfig: gents.FloatOptions
---@field width gents.FloatValue
---@field height gents.FloatValue

---An Ex command that creates a window, "float", "current", inline float options,
---or a callback that creates or chooses a window; the plugin assigns its buffer.
---@alias gents.Layout string|gents.FloatConfig|fun(): integer

---@class gents.NewOptions
---@field cmd? string[] Complete argv override; mutually exclusive with args and resume.
---@field args? string[]
---@field resume? string Saved CLI conversation selector, independent of the Gents session ID.
---@field auto_resume? boolean Continue the most recent conversation; defaults to the auto_resume setting.
---@field layout? gents.Layout
---@field label? string

---@class gents.ResumeAtCursorOptions: gents.NewOptions
---@field cmd? nil Complete argv overrides are not supported.
---@field resume? nil The selector is taken from the reference under the cursor.

---@alias gents.Scope "session"|"machine"

---@class gents.ScopeOptions
---@field scope? gents.Scope Include other local Rex sessions only with "machine".

---@class gents.ShowOptions: gents.ScopeOptions
---@field layout? gents.Layout Explicit placement; preserves existing session views.

---@class gents.HideOptions
---@field all? boolean Hide all visible sessions in the current tab; mutually exclusive with a target.

---@class gents.ToggleOptions
---@field layout? gents.Layout|false Explicit placement; nil uses memory, false uses normal show behavior.

---@class gents.SendOptions: gents.ScopeOptions
---@field target? gents.DestinationTarget
---@field submit? boolean Send Enter after pasting; defaults to false.
---@field focus? boolean Focus the destination and enter terminal input; defaults to true.

---Session picker markers and status glyphs; override any value independently.
---@class gents.IconsOptions
---@field visible? string
---@field hidden? string
---@field rex_same_tab? string Codex in this Rex tab.
---@field rex_other_tab? string Codex in another tab of this Rex session.
---@field rex_other_session? string Codex in another local Rex session.
---@field idle? string Separator shown for idle sessions and sessions without status.
---@field working? string
---@field blocked? string Waiting on the user without a more specific kind.
---@field question? string
---@field permission? string
---@field auth? string
---@field done? string
---@field error? string

---@class gents.Icons: gents.IconsOptions
---@field visible string
---@field hidden string
---@field rex_same_tab string
---@field rex_other_tab string
---@field rex_other_session string
---@field idle string
---@field working string
---@field blocked string
---@field question string
---@field permission string
---@field auth string
---@field done string
---@field error string

---@class gents.SetupOptions
---@field layout? gents.Layout
---@field float? gents.FloatOptions
---@field buflisted? boolean List newly created session buffers in normal buffer lists; defaults to false.
---@field insert_on_focus? boolean Enter terminal input when focusing a live session; defaults to false.
---@field extend_gf? boolean Extend Normal-mode gf for conversation references; defaults to false.
---@field terminal_status? boolean Relay native program status to the host terminal using OSC 7501; defaults to false.
---@field rex_pane_title? boolean Show the oldest running session's title in its host Rex pane; defaults to false.
---@field disable_rex_sessions? boolean Disable discovery and control of existing Codex panes in Rex.
---@field picker? gents.Picker
---@field picker_help? boolean Show binding hints in the built-in Snacks picker; defaults to true.
---@field icons? gents.IconsOptions
---@field auto_resume? boolean Continue the most recent conversation in new sessions; defaults to false.
---@field on_exit? "keep"|"close"
---@field tools? table<string, gents.ToolOverride|false>
---@field prompts? table<string, gents.Item[]>
---@field keys? gents.Keymap[]

---@class gents.Config
---@field layout gents.Layout
---@field float gents.FloatConfig
---@field buflisted boolean
---@field insert_on_focus boolean
---@field extend_gf boolean
---@field terminal_status boolean
---@field rex_pane_title boolean
---@field disable_rex_sessions boolean
---@field picker? gents.Picker
---@field picker_help boolean
---@field icons gents.Icons
---@field auto_resume boolean
---@field on_exit "keep"|"close"
---@field tools table<string, gents.Tool>
---@field prompts table<string, gents.Item[]>
---@field keys gents.Keymap[]

---@alias gents.SessionState "starting"|"ready"|"exited"

---@alias gents.Destination gents.Session|gents.RexPane
---@alias gents.DestinationTarget gents.Target|gents.RexPane

---A snapshot of an existing Codex process. Rex owns the pane and its job.
---@class gents.RexPane
---@field id string Full selector, including the rex: prefix.
---@field block_id string
---@field session_id string
---@field window_id string
---@field server string
---@field host_id string
---@field origin string
---@field origin_session string
---@field origin_window string
---@field client? string
---@field pid integer
---@field cwd? string
---@field label string
---@field tab string
---@field workspace string
---@field title? string
---@field status? {state: gents.ProgramState, kind?: gents.ProgramKind}
---@field group integer 2 for this tab, 3 for this session, 4 for another session.

---@class gents.SessionEvent
---@field id integer
---@field win? integer
---@field exit_code? integer

---@class gents.SendEvent
---@field id integer
---@field submit boolean

---@class gents.TitleEvent
---@field id integer
---@field title? string Absent when the conversation becomes unnamed.

---@class gents.AgentEvent
---@field id integer
---@field label string
---@field tool string
---@field buf integer
---@field win? integer A window showing the session in the current tab; focused view preferred.
---@field visible boolean Shown in a window in the current tab.
---@field focused boolean
---@field title? string Conversation title, distinct from a native record title.

---@alias gents.ProgramState "idle"|"working"|"blocked"|"done"|"error"
---@alias gents.ProgramKind "permission"|"question"|"auth"
---@alias gents.StatusReason "report"|"clear"|"exit"|"close"|"buffer"|"shutdown"|"evicted"

---Complete native snapshot; omitted fields are not retained from earlier reports.
---@class gents.ProgramStatus
---@field state gents.ProgramState
---@field kind? gents.ProgramKind
---@field msg? string
---@field progress? integer
---@field app? string Explicit producer app; relay resolves ancestor inheritance.
---@field title? string Native record title.

---@class gents.ReadyEvent: gents.AgentEvent
---@field record_id string Native ID; empty string is the embedded terminal's root.
---@field current gents.ProgramStatus Completion or input-waiting snapshot.

---@class gents.StatusChangedEvent: gents.AgentEvent
---@field record_id string Native ID; empty string is the embedded terminal's root.
---@field previous? gents.ProgramStatus Absent on creation.
---@field current? gents.ProgramStatus Absent on removal.
---@field reason gents.StatusReason

---@class gents.Status
---@field id integer
---@field tool string
---@field label string
---@field title? string Conversation title; does not change the targeting label.
---@field visible boolean Shown in a window in the current tab.
---@field state gents.SessionState
---@field cwd string

---Inclusive endpoints: one-based rows and zero-based byte columns.
---@class gents.Range
---@field kind "char"|"line"|"block"
---@field start { [1]: integer, [2]: integer }
---@field finish { [1]: integer, [2]: integer }

---@class gents.Context
---@field win integer
---@field buf integer
---@field cwd string
---@field cursor { [1]: integer, [2]: integer }
---@field range? gents.Range

---@class gents.Provider
---@field desc string
---@field render fun(ctx: gents.Context): gents.Part[]|nil

---@alias gents.Part { text: string }|{ path: string, range?: gents.Range }|{ code: string, ft?: string }
---@alias gents.Item string|gents.Part|{ any: gents.Item[] }|fun(ctx: gents.Context): gents.Part[]|nil
---@alias gents.CommandName "actions"|"close"|"focus"|"hide"|"new"|"pick"|"rex-title"|"send"|"toggle"
---@alias gents.KeyAction gents.CommandName
---@alias gents.KeyMode "n"|"i"|"x"|"s"|"v"|"t"

---@class gents.Keymap
---@field [1] string
---@field [2] gents.KeyAction|fun()
---@field mode? gents.KeyMode|gents.KeyMode[]
