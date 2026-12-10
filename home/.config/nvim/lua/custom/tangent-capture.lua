-- tangent-capture.lua
--
-- Capture the thought that arrives while you are doing something else, without
-- leaving the note you are in. `<leader>nT` opens a one-line float, `<CR>`
-- appends the text to the vault and gives the window back. `<C-c>` changes
-- nothing at all; `<Esc>` never discards a typed thought in one stroke (the
-- first one leaves insert mode, a second asks).
--
-- Everything that makes a capture correct -- the daily-note path, the section
-- rules, the buffer-aware write, the float, the RPC server -- lives in
-- custom.note-capture. What lives here is the part that is only about
-- tangents: which section they go in, how one is spelled, and the order the
-- entries read in (newest first -- see M.insert).
--
-- Why the daily note's `## Tangent Parking Lot`:
--   It is the section the rest of the system already reads -- the weekly note
--   template pulls tangents from each daily note into its own `## Tangent
--   Parking Lot`, and scripts/extract_weekly_tangents.py turns those into
--   inbox stubs. A second capture file would be a second convention.

local core = require("custom.note-capture")

local M = {}

local HEADING = "## Tangent Parking Lot"

---@return { path: string|nil, timestamp: boolean, utc: boolean, prompt: string }
local function cfg()
  local path = vim.g.tangent_parking_lot_path
  if type(path) == "string" and path ~= "" then
    path = vim.fn.expand(path)
  else
    path = nil
  end

  local prompt = vim.g.tangent_prompt
  if type(prompt) ~= "string" or prompt == "" then
    prompt = "Tangent > "
  end

  return {
    path = path,
    timestamp = core.flag("tangent_timestamp", true),
    utc = core.flag("tangent_timestamp_utc", false),
    prompt = prompt,
  }
end

--- The file a tangent is appended to.
---
--- Defaults to today's daily note. `g:tangent_parking_lot_path` overrides it,
--- which is what makes the module usable from a test or against a scratch file.
---@return string
function M.target_path()
  local c = cfg()
  if c.path then
    return c.path
  end

  return core.daily_note_path()
end

--- The markdown lines one tangent occupies.
---
--- The `(YYYY-MM-DD HH:MM)` stamp ends the entry, not its first wrapped line:
--- it goes on the last non-blank line, reflowed onto further indented lines
--- when it would run past `textwidth`. Pasted multi-line text continues as an
--- indented sub-line, which is how the vault's existing tangents with a second
--- thought are written.
---@param text string
---@return string[]
function M.bullet(text)
  local c = cfg()
  local stamp = ""
  if c.timestamp then
    -- Local time by default, matching the daily-note filename and the `## Log`
    -- stamps this is filed next to. `g:tangent_timestamp_utc = 1` switches it.
    stamp = os.date((c.utc and "!" or "") .. " (%Y-%m-%d %H:%M)")
  end

  return core.bullet_lines(text, "- ", stamp)
end

-- ---------------------------------------------------------------------------
-- Ordering: newest first.
--
-- The stamp closes an entry, so an entry's date sits on its last line -- the
-- line M.bullet writes it to. `(YYYY-MM-DD HH:MM)` compares as a string, which
-- is why nothing here parses it.
-- ---------------------------------------------------------------------------

local STAMP = " %((%d%d%d%d%-%d%d%-%d%d %d%d:%d%d)%)%s*$"
local BULLET = "^[-*+]%s+%S"

--- The section heading alone, trailing whitespace allowed: `## Tangent Parking
--- Lot later` is a different section, not this one.
local SECTION_LINE = (function()
  local hashes, name = HEADING:match("^(#+)%s*(.-)%s*$")
  return "^" .. vim.pesc(hashes) .. "%s+" .. vim.pesc(name) .. "%s*$"
end)()

--- The number of `#`s on a markdown heading line, nil for anything else.
---@param line string
---@return integer|nil
local function heading_level(line)
  local hashes = line:match("^(#+)%s")
  return hashes and #hashes
end

