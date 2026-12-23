-- daily-note.lua
--
--   * going to a daily note -- `:DailyNoteFor [YYYY-MM-DD]` and `<leader>nD`
--     open or create the note for any date (prompting via `vim.ui.input`
--     when none is given) from that day's weekday/Saturday/Sunday template.
--     Today's note keeps `:DailyNote`, `<leader>nt` (`:ObsidianToday`) and
--     the system-wide nvim-daily-note script (`M.open()`). A window already
--     showing a note is focused instead of being opened a second time.
--   * catching what lands in it -- a float with a `<Tab>` between `#### Tasks`
--     (a `- [ ]` checkbox, the convention the vault's task tooling reads) and
--     `## Log` (a `- **HH:MM**` line), because those are the two sections of
--     the day that get written from outside it. A task
--     goes straight under its heading -- newest first, never under one of the
--     `##### Goal:` subsections the section can hold -- while a log line
--     appends to the end of its section, after the day's earlier stamps.
--
-- The float, the section rules and the write path are custom.note-capture's.
-- What lives here is which section each entry belongs to, how it is spelled,
-- and what "go to the daily note" means when it is already open somewhere.

local core = require("custom.note-capture")

local M = {}

local DEFAULT_TASK_HEADING = "#### Tasks"
local DEFAULT_LOG_HEADING = "## Log"

--- A `g:` override for a heading, so a vault that renames a section does not
--- need this module patched.
---@param name string
---@param default string
---@return string
local function heading_or(name, default)
  local value = vim.g[name]
  if type(value) == "string" and value ~= "" then
    return value
  end
  return default
end

--- A task is a checkbox, which is the shape the rest of the vault's tooling
--- reads: checkmate archives `- [x]` items into `## Archived`, and
--- `obsidian-task-filter.lua` greps for `- [ ]`.
---@param text string
---@return string[]
local function task_bullet(text)
  return core.bullet_lines(text, "- [ ] ", "")
end

--- A log line carries the clock, not the date: the section already sits under a
--- dated note and every existing entry reads `- **17:29** ...`.
---@param text string
---@return string[]
local function log_bullet(text)
  if not core.flag("daily_note_log_timestamp", true) then
    return core.bullet_lines(text, "- ", "")
  end
  return core.bullet_lines(text, "- **" .. os.date("%H:%M") .. "** ", "")
end

--- The capture float's modes, in the order <Tab> walks them: a task first,
--- because that is the one that must not be lost.
---
--- The task lands at the *top* of `#### Tasks` (reverse chronological order)
--- for a structural reason, not an aesthetic one: the section carries
--- `##### Goal: <name>` subsections, and an end-of-section append would file
--- the new task under the last goal. The log stays at the bottom, where the
--- day's stamps read in the order they happened.
---@return core.CaptureMode[]
local function modes()
  return {
    {
      name = "task",
      label = "Task",
      title = "Task > ",
      heading = heading_or("daily_note_task_heading", DEFAULT_TASK_HEADING),
      place = "top",
      bullet = task_bullet,
    },
    {
      name = "log",
      label = "Log",
      title = "Log > ",
      heading = heading_or("daily_note_log_heading", DEFAULT_LOG_HEADING),
      bullet = log_bullet,
    },
  }
end

--- The window showing `buf`, in any tabpage, or nil when it is not displayed.
---@param buf integer
---@return integer|nil
local function note_window(buf)
  for _, tabpage in ipairs(vim.api.nvim_list_tabpages()) do
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
        return win
      end
    end
  end
end

--- Focus the window already showing `path` (in any tabpage), or put its loaded
--- buffer in the current window when nothing displays it. Returns false when
--- no buffer holds `path`.
---@param path string
---@return boolean
local function focus_loaded(path)
  local buf = core.buffer_for(path)
  if not buf then
    return false
  end
  local win = note_window(buf)
  if win then
    vim.api.nvim_set_current_win(win)
  else
    vim.api.nvim_win_set_buf(0, buf)
  end
  return true
end

--- Open today's daily note, focusing the window that already shows it.
---
--- "Focus, do not duplicate" is the whole requirement: `:edit` on a note that
--- is already displayed in another window would give the same buffer two
--- visible views, and the hotkey's promise -- that the note you are looking at
--- _is_ the one with today's tasks -- would be quietly false. A window in any
--- tabpage counts, because a note captured into earlier today is usually still
--- open in whatever tab you left it in.
---@return string path
function M.open()
  local path = core.daily_note_path()
  if focus_loaded(path) then
    return path
  end

  -- Not loaded: obsidian.nvim creates the note with the vault's folder,
  -- frontmatter and template rules. It does not open a buffer, and it
  -- substitutes only the {{token}} form, so the template's
  -- {DATE}/{DayOfTheWeek} heading is filled in here before the note is
  -- opened (the pair is Python-compatible; the vault's backfill uses it).
  local obsidian = package.loaded["obsidian"]
  if obsidian and obsidian.get_client then
    core.apply_daily_template()
    pcall(function()
      obsidian.get_client():today()
    end)
  end

  core.ensure_file(path)
  core.render_daily_note(path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  return path
end

--- Parse `input` into noon local epoch time and a canonical `YYYY-MM-DD`
--- string, or nil when it is not a real calendar day. `os.time` silently
--- normalises 2026-02-30 into March, so the round-trip check is what rejects
--- impossible dates. Accepts `-` or `/` separators and unpadded month/day;
--- noon keeps the date clear of DST and midnight edges.
---@param input string
---@return integer|nil ts, string|nil date
local function parse_date(input)
  if type(input) ~= "string" then
    return nil
  end
  local y, m, d = vim.trim(input):gsub("/", "-"):match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$")
  if not y then
    return nil
  end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m < 1 or m > 12 or d < 1 or d > 31 then
    return nil
  end
  local ts = os.time({ year = y, month = m, day = d, hour = 12 })
  if not ts or os.date("%Y-%m-%d", ts) ~= string.format("%04d-%02d-%02d", y, m, d) then
    return nil
  end
  return ts, string.format("%04d-%02d-%02d", y, m, d)
end

--- Open (creating when missing) the daily note for `input` (e.g. "2026-12-25").
---
--- Filed under docs/30-dailynotes/YYYY/MM/YYYY-MM-DD.md via obsidian.nvim's
--- daily_notes settings, built from that date's own weekday/Saturday/Sunday
--- template, with its heading and `@due({date} ...)` tags stamped with that
--- date -- never today. An existing note is never overwritten, and a window
--- already showing it is focused rather than opening a second view.
---@param input string
---@return string|nil path, string|nil err
function M.open_for_date(input)
  local ts = parse_date(input)
  if not ts then
    local err = string.format("bad date %q, expected YYYY-MM-DD (a real calendar date)", tostring(input))
    vim.notify(err, vim.log.levels.ERROR, { title = "Daily note" })
    return nil, err
  end

  -- obsidian.nvim is lazy on ft=markdown: load it on demand so pressing the
  -- keymap from a dashboard or non-markdown buffer still creates the note
  -- through obsidian.nvim (frontmatter id/aliases/tags + template), not the
  -- bare template copy. Falls back cleanly when the plugin is absent.
  if package.loaded["obsidian"] == nil then
    pcall(require, "obsidian")
  end

  local path = core.daily_note_path(ts)
  if focus_loaded(path) then
    return path
  end

  local obsidian = package.loaded["obsidian"]
  if obsidian and obsidian.get_client then
    core.apply_daily_template(ts)
    pcall(function()
      local client = obsidian.get_client()
      if client._daily then
        client:_daily(ts)
      end
    end)
  end

  local ok, err = core.ensure_file(path, ts)
  if not ok then
    vim.notify(err or ("could not create " .. path), vim.log.levels.ERROR, { title = "Daily note" })
    return nil, err
  end
  core.render_daily_note(path, ts)
  vim.cmd.edit(vim.fn.fnameescape(path))
  return path
end

--- Prompt for a date with `vim.ui.input` and open/create its daily note.
--- Cancelling (`<Esc>`) or confirming an empty prompt does nothing at all.
function M.prompt_for_date()
  vim.ui.input({ prompt = "Daily note date (YYYY-MM-DD): " }, function(input)
    if input == nil or vim.trim(input) == "" then
      return
    end
    M.open_for_date(input)
  end)
end

--- Open the capture float. `<Tab>` switches between task and log.
---
--- The float opens on the window already showing the note when there is one.
--- A note left open in another split or tab is the note the hotkey means, and
--- a float that appears somewhere else looks like the hotkey did nothing -- the
--- entry still lands, silently, in the note nobody is looking at. When the note
--- is not displayed the float simply opens where it was asked for.
---@param opts { mode: string|?, oneshot: boolean|? }|nil
function M.capture(opts)
  opts = opts or {}

  local buf = core.buffer_for(core.daily_note_path())
  local win = buf and note_window(buf)
  if win then
    vim.api.nvim_set_current_win(win)
  end
  core.capture({
    modes = modes(),
    mode = opts.mode,
    oneshot = opts.oneshot,
  })
end

function M.setup()
  vim.keymap.set("n", "<leader>nD", function()
    M.prompt_for_date()
  end, { desc = "Open or create daily note for a date" })

  vim.keymap.set("n", "<leader>nA", function()
    M.capture()
  end, { desc = "Capture a task or log into today's daily note" })

  vim.api.nvim_create_user_command("DailyNote", function()
    M.open()
  end, { desc = "Open today's daily note, focusing the window already showing it" })

  vim.api.nvim_create_user_command("DailyNoteFor", function(cmd)
    if cmd.args ~= "" then
      M.open_for_date(cmd.args)
    else
      M.prompt_for_date()
    end
  end, {
    nargs = "?",
    desc = "Open or create the daily note for a YYYY-MM-DD date (prompts when omitted)",
  })

  vim.api.nvim_create_user_command("DailyNoteCapture", function(cmd)
    M.capture({ mode = cmd.args ~= "" and cmd.args or nil, oneshot = cmd.bang })
  end, {
    nargs = "?",
    bang = true,
    desc = "Capture a task or log into today's daily note (:DailyNoteCapture! quits when done)",
  })

  -- Publish the RPC address for the external trigger. VimEnter rather than
  -- setup() so the address exists before anything can try to reach it. Both
  -- this and the tangent module call ensure_server(); the first one wins and
  -- the other sees the socket already there.
  vim.api.nvim_create_autocmd("VimEnter", {
    group = vim.api.nvim_create_augroup("DailyNoteCaptureServer", { clear = true }),
    once = true,
    callback = function()
      core.ensure_server()
    end,
  })
end

return M
