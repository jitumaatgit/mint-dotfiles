-- Self-check for daily-note.lua. Run via ./smoke.sh at the repo root, or
-- directly with:
--   nvim --headless -u NONE -i NONE -l home/.config/nvim/lua/custom/daily-note_test.lua
--
-- `-u NONE` on purpose, like the tangent self-check: the modules are vanilla
-- Lua, so the checks run without LazyVim in the way, and `-i NONE` keeps the
-- register assertions meaningful. Nothing here writes to the real vault -- the
-- engine's append is stubbed out for the float checks and its daily-note
-- resolution is pointed at a temp file for the navigation ones.
--
-- Cases that pin a decision rather than a bug: which section each entry belongs
-- to and how it is spelled (a `- [ ]` checkbox in `#### Tasks`, a `- **HH:MM**`
-- line in `## Log`), the level-aware insert stopper that keeps a `####` capture
-- from running past the next `##`, and focus-over-duplication, which is the
-- requirement the hotkey exists for.

local here = (arg and arg[0] or debug.getinfo(1, "S").source:sub(2)):match("^(.*)[/\\][^/\\]*$") or "."
local root = vim.fn.fnamemodify(here, ":h:h")
package.path = ("%s/lua/?.lua;%s/lua/?/init.lua;%s"):format(root, root, package.path)
vim.opt.runtimepath:prepend(root)

local M = require("custom.daily-note")
local core = require("custom.note-capture")

local failed = 0
local function check(what, got, want)
  if got ~= want then
    failed = failed + 1
    print(("FAIL  %s\n        got  %s\n        want %s"):format(what, tostring(got), tostring(want)))
  else
    print("ok    " .. what)
  end
end