--- Put the stamped entries of one group newest first, in place.
---
--- `table.sort` is not stable, so the original position is the tiebreak: two
--- captures inside one minute share a stamp, and an equal stamp keeps the order
--- the entries already have in the file rather than swapping them. A fresh
--- capture sits at the top of the group, so the newest of an equal-minute pair
--- leads. An entry without a stamp is hand-written (or
--- `g:tangent_timestamp = 0`): it never moves, and the stamped entries are
--- ordered among the positions the stamped ones hold.
---@param slots { lines: string[], stamp: string|nil, gap: integer }[]
local function order_group(slots)
  local stamped = {}
  for position, slot in ipairs(slots) do
    if slot.stamp then
      stamped[#stamped + 1] = { lines = slot.lines, stamp = slot.stamp, position = position }
    end
  end
  if #stamped < 2 then
    return
  end

  table.sort(stamped, function(a, b)
    if a.stamp ~= b.stamp then
      return a.stamp > b.stamp
    end
    return a.position < b.position
  end)

  local n = 0
  for _, slot in ipairs(slots) do
    if slot.stamp then
      n = n + 1
      slot.lines = stamped[n].lines
      slot.stamp = stamped[n].stamp
    end
  end
end

--- `lines` with the section's entries newest first.
---
--- Pure: a new list, the input untouched, and a section already in order comes
--- back byte for byte. A *group* is the run of entries that a heading, a
--- comment or a prose line separates, so a `### Goal:` block keeps its own
--- entries and the headings stay where they are; blank lines between entries are
--- layout and are re-emitted in the position they held.
---@param lines string[]
---@return string[]
local function order(lines)
  local at
  for i, line in ipairs(lines) do
    if line:match(SECTION_LINE) then
      at = i
      break
    end
  end
  if not at then
    return lines
  end

  -- The section runs to the next heading of the same or a higher level: a
  -- `### Goal:` inside it belongs to it, `## Operations` does not.
  local stop = #lines + 1
  for i = at + 1, #lines do
    local level = heading_level(lines[i])
    if level and level <= 2 then
      stop = i
      break
    end
  end

  local out = {}
  for i = 1, at do
    out[#out + 1] = lines[i]
  end

  local cursor = at + 1
  while cursor < stop do
    if not lines[cursor]:match(BULLET) then
      out[#out + 1] = lines[cursor]
      cursor = cursor + 1
    else
      local slots = {}
      while cursor < stop and lines[cursor]:match(BULLET) do
        local slot = { lines = { lines[cursor] }, gap = 0 }
        cursor = cursor + 1
        -- The entry's own lines: up to the next bullet, heading or blank. An
        -- unindented continuation is part of the entry too -- entries typed
        -- before the two-space convention exist in the vault.
        while
          cursor < stop
          and lines[cursor]:match("%S")
          and not lines[cursor]:match(BULLET)
          and not heading_level(lines[cursor])
        do
          slot.lines[#slot.lines + 1] = lines[cursor]
          cursor = cursor + 1
        end
        slot.stamp = slot.lines[#slot.lines]:match(STAMP)
        while cursor < stop and not lines[cursor]:match("%S") do
          slot.gap = slot.gap + 1
          cursor = cursor + 1
        end
        slots[#slots + 1] = slot
      end
      order_group(slots)
      for _, slot in ipairs(slots) do
        for _, line in ipairs(slot.lines) do
          out[#out + 1] = line
        end
        for _ = 1, slot.gap do
          out[#out + 1] = ""
        end
      end
    end
  end

  for i = stop, #lines do
    out[#out + 1] = lines[i]
  end
  return out
end

-- Ordering is applied where every capture already passes. The engine's `insert`
-- is what the float's <CR> (note-capture's commit_float -> M.append),
-- `:TangentAppend` and M.insert below all go through, and the write path has to
-- stay the engine's: it is the one that knows about loaded buffers and the
-- atomic temp-file rename. So the ordering extends that function for this one
-- heading; `#### Tasks` and `## Log` are handed back untouched.
local engine_insert = core.insert
function core.insert(lines, heading, bullets, place)
  local out = engine_insert(lines, heading, bullets, place)
  if heading ~= HEADING then
    return out
  end
  return order(out)
end

--- Insert `bullets` at the top of the parking lot, then order it newest first.
---
--- Placement is the engine's `"head"`: below the heading (and any note a
--- template puts under it), above the first entry and above every `### Goal:`
--- sub-heading. Capturing at the section's end would file an untagged tangent
--- under whichever goal happened to be written last -- a goal it does not
--- belong to -- and would leave the section's loose entries split into a group
--- above and a group below each heading. `"head"` keeps them one contiguous
--- group, and insertion-then-ordering is what makes newest-first a property of
--- the section rather than of the keystroke that added one entry.
---@param lines string[]
---@param bullets string[]
---@return string[]
function M.insert(lines, bullets)
  return core.insert(lines, HEADING, bullets, "head")
end

--- Append `text` to the parking lot.
---
--- `nil` is returned for blank input: pressing `<CR>` on an empty float is a
--- cancel, not an entry.
---@param text string
---@return string|nil path, string|nil err
function M.append(text)
  if type(text) ~= "string" or text:match("^%s*$") then
    return nil
  end

  return core.append(M.target_path(), HEADING, M.bullet(text), "head")
end

--- The one mode this capture has. Built per call so `g:tangent_prompt` is read
--- at the moment the float opens rather than once at load time.
---@return core.CaptureMode[]
local function modes()
  return {
    {
      name = "tangent",
      label = "Tangent",
      title = cfg().prompt,
      heading = HEADING,
      bullet = M.bullet,
      place = "head",
    },
  }
end

--- Open the capture float. `<CR>` saves; `<C-c>` cancels; `<Esc>` leaves insert
--- mode and, from normal mode, asks before discarding.
---@param opts { oneshot: boolean|? }|nil
function M.capture(opts)
  core.capture({
    modes = modes(),
    -- A function, not a path: `g:tangent_parking_lot_path` is read when the
    -- entry lands, exactly as :TangentAppend still reads it.
    path = M.target_path,
    oneshot = opts and opts.oneshot,
  })
end

function M.ensure_server()
  return core.ensure_server()
end

function M.setup()
  vim.keymap.set("n", "<leader>nT", function()
    M.capture()
  end, { desc = "Capture tangent to parking lot" })

  vim.api.nvim_create_user_command("TangentCapture", function(cmd)
    M.capture({ oneshot = cmd.bang })
  end, { bang = true, desc = "Capture a tangent into the parking lot (:TangentCapture! quits when done)" })

  vim.api.nvim_create_user_command("TangentAppend", function(cmd)
    local path, err = M.append(cmd.args)
    if not path then
      vim.notify("tangent: " .. tostring(err or "nothing to append"), vim.log.levels.ERROR)
    end
  end, { nargs = "+", desc = "Append text to the tangent parking lot without opening the float" })

  -- Publish the RPC address for the external trigger. VimEnter rather than
  -- setup() so the address exists before anything can try to reach it.
  vim.api.nvim_create_autocmd("VimEnter", {
    group = vim.api.nvim_create_augroup("TangentCaptureServer", { clear = true }),
    once = true,
    callback = function()
      M.ensure_server()
    end,
  })
end

return M
