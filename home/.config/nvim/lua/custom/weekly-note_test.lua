-- Self-check for weekly-note.lua. Run via ./smoke.sh at the repo root, or:
--   nvim --headless -u NONE -i NONE -l home/.config/nvim/lua/custom/weekly-note_test.lua
--
-- Every weekly note must carry exactly one "create daily notes for the next 7
-- days" task, and opening the same note again must not add a second one.

local here = (arg and arg[0] or debug.getinfo(1, "S").source:sub(2)):match("^(.*)[/\\][^/\\]*$") or "."
local root = vim.fn.fnamemodify(here, ":h:h")
package.path = ("%s/lua/?.lua;%s/lua/?/init.lua;%s"):format(root, root, package.path)
vim.opt.runtimepath:prepend(root)

-- weekly-note.lua asks obsidian for the vault path; a stub keeps the test in a
-- throwaway directory instead of reading the real ~/notes.
local vault = vim.fn.tempname()
vim.fn.mkdir(vault, "p")
package.loaded["obsidian"] = {
  get_client = function()
    return { dir = vault }
  end,
}

local M = require("custom.weekly-note")

local failed = 0
local function check(what, got, want)
  if got ~= want then
    failed = failed + 1
    print(("FAIL  %s\n        got  %s\n        want %s"):format(what, tostring(got), tostring(want)))
  else
    print("ok    " .. what)
  end
end

local TASK = "create daily notes for the next 7 days"

local function note_path(year, week)
  return ("%s/docs/30-dailynotes/weeklynotes/%04d/%04d-W%02d.md"):format(vault, year, year, week)
end

local function read(path)
  local f = assert(io.open(path, "r"))
  local content = f:read("*a")
  f:close()
  return content
end

local function write(path, content)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local f = assert(io.open(path, "w"))
  f:write(content)
  f:close()
end

-- Checkboxes only: the instruction is a task, not prose about one.
local function count_tasks(content)
  local n = 0
  for line in content:gmatch("[^\n]+") do
    if line:lower():match("^%s*[-*+] %[[ x]%]%s+" .. TASK) then
      n = n + 1
    end
  end
  return n
end

-- Body of `## name`, up to the next H2.
local function section(content, name)
  return content:match("\n## " .. name .. "\n(.-)\n## ")
      or content:match("\n## " .. name .. "\n(.*)$")
      or ""
end

-- The startup/workflow list, under whichever name the generator uses.
local function setup_section(content)
  local workflow = section(content, "Workflow")
  if workflow ~= "" then
    return workflow
  end
  return section(content, "Startup")
end

print("-- generated note")
M.create_weekly_note({ year = 2026, week = 49 })
local first = read(note_path(2026, 49))
check("a new weekly note has the setup task", count_tasks(first), 1)
check("it sits with the startup/workflow tasks", setup_section(first):lower():find(TASK) ~= nil, true)

print("-- reopening the same note")
M.create_weekly_note({ year = 2026, week = 49 })
check("reopening leaves exactly one task", count_tasks(read(note_path(2026, 49))), 1)
check("reopening leaves the note byte-identical", read(note_path(2026, 49)) == first, true)

print("-- note written before the task existed")
local legacy = table.concat({
  "---",
  'id: "2026-W50"',
  "---",
  "",
  "# Weekly Note Week 50",
  "",
  "---",
  "## Startup",
  "",
  "- [ ] clear email inbox",
  "",
  "---",
  "## Planned Tasks",
  "Actions that will ensure I make progress on my goals",
  "",
}, "\n")
write(note_path(2026, 50), legacy)
M.create_weekly_note({ year = 2026, week = 50 })
local repaired = read(note_path(2026, 50))
check("an old note gains the task on open", count_tasks(repaired), 1)
check("the task joins the startup/workflow list", setup_section(repaired):lower():find(TASK) ~= nil, true)
check("opening the repaired note again adds nothing", count_tasks(read(note_path(2026, 50))), 1)