local notices = {}
vim.notify = function(msg, level)
  notices[#notices + 1] = { msg = msg, level = level }
end

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
local function read(path)
  return vim.fn.readfile(path)
end
local joined = table.concat
--- Line number of the first line matching the Lua pattern, or nil.
local function index_of(lines, pattern)
  for i, line in ipairs(lines) do
    if line:match(pattern) then
      return i
    end
  end
end

-- A daily note shaped like the template: a To-Do section holding `#### Tasks`,
-- and a `## Log` section holding stamped lines.
local function daily_note()
  return {
    "# 2026-10-08 Thursday",                                            -- 1
    "## Summary",                                                       -- 2
    "",                                                                 -- 3
    "## Journal",                                                       -- 4
    "",                                                                 -- 5
    "### To-Do",                                                        -- 6
    "#### Top 3 Most Important Goals Today",                            -- 7
    "> _If I only accomplish one thing today, what should it be?_",     -- 8
    "-",                                                                -- 9
    "#### time blocking",                                               -- 10
    "- **Time Blocking:** Dedicate specific hours to specific domains", -- 11
    "#### Tasks",                                                       -- 12
    "- [x] have omp deindex omp session transcripts from hister.",      -- 13
    "",                                                                 -- 14
    "## Notepad",                                                       -- 15
    "",                                                                 -- 16
    "## Notes created today",                                           -- 17
    "",                                                                 -- 18
    "## Log",                                                           -- 19
    "**Days Sober:**",                                                  -- 20
    "**Hours of Sleep:**",                                              -- 21
    "- **17:29** broke night doing m with Jess.",                       -- 22
    "",                                                                 -- 23
    "## Related Notes",                                                 -- 24
    "* [[2026-10-01]]",                                                 -- 25
  }
end

print("-- entry shape")
local task = core.bullet_lines("call VOA back", "- [ ] ", "")
check("task opens a checkbox", task[1], "- [ ] call VOA back")
check("task carries no stamp", task[1]:match("%d%d:%d%d"), nil)
local log = core.bullet_lines("sat down to study", "- **" .. os.date("%H:%M") .. "** ", "")
check("log line carries the clock", log[1]:match("^%- %*%*%d%d:%d%d%*%* sat down to study$") ~= nil, true)
check("log line carries no date", log[1]:match("%d%d%d%d%-%d%d%-%d%d"), nil)
local multi = core.bullet_lines("first\nsecond", "- [ ] ", "")
check("wrapped task indents the continuation", multi[2], "  second")

print("-- insert point")
local lines = daily_note()
local out = core.insert(lines, "#### Tasks", task, "top")
check("task lands directly under the heading", index_of(out, "^%- %[ %] call VOA back$"), 13)
check(
  "the existing task is pushed down, not disturbed",
  out[14],
  "- [x] have omp deindex omp session transcripts from hister."
)
check(
  "the time-blocking list above stays where it is",
  out[11],
  "- **Time Blocking:** Dedicate specific hours to specific domains"
)
check("blank line before the next heading survives", out[15], "")
check("the next heading does not move", out[16], "## Notepad")
check("input is not mutated", lines[13], "- [x] have omp deindex omp session transcripts from hister.")
check("exactly one line added", #out, #lines + 1)

-- The reason "top" exists: a `#### Tasks` section that carries `##### Goal:`
-- subsections. An end-of-section append files the new task under the last
-- goal; the top placement must not.
local goals = {
  "#### Tasks",
  "- [ ] existing loose task",
  "##### Goal: get dental under control",
  "- [ ] research silicone soft dentures",
  "",
  "## Notepad",
}
out = core.insert(goals, "#### Tasks", { "- [ ] call VOA back" }, "top")
check("task lands under the heading, not under the goal", index_of(out, "^%- %[ %] call VOA back$"), 2)
check("the loose task is pushed below the new one", out[3], "- [ ] existing loose task")
check("the goal subsection is untouched", out[4], "##### Goal: get dental under control")
check(
  "the default placement still appends to the section end",
  core.insert(goals, "#### Tasks", { "- [ ] x" })[5],
  "- [ ] x"
)

out = core.insert(daily_note(), "## Log", log)
check("log lands at the end of its section", index_of(out, "^%- %*%*%d%d:%d%d%*%* sat down to study$"), 23)
check("the stats lines above it stay put", out[20], "**Days Sober:**")
check("the blank separator before the next heading stays put", out[24], "")
check("the next heading moves by one line", out[25], "## Related Notes")

out = core.insert({ "# note", "## Operations", "- [x] a" }, "#### Tasks", task, "top")
check("missing section gets a blank line before it", out[4], "")
check("missing section is appended", out[5], "#### Tasks")
check("missing section: entry follows", out[6], "- [ ] call VOA back")

print("-- which section the float writes to")
-- Stub the engine so no file is touched and the heading each mode chose is
-- visible: this is the only place the mode table is observable from outside.
local appended = {}
local real_append = core.append
core.append = function(path, heading, bullets, place)
  local target = path or core.daily_note_path()
  appended[#appended + 1] = { path = target, heading = heading, bullets = bullets, place = place }
  return target
end

local function capture_as(mode, text)
  appended = {}
  M.capture({ mode = mode })
  local float_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(float_buf, 0, -1, false, { text })
  local map = vim.fn.maparg("<CR>", "i", false, true)
  if type(map.callback) ~= "function" then
    error("no <CR> callback in the capture float")
  end
  map.callback()
  vim.wait(200, function()
    return vim.fn.mode() == "n"
  end)
  return appended[1]
end

local wrote = capture_as("task", "email the landlord")
check("task mode writes to the tasks heading", wrote.heading, "#### Tasks")
check("task mode writes a checkbox", wrote.bullets[1]:match("^%- %[ %] email the landlord$") ~= nil, true)
check("task mode lands under the heading, newest first", wrote.place, "top")
check("the capture defaults to today's daily note", wrote.path, core.daily_note_path())
check("exactly one confirmation", #notices, 1)
check("confirmation names the kind and the file", notices[1].msg, "Task → " .. vim.fn.fnamemodify(wrote.path, ":t"))

wrote = capture_as("log", "read for an hour")
check("log mode writes to the log heading", wrote.heading, "## Log")
check("log mode writes a stamped line", wrote.bullets[1]:match("^%- %*%*%d%d:%d%d%*%* read for an hour$") ~= nil, true)
check("log mode keeps the default end-of-section placement", wrote.place, nil)

M.capture()
check("the float opens in task mode", vim.api.nvim_win_get_config(0).title[1][1]:match("Task >") ~= nil, true)
local tab = vim.fn.maparg("<Tab>", "i", false, true)
if type(tab.callback) ~= "function" then
  error("no <Tab> callback in the capture float")
end
tab.callback()
check("<Tab> moves to log mode", vim.api.nvim_win_get_config(0).title[1][1]:match("Log >") ~= nil, true)
tab.callback()
check("<Tab> wraps back to task mode", vim.api.nvim_win_get_config(0).title[1][1]:match("Task >") ~= nil, true)
local confirmations = #notices
vim.fn.maparg("<Esc>", "i", false, true).callback()
vial = nil
check("cancelling adds no confirmation", #notices, confirmations)

core.append = real_append

print("-- navigation focuses what is open")
local note = tmp .. "/daily.md"
vim.fn.writefile(daily_note(), note)
local other = tmp .. "/other.md"
vim.fn.writefile({ "# unrelated", "", "text" }, other)
local real_daily_note_path = core.daily_note_path
core.daily_note_path = function()
  return note
end

vim.cmd.edit(vim.fn.fnameescape(other))
vim.cmd.edit(vim.fn.fnameescape(note))
local daily_bufnr = vim.fn.bufnr(note)
check("today's note is a loaded buffer of its own", daily_bufnr > 0, true)
vim.cmd.edit(vim.fn.fnameescape(other))
check("some other buffer is the one on screen", vim.api.nvim_buf_get_name(0), other)

M.open()
check("navigation returns to the note", vim.api.nvim_buf_get_name(0), note)
check("navigation reuses the loaded buffer", vim.api.nvim_get_current_buf(), daily_bufnr)

-- The case the requirement is about: the note already displayed in one window
-- and another buffer in the one you are looking at.
vim.cmd("vsplit")
vim.cmd.edit(vim.fn.fnameescape(other))
local function windows_showing(buf)
  local found = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(win) == buf then
      found[#found + 1] = win
    end
  end
  return found
end
local showing = windows_showing(daily_bufnr)
check("the note is displayed in exactly one window", #showing, 1)
local other_win = vim.api.nvim_get_current_win()
M.open()
check("navigation focuses the window already showing it", vim.api.nvim_get_current_win(), showing[1])
check("no second view of the note was opened", #windows_showing(daily_bufnr), 1)

-- The capture has to move the same way, or the float opens over whatever window
-- happens to be current and the entry lands in a note nobody is looking at --
-- exactly the "nothing happened" report the hotkey generated.
--
-- Look at the *other* window first: that is the state the hotkey is pressed in,
-- and leaving focus on the note would let this check pass whether or not the
-- capture moved anything.
-- A floating window is current while it is open, so the question is where it
-- opened: closing it returns focus there, which is what the user sees.
vim.cmd("wincmd w")
check("the other window is the one on screen", vim.api.nvim_get_current_win(), other_win)
M.capture()
local float_win = vim.api.nvim_get_current_win()
check("the capture float opened in its own window", float_win ~= showing[1], true)
vim.api.nvim_win_close(float_win, false)
check("capture opens on the window already showing the note", vim.api.nvim_get_current_win(), showing[1])

core.daily_note_path = real_daily_note_path

print("-- daily template by day of week")
-- Pinned dates, so the checks mean the same thing whenever they run:
-- 2026-11-27 was a Friday, 2026-11-28 a Saturday, 2026-11-29 a Sunday.
-- Noon, so the +/- 24h of the offset commands cannot cross midnight.
local friday = os.time({ year = 2026, month = 11, day = 27, hour = 12 })
check("Friday gets the weekday template", core.daily_template(friday), "docs/50-templates/dailynote-template.md")
check(
  "Saturday gets the Saturday template",
  core.daily_template(friday + 24 * 3600),
  "docs/50-templates/saturday-dailynote-template.md"
)
check(
  "Sunday gets the Sunday template",
  core.daily_template(friday + 2 * 24 * 3600),
  "docs/50-templates/sunday-dailynote-template.md"
)
check("nil means now and is not an error", type(core.daily_template()), "string")
check("weekday template exists", vim.fn.filereadable(vim.fn.expand("~/notes/" .. core.daily_template(friday))), 1)
check(
  "Saturday template exists",
  vim.fn.filereadable(vim.fn.expand("~/notes/" .. core.daily_template(friday + 24 * 3600))),
  1
)
check(
  "Sunday template exists",
  vim.fn.filereadable(vim.fn.expand("~/notes/" .. core.daily_template(friday + 2 * 24 * 3600))),
  1
)

-- A new note is a copy of one of these three templates, so a recurring task
-- missing from one of them is missing from those days. Exactly once per
-- template: a second copy would show up twice in every note made that day.
for _, day in ipairs({ friday, friday + 24 * 3600, friday + 2 * 24 * 3600 }) do
  local template = core.daily_template(day)
  local body = table.concat(read(vim.fn.expand("~/notes/" .. template)), "\n")
  local count = 0
  for line in body:gmatch("[^\n]+") do
    if line:match("^%- %[ %] group tangents by goal") then
      count = count + 1
    end
  end
  check("one 'group tangents by goal' task in " .. template, count, 1)
end

print("-- apply_daily_template hands obsidian an absolute path")
-- obsidian.nvim's resolve_template falls back to Path:new(name), which is
-- resolved against the *process cwd*, so a vault-relative name only resolves
-- when nvim starts inside ~/notes. Stubbing the client is the only way to pin
-- this headlessly: without it a tidy-up back to M.daily_template(ts) restores
-- the cwd bug with every other check still green.
local stub_client = { opts = { daily_notes = {} } }
package.loaded["obsidian"] = {
  get_client = function()
    return stub_client
  end,
}
local function applied_template(ts)
  core.apply_daily_template(ts)
  return stub_client.opts.daily_notes.template
end
for _, case in ipairs({
  { friday,                 "dailynote-template.md" },
  { friday + 24 * 3600,     "saturday-dailynote-template.md" },
  { friday + 2 * 24 * 3600, "sunday-dailynote-template.md" },
}) do
  local got = applied_template(case[1])
  check("the " .. case[2] .. " template is absolute", vim.startswith(got, "/"), true)
  check("the " .. case[2] .. " template is the vault copy", got,
    vim.fn.expand("~/notes/docs/50-templates/" .. case[2]))
end
package.loaded["obsidian"] = nil

print("-- daily heading substitution")
check("Friday heading", core.daily_heading(friday), "2026-11-27 Friday")
check("Saturday heading", core.daily_heading(friday + 24 * 3600), "2026-11-28 Saturday")
check("Sunday heading", core.daily_heading(friday + 2 * 24 * 3600), "2026-11-29 Sunday")
local heading_file = tmp .. "/heading.md"
vim.fn.writefile({ "# {DATE}{DayOfTheWeek}", "## Summary" }, heading_file)
check("placeholder heading is replaced", core.render_daily_note(heading_file, friday), true)
check("file heading uses the pinned date", read(heading_file)[1], "# 2026-11-27 Friday")
check("heading substitution is idempotent", core.render_daily_note(heading_file, friday), false)
local fm_file = tmp .. "/frontmatter.md"
vim.fn.writefile({ "---", 'id: "2026-11-28"', "---", "", "# {DATE}{DayOfTheWeek}", "## Summary" }, fm_file)
check("heading after frontmatter is replaced", core.render_daily_note(fm_file, friday + 24 * 3600), true)
check("frontmatter survives substitution", read(fm_file)[1], "---")
check("frontmatter heading uses the pinned date", read(fm_file)[5], "# 2026-11-28 Saturday")
vim.cmd.edit(vim.fn.fnameescape(heading_file))
vim.api.nvim_buf_set_lines(0, 0, 1, false, { "# {DATE}{DayOfTheWeek}" })
check("loaded buffer heading is replaced", core.render_daily_note(heading_file, friday + 24 * 3600), true)
check("loaded buffer shows the pinned date", vim.api.nvim_buf_get_lines(0, 0, 1, false)[1], "# 2026-11-28 Saturday")
check("loaded buffer write reaches disk", read(heading_file)[1], "# 2026-11-28 Saturday")
local fallback_file = tmp .. "/fallback.md"
check("fallback creator succeeds", core.ensure_file(fallback_file), true)
check("fallback creator substitutes the heading", read(fallback_file)[1], "# " .. os.date("%Y-%m-%d %A"))

-- End to end against the real vault template: creating a note for a named day
-- must leave the template's due absolute, dated to that day. The line itself is
-- found by content, not position, so a template edit cannot silently make this
-- check pass over an unrendered token.
local created = tmp .. "/2026-12-12.md"
check("fallback creator succeeds for an offset day", core.ensure_file(created), true)
check(
  "the real template's due is rendered for that day",
  table.concat(read(created), "\n"):find("@due(2026-12-12 21:30)", 1, true) ~= nil,
  true
)
check(
  "no due token survives creation",
  table.concat(read(created), "\n"):find("@due%({") == nil,
  true
)

print("-- due rendering")
-- The template's `@due({date} 12:00)` must become an absolute local datetime
-- for the day the note *is*, not the day it is rendered: the path is the
-- authority, and a `ts` for another day must not leak into the note.
local due_file = tmp .. "/2026-12-08.md"
vim.fn.writefile({
  "# {DATE}{DayOfTheWeek}",
  "#### Must Do",
  "- [ ] brush teeth @due({date} 12:00)",
  "- [ ] no due here",
  "- [ ] absolute @due(2026-12-08 09:00)",
  "- *{time}* *f{}* *m{}*",
  "prose @due({date} 12:00) is not a task",
}, due_file)
check("template due is rendered", core.render_daily_note(due_file, friday), true)
local due = read(due_file)
check("due uses the note's date, not the render time", due[3], "- [ ] brush teeth @due(2026-12-08 12:00)")
check("a task without a due is untouched", due[4], "- [ ] no due here")
check("an absolute due is not rewritten", due[5], "- [ ] absolute @due(2026-12-08 09:00)")
check("the log stats line is untouched", due[6], "- *{time}* *f{}* *m{}*")
check("prose is not a task and is untouched", due[7], "prose @due({date} 12:00) is not a task")
check("heading matches the note's date", due[1], "# 2026-12-08 Tuesday")
check("rendering is idempotent", core.render_daily_note(due_file), false)

local upper_file = tmp .. "/2026-12-09.md"
vim.fn.writefile({ "- [ ] x @due({DATE} 21:30)" }, upper_file)
check("{DATE} is accepted", core.render_daily_note(upper_file), true)
check("{DATE} renders to the note date", read(upper_file)[1], "- [ ] x @due(2026-12-09 21:30)")

local bad_file = tmp .. "/2026-12-10.md"
vim.fn.writefile({ "- [ ] x @due({date} noon)" }, bad_file)
notices = {}
check("an invalid time changes nothing", core.render_daily_note(bad_file), false)
check("an invalid time leaves the line alone", read(bad_file)[1], "- [ ] x @due({date} noon)")
check("an invalid time warns", #notices, 1)

-- Two dues on one line, and a missing time: filling the date is this
-- renderer's job, deciding what a date without a time means is the readers'.
local multi_file = tmp .. "/2026-12-11.md"
vim.fn.writefile({ "- [ ] x @due({date}) and @due({date} 08:05)" }, multi_file)
check("every due on a line is rendered", core.render_daily_note(multi_file), true)
check("date-only and timed forms both resolve", read(multi_file)[1],
  "- [ ] x @due(2026-12-11) and @due(2026-12-11 08:05)")

print("-- calendar days, not 24-hour steps")
-- 2026-11-01 is the US fall-back day (25 hours long): from 00:30, +86400 is
-- 23:30 the same day, which is the bug obsidian.nvim's Client.daily has.
local fall = os.time({ year = 2026, month = 11, day = 1, hour = 0, min = 30 })
check("fall-back: next day is the next calendar day", os.date("%Y-%m-%d", core.daily_timestamp(1, fall)), "2026-11-02")
local spring_eve = os.time({ year = 2026, month = 3, day = 7, hour = 23, min = 30 })
check("spring-forward: next day is the next calendar day", os.date("%Y-%m-%d", core.daily_timestamp(1, spring_eve)),
  "2026-03-08")
check("offset 0 is today", os.date("%Y-%m-%d", core.daily_timestamp(0, fall)), "2026-11-01")
check("offset -1 is the previous calendar day", os.date("%Y-%m-%d", core.daily_timestamp(-1, fall)), "2026-10-31")

print("-- open_for_date")
-- Redirect daily resolution into tmp while keeping the vault's YYYY/MM/ layout,
-- so no check ever writes into the real ~/notes tree.
local vault_daily_prefix = vim.fn.expand("~/notes/docs/30-dailynotes/")
local sample_sat_ts = os.time({ year = 2026, month = 11, day = 28, hour = 12 })
check(
  "daily_note_path(ts) files under YYYY/MM/YYYY-MM-DD.md",
  real_daily_note_path(sample_sat_ts):sub(- #"docs/30-dailynotes/2026/11/2026-11-28.md"),
  "docs/30-dailynotes/2026/11/2026-11-28.md"
)
core.daily_note_path = function(ts)
  local abs = real_daily_note_path(ts)
  if package.loaded["obsidian"] then
    return abs
  end
  return tmp .. "/dailies/" .. abs:sub(#vault_daily_prefix + 1)
end

local fri_path = M.open_for_date("2026-11-27")
check("Friday note is PARA-filed under YYYY/MM/", fri_path, tmp .. "/dailies/2026/11/2026-11-27.md")
local fri_text = joined(read(fri_path), "\n")
check("Friday heading stamped", fri_text:find("# 2026-11-27 Friday", 1, true) ~= nil, true)
check("weekday template body used", fri_text:find("get city team voucher from mead building", 1, true) ~= nil, true)
check("weekday template is not Sunday's", fri_text:find("take morning lexapro", 1, true) == nil, true)
check("Friday @due rendered for Friday", fri_text:find("@due(2026-11-27 21:30)", 1, true) ~= nil, true)
check("no unrendered @due token in Friday note", fri_text:find("@due%({") == nil, true)

local sat_path = M.open_for_date("2026-11-28")
check("Saturday note is PARA-filed under YYYY/MM/", sat_path, tmp .. "/dailies/2026/11/2026-11-28.md")
local sat_text = joined(read(sat_path), "\n")
check("Saturday heading stamped", sat_text:find("# 2026-11-28 Saturday", 1, true) ~= nil, true)
check("Saturday template used (leisure block)", sat_text:find("leisure block — hobby, games, or reading", 1, true) ~= nil,
  true)
check("Saturday keeps adderall", sat_text:find("adderall", 1, true) ~= nil, true)
check("Saturday @due uses Saturday's date, not today's", sat_text:find("@due(2026-11-28 21:30)", 1, true) ~= nil, true)

local sun_path = M.open_for_date("2026-11-29")
check("Sunday note is PARA-filed under YYYY/MM/", sun_path, tmp .. "/dailies/2026/11/2026-11-29.md")
local sun_text = joined(read(sun_path), "\n")
check("Sunday heading stamped", sun_text:find("# 2026-11-29 Sunday", 1, true) ~= nil, true)
check("Sunday takes morning lexapro", sun_text:find("take morning lexapro", 1, true) ~= nil, true)
check("Sunday omits adderall", sun_text:find("adderall", 1, true) == nil, true)
check("Sunday @due uses Sunday's date, not today's", sun_text:find("@due(2026-11-29 21:30)", 1, true) ~= nil, true)

check("slash date is normalised", M.open_for_date("2027/1/2"), tmp .. "/dailies/2027/01/2027-01-02.md")
check("leap day 2028-02-29 is accepted", M.open_for_date("2028-02-29") ~= nil, true)

for _, bad in ipairs({ "2026-02-30", "2026-02-29", "2026-13-01", "2026-00-10", "2026-12-32", "not-a-date", "2026-11-27 extra", "26-11-27", "" }) do
  notices = {}
  local got, err = M.open_for_date(bad)
  check("invalid date returns nil: " .. bad, got, nil)
  check("invalid date returns an error string: " .. bad, type(err), "string")
  check("invalid date notifies once: " .. bad, #notices, 1)
end
check("invalid 2026-02-30 was never created on disk", vim.fn.isdirectory(tmp .. "/dailies/2026/02"), 0)

-- Existing notes are never overwritten, and a window showing one is focused.
local sentinel = { "# 2026-11-28 Saturday", "", "my existing journal text", "- [ ] keep me" }
vim.fn.writefile(sentinel, sat_path)
vim.cmd.edit(vim.fn.fnameescape(sat_path))
local sat_buf = vim.api.nvim_get_current_buf()
vim.cmd("vsplit")
local other_win_for_date = vim.api.nvim_get_current_win()
vim.cmd.edit(vim.fn.fnameescape(other))
check("existing note returns its path", M.open_for_date("2026-11-28"), sat_path)
check("existing note content is byte-identical", joined(read(sat_path), "\n"), joined(sentinel, "\n"))
check("focus moved to the window already showing the note", vim.api.nvim_get_current_win() ~= other_win_for_date, true)
check("existing buffer reused, no duplicate buffer", vim.api.nvim_get_current_buf(), sat_buf)
vim.cmd("only")

-- The obsidian.nvim branch: template chosen from the target date's weekday,
-- _daily(ts) used (never client:today()), and rendered against the filename.
local daily_calls = {}
local fake_client = {
  opts = { daily_notes = {} },
  daily_note_path = function(_, ts)
    return tmp .. "/fake-client/" .. os.date("%Y/%m/%Y-%m-%d", ts) .. ".md"
  end,
  _daily = function(self, ts)
    daily_calls[#daily_calls + 1] = { ts = ts, template = self.opts.daily_notes.template }
    local p = self:daily_note_path(ts)
    vim.fn.mkdir(vim.fn.fnamemodify(p, ":h"), "p")
    vim.fn.writefile({
      "---",
      'id: "' .. os.date("%Y-%m-%d", ts) .. '"',
      "---",
      "",
      "# {DATE}{DayOfTheWeek}",
      "- [ ] x @due({date} 06:45)",
    }, p)
  end,
}
package.loaded["obsidian"] = { get_client = function() return fake_client end }
local fake_path = M.open_for_date("2026-11-29")
check("obsidian client _daily called once", #daily_calls, 1)
check("obsidian client _daily got target date, not today", os.date("%Y-%m-%d", daily_calls[1].ts), "2026-11-29")
check(
  "obsidian daily_notes.template set to Sunday skeleton before _daily",
  daily_calls[1].template,
  vim.fn.expand("~/notes/docs/50-templates/sunday-dailynote-template.md")
)
check("obsidian-created note heading rendered", read(fake_path)[5], "# 2026-11-29 Sunday")
check("obsidian-created note @due rendered", read(fake_path)[6], "- [ ] x @due(2026-11-29 06:45)")
package.loaded["obsidian"] = nil

-- ensure_file(path, ts) picks the template from ts even when the filename
-- itself carries no date.
local ensure_sat = tmp .. "/ensure-sat.md"
check("ensure_file honors Saturday ts", core.ensure_file(ensure_sat, sample_sat_ts), true)
check("ensure_file fallback stamps Saturday heading", read(ensure_sat)[1], "# 2026-11-28 Saturday")
check("ensure_file fallback uses Saturday body", joined(read(ensure_sat), "\n"):find("leisure block", 1, true) ~= nil,
  true)

print("-- setup")
vim.g.mapleader = " "
M.setup()
local function map_for(desc)
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.desc == desc then
      return map.lhs
    end
  end
end
check("<leader>nD prompts for a date", map_for("Open or create daily note for a date"), " nD")
check("<leader>nD no longer maps to today's note", map_for("Open or focus today's daily note"), nil)
check("<leader>nA is mapped", map_for("Capture a task or log into today's daily note"), " nA")
check(":DailyNote exists", vim.fn.exists(":DailyNote"), 2)
check(":DailyNoteFor exists", vim.fn.exists(":DailyNoteFor"), 2)
check(":DailyNoteCapture exists", vim.fn.exists(":DailyNoteCapture"), 2)

local nD_cb
for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
  if m.lhs == " nD" then
    nD_cb = m.callback
  end
end
check("<leader>nD has a callback", type(nD_cb), "function")
local real_input = vim.ui.input
local prompts = {}
local reply = nil
vim.ui.input = function(opts, cb)
  prompts[#prompts + 1] = opts.prompt
  cb(reply)
end
notices = {}
nD_cb()
check("<leader>nD prompts mentioning YYYY-MM-DD", prompts[1]:find("YYYY-MM-DD", 1, true) ~= nil, true)
check("cancelling prompt notifies nothing and creates nothing", #notices, 0)
reply = "   "
nD_cb()
check("blank prompt input cancels silently", #notices, 0)

reply = "2026-11-28"
vim.cmd("DailyNoteFor")
local expected_sat = tmp .. "/dailies/2026/11/2026-11-28.md"
check(":DailyNoteFor with no argument prompts and opens the date", vim.api.nvim_buf_get_name(0), expected_sat)
vim.cmd("DailyNoteFor 2026-11-29")
check(
  ":DailyNoteFor with argument opens without prompting",
  vim.api.nvim_buf_get_name(0),
  tmp .. "/dailies/2026/11/2026-11-29.md"
)
check("argument form skipped vim.ui.input", #prompts, 3)
vim.ui.input = real_input

local real_open = M.open
local open_called = false
M.open = function()
  open_called = true
  return "today"
end
vim.cmd("DailyNote")
check(":DailyNote still opens today's note via M.open()", open_called, true)
M.open = real_open

core.daily_note_path = real_daily_note_path

vim.fn.delete(tmp, "rf")

print(failed == 0 and "\nAll daily-note checks passed." or ("\n" .. failed .. " check(s) FAILED."))
os.exit(failed == 0 and 0 or 1)
