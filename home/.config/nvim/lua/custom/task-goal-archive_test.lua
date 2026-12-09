-- Self-check for task-goal-archive.lua. Run via ./smoke.sh at the repo root,
-- or directly with:
--   nvim --headless -u NONE -i NONE -l home/.config/nvim/lua/custom/task-goal-archive_test.lua
--
-- Archived lines are asserted byte-for-byte, including the `\r` of a CRLF
-- buffer: the marker must land before it and the line ending must not move.

local here = (arg and arg[0] or debug.getinfo(1, "S").source:sub(2)):match("^(.*)[/\\][^/\\]*$") or "."
local root = vim.fn.fnamemodify(here, ":h:h")
package.path = ("%s/lua/?.lua;%s/lua/?/init.lua;%s"):format(root, root, package.path)
vim.opt.runtimepath:prepend(root)

local M = require("custom.task-goal-archive")

local failed = 0
local function check(what, got, want)
  if got ~= want then
    failed = failed + 1
    print(("FAIL  %s\n        got  %q\n        want %q"):format(what, tostring(got), tostring(want)))
  else
    print("ok    " .. what)
  end
end

local function edits(lines, completed_rows)
  local set = {}
  for _, row in ipairs(completed_rows) do
    set[row] = true
  end
  return M.edits(lines, function(row)
    return set[row] == true
  end)
end

-- Apply the edits the way the checkmate hook does (0-based byte columns).
local function apply(lines, es)
  local out = {}
  for i, line in ipairs(lines) do
    out[i] = line
  end
  for _, e in ipairs(es) do
    local line = out[e.row + 1]
    out[e.row + 1] = line:sub(1, e.col) .. e.text .. line:sub(e.end_col + 1)
  end
  return out
end

