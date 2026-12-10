-- Self-check for tangent-capture.lua. Run via ./smoke.sh at the repo root, or
-- directly with:
--   nvim --headless -u NONE -l home/.config/nvim/lua/custom/tangent-capture_test.lua
--
-- `-u NONE` on purpose: the module is deliberately vanilla (no plugin
-- dependencies), so it can be checked without LazyVim in the way, and every
-- append test points g:tangent_parking_lot_path at a temp file so the real
-- vault is never touched.
--
-- Cases that pin a decision rather than a bug: the insert-point rules (below
-- the section comment, above every `### Goal:` sub-heading, blank line before
-- the next `##` preserved) and the invariant block, which is the whole reason
-- the float is a scratch buffer.

local here = (arg and arg[0] or debug.getinfo(1, "S").source:sub(2)):match("^(.*)[/\\][^/\\]*$") or "."
local root = vim.fn.fnamemodify(here, ":h:h")
package.path = ("%s/lua/?.lua;%s/lua/?/init.lua;%s"):format(root, root, package.path)
vim.opt.runtimepath:prepend(root)

local M = require("custom.tangent-capture")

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
local function joined(lines, sep)
  return table.concat(lines, sep or "\n")
end
--- Line number of the first line matching the Lua pattern, or nil.
local function index_of(lines, pattern)
  for i, line in ipairs(lines) do
    if line:match(pattern) then
      return i
    end
  end
end
local function open(path)
  vim.cmd("edit! " .. vim.fn.fnameescape(path))
end
--- Press a buffer-local mapping of the currently focused float.
local function press(lhs, mode)
  local map = vim.fn.maparg(lhs, mode or "i", false, true)
  if type(map.callback) ~= "function" then
    error("no callback mapped for " .. lhs)
  end
  map.callback()
end