print("-- item already ticked off")
local checked = "- [x] create daily notes for the next 7 days so the week's tasks can be placed ahead of time\n"
check("a checked item counts as present", M.ensure_daily_notes_task(checked), checked)

print("-- essential note (no Startup section)")
M.create_weekly_note({ year = 2026, week = 51, mode = "essential" })
local essential = read(note_path(2026, 51))
check("an essential note still has the task", count_tasks(essential), 1)
check("it lands in Planned Tasks", section(essential, "Planned Tasks"):lower():find(TASK) ~= nil, true)

print("-- carried tasks")
-- A task carried into a new week is work for that week: last week's due date is
-- already past, so the copy drops `@due` and keeps every other tag. The source
-- note is history and keeps its line untouched.
write(vault .. "/docs/goal-dump.md", "# goal-dump\n\n## Goals\n\n### Goal: sleep hygiene\n")
write(note_path(2026, 46), table.concat({
  "---",
  'id: "2026-W46"',
  "---",
  "",
  "# Weekly Note Week 46",
  "",
  "---",
  "## Planned Tasks",
  "Actions that will ensure I make progress on my goals",
  "",
  "### Goal: sleep hygiene",
  "- [ ] take sleeping pill (21:30, 1 hr before bed) ⏫ @energy(low) @due(2026-12-09 21:30)",
  "  moved to the evening",
  "",
}, "\n"))
M.create_weekly_note({ year = 2026, week = 47 })
local planned = section(read(note_path(2026, 47)), "Planned Tasks")
check("a carried task drops last week's due", planned:find("@due(", 1, true), nil)
check("the carried task keeps its other tags",
  planned:find("- [ ] take sleeping pill (21:30, 1 hr before bed) ⏫ @energy(low)", 1, true) ~= nil, true)
check("the source note keeps its due", read(note_path(2026, 46)):find("@due(2026-12-09 21:30)", 1, true) ~= nil, true)

print("-- workflow list")
-- The setup list is `## Workflow`, and the note that explains it comes first so
-- it is read before the week's own chores.
local REVIEW = "- [ ] review [[workflow-for-weekly-note]]"
local function first_checkbox(text)
  for line in text:gmatch("[^\n]+") do
    if line:match("^%s*[-*+] %[") then
      return line
    end
  end
end
local function count_line(content, text)
  local n = 0
  for line in content:gmatch("[^\n]+") do
    if line == text then
      n = n + 1
    end
  end
  return n
end
local generated = read(note_path(2026, 49))
check("the setup section is Workflow", generated:match("\n## Workflow\n") ~= nil, true)
check("no Startup heading is generated", generated:match("\n## Startup\n"), nil)
check("the review task is the first task", first_checkbox(section(generated, "Workflow")), REVIEW)
check("the review task appears once", count_line(generated, REVIEW), 1)

print("-- empty daily-note sections")
-- An empty `## Tangent Parking Lot` or `## Summary` must not swallow the next
-- heading and its body into the weekly digest.
local function daily(year, month, day, body)
  write(("%s/docs/30-dailynotes/%04d/%02d/%04d-%02d-%02d.md"):format(vault, year, month, year, month, day), body)
end
daily(2026, 11, 2, table.concat({
  "# 2026-11-02 Monday",
  "## Summary",
  "## Journal",
  "- private journal text",
  "## Tangent Parking Lot",
  "## Operations",
  "### Daily",
  "- [ ] keep the leak out",
  "## Notepad",
}, "\n"))
daily(2026, 11, 3, table.concat({
  "# 2026-11-03 Tuesday",
  "## Summary",
  "- a real summary line",
  "## Journal",
  "- another diary line",
  "## Tangent Parking Lot",
  "- a real tangent",
  "## Operations",
  "### Daily",
  "## Notepad",
}, "\n"))
M.create_weekly_note({ year = 2026, week = 45 })
local w45 = read(note_path(2026, 45))
local tangents = section(w45, "Tangent Parking Lot")
local digest = section(w45, "Summary Digest")
check("an empty tangent section stays empty", tangents:find("Operations", 1, true), nil)
check("the other day's tangent survives", tangents:find("a real tangent", 1, true) ~= nil, true)
check("an empty summary does not swallow the Journal heading", digest:find("Journal", 1, true), nil)
check("Journal content never enters the digest", digest:find("private journal text", 1, true), nil)
check("the other day's Journal content never enters the digest", digest:find("another diary line", 1, true), nil)
check("the real summary line is kept", digest:find("a real summary line", 1, true) ~= nil, true)