print("-- goal ancestor")
local base = {         -- row numbers are 0-indexed
  "## Tasks",          -- 0
  "##### Goal: alpha", -- 1
  "- [x] one",         -- 2
  "- [ ] two",         -- 3
}
local e = edits(base, { 2 })
check("one edit", #e, 1)
check("edit lands on the task row", e[1].row, 2)
check("edit replaces the line body", e[1].col .. ":" .. e[1].end_col, "0:" .. #base[3])
check("marker is appended", apply(base, e)[3], "- [x] one @goal(alpha)")

print("-- no goal above the task")
check("no heading at all", #edits({ "## Tasks", "- [x] one" }, { 1 }), 0)
check("a sibling heading is not an ancestor", #edits({ "##### Goal: alpha", "#### Sub", "- [x] one" }, { 2 }), 0)
check("an empty goal name carries no marker", #edits({ "##### Goal:", "- [x] one" }, { 1 }), 0)

print("-- ancestry")
e = edits({ "#### Goal: outer", "##### Detail", "- [x] one" }, { 2 })
check("the nearest goal wins across a non-goal heading", apply({ "#### Goal: outer", "##### Detail", "- [x] one" }, e)
  [3],
  "- [x] one @goal(outer)")
e = edits({ "### Goal: outer", "##### Goal: inner", "- [x] one" }, { 2 })
check("the nearest of nested goals wins", apply({ "### Goal: outer", "##### Goal: inner", "- [x] one" }, e)[3],
  "- [x] one @goal(inner)")

print("-- whitespace and names")
local padded = { "##### Goal: alpha", "- [x] one  " }
check("trailing padding is replaced, not doubled", apply(padded, edits(padded, { 1 }))[2], "- [x] one @goal(alpha)")
local messy = { "##### Goal:   get   dental\tunder control  ", "- [x] one" }
check("name whitespace is collapsed",
  apply(messy, edits(messy, { 1 }))[2], "- [x] one @goal(get dental under control)")
local escaped = { "##### Goal: plan (phase 1) 100%", "- [x] one" }
check("parens and percent are encoded",
  apply(escaped, edits(escaped, { 1 }))[2], "- [x] one @goal(plan %28phase 1%29 100%25)")

print("-- existing tags")
local done = { "##### Goal: alpha", "- [x] one @done(2026-12-08 09:00)" }
check("the marker follows @done and preserves it",
  apply(done, edits(done, { 1 }))[2], "- [x] one @done(2026-12-08 09:00) @goal(alpha)")
local wrong = { "##### Goal: alpha", "- [x] one @goal(beta) @done(2026-12-08 09:00) @project(home)" }
check("a stale marker is replaced in place",
  apply(wrong, edits(wrong, { 1 }))[2], "- [x] one @goal(alpha) @done(2026-12-08 09:00) @project(home)")
local dup = { "##### Goal: alpha", "- [x] one @goal(beta) @goal(gamma) @done(d)" }
check("duplicate markers collapse to one",
  apply(dup, edits(dup, { 1 }))[2], "- [x] one @goal(alpha) @done(d)")
local adjacency = { "##### Goal: alpha", "- [x] one @goal(beta)@goal(gamma)" }
check("adjacent duplicate markers collapse cleanly",
  apply(adjacency, edits(adjacency, { 1 }))[2], "- [x] one @goal(alpha)")

print("-- idempotence")
local same = { "##### Goal: alpha", "- [x] one @done(d) @goal(alpha)" }
check("an already correct line is left alone", #edits(same, { 1 }), 0)
local once = apply(base, edits(base, { 2 }))
check("a second pass changes nothing", #edits(once, { 2 }), 0)
check("the line is byte-identical after the second pass", once[3], "- [x] one @goal(alpha)")

print("-- CRLF")
local crlf = { "##### Goal: alpha\r", "- [x] one\r" }
e = edits(crlf, { 1 })
check("one edit on a CRLF buffer", #e, 1)
check("the CR stays the last byte", apply(crlf, e)[2], "- [x] one @goal(alpha)\r")
local crlf_padded = { "##### Goal: alpha\r", "- [x] one  \r" }
check("padded CRLF keeps the line ending",
  apply(crlf_padded, edits(crlf_padded, { 1 }))[2], "- [x] one @goal(alpha)\r")
local crlf_wrong = { "##### Goal: alpha\r", "- [x] one @goal(beta)\r" }
check("replacing a marker keeps the CR",
  apply(crlf_wrong, edits(crlf_wrong, { 1 }))[2], "- [x] one @goal(alpha)\r")
local crlf_same = { "##### Goal: alpha\r", "- [x] one @goal(alpha)\r" }
check("an already correct CRLF line is left alone", #edits(crlf_same, { 1 }), 0)

print("-- sections other than #### Tasks (regression)")
-- checkmate archives every complete root todo, whatever heading it sits
-- under. The annotation follows the same nearest-goal rule there; this pins
-- the current eligibility so a later change has to be deliberate.
local notes = { "## Notes", "#### Goal: alpha", "- [x] one" }
check("a completed root todo outside #### Tasks is annotated",
  apply(notes, edits(notes, { 2 }))[3], "- [x] one @goal(alpha)")
local log = { "## Log", "- [x] one" }
check("no goal in that other section means no marker", #edits(log, { 1 }), 0)
check("an incomplete task is not annotated", #edits({ "#### Goal: alpha", "- [ ] one" }, {}), 0)

print("-- archived section")
check("tasks already archived are left alone", #edits({ "##### Goal: alpha", "## Archived", "- [x] one" }, { 2 }), 0)
local after = {
  "## Archived",      -- 0
  "",
  "- [x] old",        -- 2
  "## Notepad",       -- 3
  "##### Goal: beta", -- 4
  "- [x] new",        -- 5
}
e = edits(after, { 2, 5 })
check("the section ends at the next H2", #e, 1)
check("only the task after the section is annotated", e[1].row, 5)
check("that task is byte-exact", apply(after, e)[6], "- [x] new @goal(beta)")

print("-- fenced code")
local fenced = {
  "```",              -- 0
  "##### Goal: fake", -- 1
  "```",              -- 2
  "##### Goal: real", -- 3
  "- [x] one",        -- 4
}
e = edits(fenced, { 4 })
check("headings inside fences are ignored", #e, 1)
check("the real ancestor is used", apply(fenced, e)[5], "- [x] one @goal(real)")

print("-- predicate, not shape")
e = edits({ "##### Goal: alpha", "prose" }, { 1 })
check("the caller decides what is archivable", #e, 1)
check("the rewrite is still byte-exact", apply({ "##### Goal: alpha", "prose" }, e)[2], "prose @goal(alpha)")

check("no failures", failed, 0)
os.exit(failed == 0 and 0 or 1)