print("-- bullet formatting")
vim.g.tangent_parking_lot_path = nil
vim.o.textwidth = 120
vim.g.tangent_timestamp = 1
check(
  "local stamp format",
  M.bullet("hello")[1]:match("^%- hello %(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil,
  true
)
vim.g.tangent_timestamp_utc = 1
local utc_before = os.date("!%Y-%m-%d %H:%M")
local utc_stamp = M.bullet("x")[1]:match("(%(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%))$")
local utc_after = os.date("!%Y-%m-%d %H:%M")
check("utc flag switches the clock", utc_stamp == "(" .. utc_before .. ")" or utc_stamp == "(" .. utc_after .. ")", true)
vim.g.tangent_timestamp_utc = nil
vim.g.tangent_timestamp = 0
check("timestamp can be turned off with 0", M.bullet("plain")[1], "- plain")
vim.g.tangent_timestamp = nil

local multi = M.bullet("first\nsecond\nthird")
check("first line keeps the bullet start", multi[1], "- first")
check("continuation is indented two spaces", multi[2], "  second")
check("all lines kept", #multi, 3)
check(
  "stamp ends the entry on its last line",
  multi[3]:match("^  third %(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil,
  true
)
check("no stamp on the first line", multi[1]:find("%s%("), nil)
check("trailing blank continuation dropped", #M.bullet("first\n\n\n"), 1)

local full = string.rep("word ", 23):gsub(" %s*$", "") -- 114 chars: too full for the stamp
local wrapped = M.bullet("earlier\n" .. full)
check("overflowing stamp gets its own wrap", #wrapped > 1, true)
check("stamp still closes the entry", wrapped[#wrapped]:match("%(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil, true)
for _, line in ipairs(wrapped) do
  check("reflow keeps lines within textwidth", #line <= 120, true)
end

-- An entry typed before the 120 rule: the bullet line is 122 chars because the
-- typed 120 picked up the "- " prefix. The whole entry is rewrapped so the
-- first line fits too, not just the line carrying the stamp.
local prefixed = M.bullet(string.rep("word ", 24):gsub(" %s*$", "") .. "\nlast thought")
check("an over-long first line is rewrapped", #prefixed[1] < 122, true)
for _, line in ipairs(prefixed) do
  check("the rewrapped first line fits textwidth", #line <= 120, true)
end
check("the rewrapped entry keeps the stamp last",
  prefixed[#prefixed]:match("%(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil, true)
local already = M.bullet("short idea\nsecond")
check("an entry that already fits keeps its first line", already[1], "- short idea")
check("an entry that already fits keeps its continuation", already[2]:match("^  second %(") ~= nil, true)
local blanked = M.bullet(string.rep("word ", 24):gsub(" %s*$", "") .. "\n\nsecond block")
check("a blank line between blocks survives the reflow", blanked[#blanked - 1], "")
check("the block after the blank line keeps its indent", blanked[#blanked]:match("^  second block %(") ~= nil, true)

-- An unbreakable token (a long URL) cannot fit on any line; the bullet must
-- still keep it company instead of becoming an empty list item.
local url = M.bullet(string.rep("u", 200))
check("an unbreakable word keeps the bullet company", url[1]:match("^%- u") ~= nil, true)

-- A single unwrapped line whose stamp does not fit: the bullet must keep real
-- words on its first line (`-` alone is an empty list item, and the weekly
-- extractor's `^[-*]\s+\S` grouping would drop the whole tangent).
local oneliner = M.bullet(string.rep("word ", 21):gsub(" %s*$", "")) -- 104 chars
check("single line reflow never leaves an empty bullet", oneliner[1] ~= "-", true)
check("single line reflow starts the bullet with a word", oneliner[1]:match("^%- word") ~= nil, true)
check("single line reflow still ends with the stamp",
  oneliner[#oneliner]:match("%(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil, true)
check("single line reflow keeps a word before the stamp", oneliner[#oneliner]:match("^  %a.* %(") ~= nil, true)
for _, line in ipairs(oneliner) do
  check("single line reflow keeps lines within textwidth", #line <= 120, true)
end
local longline = M.bullet(string.rep("word ", 50):gsub(" %s*$", "")) -- 249 chars
check("a very long single line wraps over several lines", #longline > 2, true)
check("the long single line still ends with the stamp",
  longline[#longline]:match("%(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil, true)
for _, line in ipairs(longline) do
  check("long single line keeps lines within textwidth", #line <= 120, true)
end

vim.o.textwidth = 0
check("no wrap convention: stamp stays on the line",
  M.bullet("a\n" .. full)[2]:match("%(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$") ~= nil, true)
vim.o.textwidth = 120

print("-- insert point")
local daily = {
  "# 2026-10-08 Thursday",
  "## Summary",
  "",
  "## Tangent Parking Lot",
  "",
  "<!-- Optional: group entries under '### Goal: <name>' — the weekly note then groups them by goal. -->",
  "",
  "## Operations",
}
local out = M.insert(daily, { "- tangent" })
check("entry goes after the section comment", index_of(out, "- tangent"), 7)
check("blank line before the next heading survives", out[8], "")
check("next heading does not move", out[9], "## Operations")
check("input is not mutated", daily[7], "")
check("exactly one line added", #out, #daily + 1)

local goal = { "## Tangent Parking Lot", "- a", "### Goal: stay sober", "- b", "", "## Next" }
out = M.insert(goal, { "- c" })
check("a capture goes above the first goal heading", out[2], "- c")
check("the loose entry keeps its place below it", out[3], "- a")
check("the goal heading and its entry are untouched", joined({ out[4], out[5] }, "|"), "### Goal: stay sober|- b")
check("the capture never lands in a goal block", index_of(out, "### Goal: stay sober") > index_of(out, "- c"), true)
check("the blank line before the next heading survives", out[6], "")
check("next heading stays last", out[7], "## Next")

out = M.insert({ "# note", "body", "", "" }, { "- x" })
check("missing section: blank line before the new heading", out[3], "")
check("missing section: heading appended", out[4], "## Tangent Parking Lot")
check("missing section: entry follows", out[5], "- x")
check("missing section: trailing blanks trimmed", #out, 5)

out = M.insert({ "## Tangent Parking Lot", "", "## Next" }, { "- e" })
check("empty section gets the entry directly", out[2], "- e")
check("empty section keeps its blank line", out[3], "")

print("-- ordering (newest first)")
-- The rule: a capture is inserted at the top of the section's own entries --
-- below the heading and any comment the template puts under it, above the
-- first entry and above every `### Goal:` sub-heading -- and the group it
-- joins is then ordered by its `(YYYY-MM-DD HH:MM)` stamp, newest first. A
-- group is what a heading, a comment or a prose line separates, so `###
-- Goal:` blocks keep their own entries; blank lines are layout and stay where
-- they are.

-- 1. The first capture of a day, in the template's section.
local fresh = {
  "# 2026-12-08 Tuesday",
  "",
  "## Tangent Parking Lot",
  "<!-- Optional: group entries under '### Goal: <name>' — the weekly note then groups them by goal. -->",
  "",
  "## Operations",
}
out = M.insert(fresh, { "- first idea (2026-12-08 09:00)" })
check("first capture follows the section comment", out[5], "- first idea (2026-12-08 09:00)")
check("first capture keeps the blank line before the next heading", out[6], "")
check("first capture does not move the next heading", out[7], "## Operations")
check("first capture adds exactly one line", #out, #fresh + 1)

-- 2. A second capture on the same day, in a later minute.
local second = M.insert(out, { "- second idea (2026-12-08 10:00)" })
check("a later capture goes above the earlier one", second[5], "- second idea (2026-12-08 10:00)")
check("the earlier capture is pushed down, not lost", second[6], "- first idea (2026-12-08 09:00)")
check(
  "the section's tail is unchanged after a second capture",
  joined({ second[7], second[8] }, "|"),
  "|## Operations"
)
check("a second capture adds exactly one line", #second, #out + 1)

-- 2b. Two captures in the same minute: the stamp has minute precision, so the
-- tie is settled by the file's own order. A fresh capture sits at the top, so
-- the newest of the pair leads and nothing is swapped.
out = M.insert({
  "## Tangent Parking Lot",
  "- typed first (2026-12-08 10:15)",
  "- typed second (2026-12-08 10:15)",
}, { "- typed third (2026-12-08 10:15)" })
check(
  "equal stamps keep the newest capture on top",
  joined(out, "|"),
  "## Tangent Parking Lot|- typed third (2026-12-08 10:15)|- typed first (2026-12-08 10:15)|- typed second (2026-12-08 10:15)"
)

-- 3. Captures across `### Goal:` blocks: the capture is a loose entry of the
-- section, so it stays above the first heading and is ordered inside the
-- section's own group; no goal block is touched.
local goals_section = {
  "## Tangent Parking Lot",
  "### Goal: stay sober",
  "- sober idea (2026-12-08 09:00)",
  "### Goal: find work",
  "- work idea (2026-12-08 10:00)",
  "",
  "## Operations",
}
out = M.insert(goals_section, { "- newest idea (2026-12-08 11:00)" })
check("a capture lands above the first goal heading", out[2], "- newest idea (2026-12-08 11:00)")
check("the capture does not enter a goal block", index_of(out, "### Goal: stay sober"), 3)
check(
  "goal headings stay above their entries",
  joined({ out[3], out[4], out[5], out[6] }, "|"),
  "### Goal: stay sober|- sober idea (2026-12-08 09:00)|### Goal: find work|- work idea (2026-12-08 10:00)"
)
check("the blank line before the next heading survives", out[7], "")
check("a capture into a grouped section adds exactly one line", #out, #goals_section + 1)

-- 3b. The template's comment under the heading is preamble, not content: the
-- capture goes below it and above the loose entries that are already there, so
-- the comment does not split the section's top-level group in two.
local grouped = {
  "## Tangent Parking Lot",
  "<!-- Optional: group entries under '### Goal: <name>' -->",
  "",
  "- older loose thought (2026-12-08 09:00)",
  "### Goal: stay sober",
  "- sober idea (2026-12-08 10:00)",
  "",
  "## Operations",
}
out = M.insert(grouped, { "- newer loose thought (2026-12-08 11:00)" })
check("the section comment stays first", out[2], grouped[2])
check("capture goes below the section comment", out[3], "")
check("capture goes above the existing loose entry", out[4], "- newer loose thought (2026-12-08 11:00)")
check("the older loose entry follows, newest first", out[5], "- older loose thought (2026-12-08 09:00)")
check("the first goal heading comes after the loose group", out[6], "### Goal: stay sober")
check("the goal's entry is untouched", out[7], "- sober idea (2026-12-08 10:00)")
check("the section's tail is unchanged", joined({ out[8], out[9] }, "|"), "|## Operations")
out = M.insert(out, { "- newest loose thought (2026-12-08 12:00)" })
check("a second loose capture leads the loose group", out[4], "- newest loose thought (2026-12-08 12:00)")
check("the loose group stays together above the first heading", out[6], "- older loose thought (2026-12-08 09:00)")
check("no goal entry moved on the second capture", out[8], "- sober idea (2026-12-08 10:00)")

-- 3c. A multi-line HTML comment is preamble too: the capture follows it rather
-- than being stranded above it.
out = M.insert({
  "## Tangent Parking Lot",
  "<!-- two",
  "     lines -->",
  "### Goal: get a job",
  "- job idea (2026-12-08 09:00)",
}, { "- loose (2026-12-08 10:00)" })
check("a multi-line comment is preamble, not content", out[4], "- loose (2026-12-08 10:00)")
check("the goal heading stays below the loose capture", out[5], "### Goal: get a job")

-- 4. A capture after a wrapped long entry: the newest capture goes above it and
-- the long entry moves as one, stamp included.
local wrapped_entry = M.bullet("wrapped thought\n" .. full)
wrapped_entry[#wrapped_entry] = wrapped_entry[#wrapped_entry]:gsub(
  "%(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d%)$",
  "(2026-12-01 09:00)"
)
local wrapped_section = { "## Tangent Parking Lot" }
for _, line in ipairs(wrapped_entry) do
  wrapped_section[#wrapped_section + 1] = line
end
wrapped_section[#wrapped_section + 1] = ""
wrapped_section[#wrapped_section + 1] = "## Operations"
out = M.insert(wrapped_section, { "- newest idea (2026-12-08 12:00)" })
check("a capture goes above a wrapped entry", out[2], "- newest idea (2026-12-08 12:00)")
for n = 1, #wrapped_entry do
  check(("wrapped entry line %d survives whole"):format(n), out[2 + n], wrapped_entry[n])
end
check(
  "the wrapped entry keeps its reflowed stamp",
  out[2 + #wrapped_entry]:match("%(2026%-12%-01 09:00%)$") ~= nil,
  true
)
check("a capture after a wrapped entry adds exactly one line", #out, #wrapped_section + 1)
check(
  "the section's tail is unchanged after a wrapped entry",
  joined({ out[#out - 1], out[#out] }, "|"),
  "|## Operations"
)

-- 5. A section that arrived out of order: every dated entry in the group is
-- placed by its stamp, so the whole group is repaired and none is lost.
local jumbled = {
  "## Tangent Parking Lot",
  "- nine (2026-12-08 09:00)",
  "- eleven (2026-12-08 11:00)",
  "- ten (2026-12-08 10:00)",
  "",
  "## Operations",
}
out = M.insert(jumbled, { "- twelve (2026-12-08 12:00)" })
check("the newest capture leads the block", out[2], "- twelve (2026-12-08 12:00)")
check("an out-of-order 11:00 entry is repaired", out[3], "- eleven (2026-12-08 11:00)")
check("an out-of-order 10:00 entry is repaired", out[4], "- ten (2026-12-08 10:00)")
check("the oldest entry sinks to the end of the block", out[5], "- nine (2026-12-08 09:00)")
check("re-ordering does not change the line count", #out, #jumbled + 1)
check(
  "re-ordering leaves the section's tail alone",
  joined({ out[6], out[7] }, "|"),
  "|## Operations"
)

-- An entry nothing can date keeps the place it lands in: the top of the
-- section's content, above the loose entries that are already there.
vim.g.tangent_timestamp = 0
local unstamped = M.bullet("captured without a stamp")
out = M.insert({ "## Tangent Parking Lot", "- hand written", "", "## Operations" }, unstamped)
check("a stamp-less capture leads the loose group", out[2], "- captured without a stamp")
check("the hand-written entry follows it", out[3], "- hand written")
check("the blank separator survives a stamp-less capture", out[4], "")
-- A hand-written entry keeps its place below the fresh capture; the dated ones
-- are ordered among themselves.
out = M.insert({
  "## Tangent Parking Lot",
  "- hand written",
  "- dated (2026-12-08 09:00)",
}, { "- newer (2026-12-08 12:00)" })
check("a stamp-less capture sits above a hand-written entry", out[2], "- newer (2026-12-08 12:00)")
check("a hand-written entry keeps its position", out[3], "- hand written")
check("dated entries are ordered below it", out[4], "- dated (2026-12-08 09:00)")
vim.g.tangent_timestamp = nil

-- Through the write path the stamp comes from the clock, so what is pinned is
-- the rule (a later minute goes above, one minute keeps capture order) and the
-- section's tail, not a fixed time.
local ordered_note = tmp .. "/ordered.md"
vim.fn.writefile({
  "## Tangent Parking Lot",
  "",
  "<!-- Optional: group entries under '### Goal: <name>' -->",
  "",
  "## Operations",
}, ordered_note)
vim.g.tangent_parking_lot_path = ordered_note
check("first capture of the day is written", M.append("first real capture"), ordered_note)
check("second capture of the day is written", M.append("second real capture"), ordered_note)
local written = read(ordered_note)
local first_at = index_of(written, "^%- first real capture ") or 0
local second_at = index_of(written, "^%- second real capture ") or 0
local first_stamp = first_at > 0 and written[first_at]:match("(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d)$") or ""
local second_stamp = second_at > 0 and written[second_at]:match("(%d%d%d%d%-%d%d%-%d%d %d%d:%d%d)$") or ""
check("both captures landed in the section", first_at > 0 and second_at > 0, true)
check(
  "same-day captures read newest first",
  (second_stamp >= first_stamp and second_at < first_at) or (second_stamp < first_stamp and second_at > first_at),
  true
)
check(
  "two captures leave the section's tail untouched",
  joined({ written[#written - 1], written[#written] }, "|"),
  "|## Operations"
)
check("two captures add exactly two lines", #written, 7)
vim.g.tangent_parking_lot_path = nil

print("-- target resolution")
check(
  "default target is a dated daily note",
  M.target_path():match("^/.*/notes/docs/30%-dailynotes/%d%d%d%d/%d%d/%d%d%d%d%-%d%d%-%d%d%.md$") ~= nil,
  true
)
vim.g.tangent_parking_lot_path = "~/tmp/tangent-test.md"
check("override is expanded", M.target_path(), vim.fn.expand("~/tmp/tangent-test.md"))
vim.g.tangent_parking_lot_path = nil

print("-- append")
local target = tmp .. "/parking.md"
vim.g.tangent_parking_lot_path = target
check("first append reports the path", M.append("first thought"), target)
local lines = read(target)
check("section heading written", index_of(lines, "## Tangent Parking Lot") ~= nil, true)
check("first thought written after the heading",
  index_of(lines, "## Tangent Parking Lot") < index_of(lines, "^%- first thought %("), true)
local count = #lines
check("blank input is a no-op", M.append("   "), nil)
check("blank input wrote nothing", #read(target), count)
check("second append adds one line", (M.append("second thought") and #read(target)) or -1, count + 1)
check("second thought written", index_of(read(target), "^%- second thought %(") ~= nil, true)

print("-- loaded buffers are written through")
local buffered = tmp .. "/buffered.md"
vim.fn.writefile({ "## Tangent Parking Lot", "", "## Later" }, buffered)
open(buffered)
vim.api.nvim_buf_set_lines(0, -1, -1, false, { "", "an unsaved edit" })
vim.g.tangent_parking_lot_path = buffered
check("append through a loaded buffer reports the path", M.append("through the buffer"), buffered)
lines = read(buffered)
check("tangent reached the file", index_of(lines, "^%- through the buffer %(") ~= nil, true)
check("pending buffer edits were not discarded", index_of(lines, "an unsaved edit") ~= nil, true)

print("-- invariants")
local note = tmp .. "/note.md"
vim.fn.writefile({ "# note", "", "line two", "line three", "" }, note)
open(note)
vim.api.nvim_win_set_cursor(0, { 3, 5 })
local before = {
  buf = vim.api.nvim_get_current_buf(),
  win = vim.api.nvim_get_current_win(),
  cursor = joined({ vim.api.nvim_win_get_cursor(0)[1], vim.api.nvim_win_get_cursor(0)[2] }, ":"),
  lines = joined(vim.api.nvim_buf_get_lines(0, 0, -1, false)),
  modified = tostring(vim.bo.modified),
  unnamed = vim.fn.getreg('"'),
  yank = vim.fn.getreg("0"),
  undo = vim.fn.undotree().seq_cur,
  bufs = #vim.api.nvim_list_bufs(),
  jumps = #vim.fn.getjumplist()[1],
}

M.capture()
check("float takes focus", vim.api.nvim_get_current_buf() ~= before.buf, true)
local float_win = vim.api.nvim_get_current_win()
local float_conf = vim.api.nvim_win_get_config(float_win)
check("prompt is drawn in the border", float_conf.title[1][1]:match("Tangent >") ~= nil, true)
check("no line numbers", tostring(vim.wo[float_win].number), "false")
check("no relative numbers", tostring(vim.wo[float_win].relativenumber), "false")
check("no winbar (navic must not leak in)", vim.wo[float_win].winbar, "")
check("scratch buffer", vim.bo.buftype, "nofile")
check("buffer not listed", tostring(vim.bo.buflisted), "false")
check("buffer wiped when hidden", vim.bo.bufhidden, "wipe")

press("<Esc>")
check("cancel returns to the note", vim.api.nvim_get_current_buf(), before.buf)
check("cancel returns to the original window", vim.api.nvim_get_current_win(), before.win)
check("cursor untouched", joined({ vim.api.nvim_win_get_cursor(0)[1], vim.api.nvim_win_get_cursor(0)[2] }, ":"),
  before.cursor)
-- Closing a float does not clear insert mode by itself, and the note underneath
-- would start swallowing keystrokes. stopinsert() is deferred, so give it the
-- chance to land before asking.
vim.wait(200, function()
  return vim.fn.mode() == "n"
end)
check("cancel leaves normal mode behind", vim.fn.mode(), "n")
check("buffer text untouched", joined(vim.api.nvim_buf_get_lines(0, 0, -1, false)), before.lines)
check("modified flag untouched", tostring(vim.bo.modified), before.modified)
check("unnamed register untouched", vim.fn.getreg('"'), before.unnamed)
check("yank register untouched", vim.fn.getreg("0"), before.yank)
check("undo state untouched", vim.fn.undotree().seq_cur, before.undo)
check("float buffer did not leak", #vim.api.nvim_list_bufs(), before.bufs)
check("jumplist untouched", #vim.fn.getjumplist()[1], before.jumps)

print("-- save")
local saved = tmp .. "/saved.md"
vim.fn.writefile({ "## Tangent Parking Lot", "", "## Later" }, saved)
open(note)
vim.api.nvim_win_set_cursor(0, { 2, 0 })
notices = {}
vim.g.tangent_parking_lot_path = saved
M.capture()
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a real tangent" })
press("<CR>")
check("save returns to the note", vim.api.nvim_get_current_buf(), before.buf)
check("save returns to the original window", vim.api.nvim_get_current_win(), before.win)
check("save leaves the cursor alone",
  joined({ vim.api.nvim_win_get_cursor(0)[1], vim.api.nvim_win_get_cursor(0)[2] }, ":"), "2:0")
check("save leaves the buffer untouched", joined(vim.api.nvim_buf_get_lines(0, 0, -1, false)), before.lines)
lines = read(saved)
check("tangent written", index_of(lines, "^%- a real tangent %(") ~= nil, true)
check("tangent lands before the next heading", index_of(lines, "^%- a real tangent %(") < index_of(lines, "## Later"),
  true)
vim.wait(200, function()
  return vim.fn.mode() == "n"
end)
check("save leaves normal mode behind", vim.fn.mode(), "n")
check("exactly one confirmation", #notices, 1)
check("confirmation names the file", notices[1].msg:match("saved%.md") ~= nil, true)

notices = {}
count = #read(saved)
M.capture()
press("<CR>")
check("empty capture stores nothing", #read(saved), count)
check("empty capture is silent", #notices, 0)
check("empty capture returns focus", vim.api.nvim_get_current_buf(), before.buf)

print("-- save orders the section")
-- The float commits through the engine's own <CR> handler, so the ordering has
-- to reach that path too, not just M.insert.
local ordered_saved = tmp .. "/ordered-save.md"
vim.fn.writefile({ "## Tangent Parking Lot", "- old thought (2020-01-01 00:00)", "", "## Later" }, ordered_saved)
open(note)
vim.g.tangent_parking_lot_path = ordered_saved
notices = {}
M.capture()
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a brand new thought" })
press("<CR>")
written = read(ordered_saved)
local new_at = index_of(written, "^%- a brand new thought ") or 0
local old_at = index_of(written, "^%- old thought ") or 0
check("the float's capture lands above the older entry", new_at > 0 and new_at < old_at, true)
check("the older entry is otherwise untouched", old_at > 0 and written[old_at], "- old thought (2020-01-01 00:00)")
check(
  "the float's capture leaves the section's tail alone",
  joined({ written[#written - 1], written[#written] }, "|"),
  "|## Later"
)
check("the ordered capture confirms once", #notices, 1)

print("-- setup")
vim.g.mapleader = " "
M.setup()
local found
for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
  if map.desc == "Capture tangent to parking lot" then
    found = map.lhs
  end
end
check("<leader>nT is mapped", found, " nT")
check("<leader>nT resolves to the float's user command", vim.fn.exists(":TangentCapture"), 2)

vim.g.tangent_parking_lot_path = nil
vim.fn.delete(tmp, "rf")

print(failed == 0 and "\nAll tangent-capture checks passed." or ("\n" .. failed .. " check(s) FAILED."))
os.exit(failed == 0 and 0 or 1)