print("-- goal-grouped tangents")
-- Grouping same-goal entries across days keeps the daily notes' `### Goal:`
-- label on the sub-heading instead of stripping it to the bare goal name.
daily(2026, 11, 23, table.concat({
  "# 2026-11-23 Monday",
  "## Tangent Parking Lot",
  "- loose monday tangent",
  "### Goal: stay sober",
  "- monday sober tangent",
  "## Operations",
}, "\n"))
daily(2026, 11, 24, table.concat({
  "# 2026-11-24 Tuesday",
  "## Tangent Parking Lot",
  "### Goal: stay sober",
  "- tuesday sober tangent",
  "### Goal: find work",
  "- tuesday work tangent",
}, "\n"))
M.create_weekly_note({ year = 2026, week = 48 })
local tangents48 = section(read(note_path(2026, 48)), "Tangent Parking Lot")
check("goal sub-headings keep their Goal: label", tangents48:find("### Goal: stay sober", 1, true) ~= nil, true)
check("no bare goal heading is emitted", tangents48:find("\n### stay sober\n", 1, true), nil)
check("same-goal bullets merge under one heading", count_line(tangents48, "### Goal: stay sober"), 1)
check("both days' goal tangents survive",
  tangents48:find("monday sober tangent", 1, true) ~= nil and tangents48:find("tuesday sober tangent", 1, true) ~= nil,
  true)
check("other goals keep their label too", tangents48:find("### Goal: find work", 1, true) ~= nil, true)
check("ungrouped tangents stay under their own heading", tangents48:find("### (ungrouped)", 1, true) ~= nil, true)

print("-- window layout")
-- The weekly note is a snapshot of two live lists, so opening it puts them
-- beside it: goal-dump.md in a right-hand column with task-and-tangent-dump.md
-- directly below it, and the note keeps the focus.
write(vault .. "/docs/goal-dump.md", "# goal-dump\n")
write(vault .. "/docs/task-and-tangent-dump.md", "# task and tangent dump\n")
local function window_showing(path)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)) == path then
      return win
    end
  end
end
M.create_weekly_note({ year = 2026, week = 52 })
local note_win = window_showing(note_path(2026, 52))
local goal_win = window_showing(vault .. "/docs/goal-dump.md")
local dump_win = window_showing(vault .. "/docs/task-and-tangent-dump.md")
check("the note and both dumps have a window", #vim.api.nvim_list_wins(), 3)
if note_win and goal_win and dump_win then
  local np, gp, dp = vim.fn.win_screenpos(note_win), vim.fn.win_screenpos(goal_win), vim.fn.win_screenpos(dump_win)
  check("the goal dump is right of the note", gp[2] > np[2], true)
  check("the task dump is below the goal dump", dp[1] > gp[1], true)
  check("both dumps share the right-hand column", dp[2], gp[2])
  check("the note keeps the focus", vim.api.nvim_get_current_win(), note_win)
else
  check("the note, the goal dump and the task dump each have a window", false, true)
end
M.create_weekly_note({ year = 2026, week = 52 })
check("reopening does not stack windows", #vim.api.nvim_list_wins(), 3)

vim.fn.delete(vault, "rf")

check("no failures", failed, 0)
os.exit(failed == 0 and 0 or 1)
