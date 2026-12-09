-- Tape of non-insert-mode commands, shown in the statusline.
--
-- Unlike a plain `showcmd`/`%S` display, this keeps a short history of the
-- normal/visual-mode commands you typed, and it survives insert mode: type
-- `ciw`, the tape reads `ciw ⟨ins⟩` while you type the replacement text, and
-- the `kj` that leaves insert mode is appended as its own segment.
--
-- What `vim.on_key` reports here is not one event per keystroke: hardtime maps
-- most normal-mode keys, which-key maps `g`, mini.ai maps `o:i`/`o:a`, so a key
-- arrives as a `<Lua>`-ish `key` plus the user's actual key in `typed`. Held
-- mapping prefixes are flushed as a multi-key batch and then replayed with an
-- empty `typed`. Therefore:
--   * `typed` is the truth; an empty `typed` is a replay and is ignored;
--   * a multi-key batch whose text is a registered mapping (`<Space>ff`) is
--     exactly one segment;
--   * any other multi-key batch is a held prefix nvim flushed, so its keys are
--     walked through the grammar with the already-recorded overlap trimmed
--     off -- that is what keeps `ciw` whole while mini.ai holds `i`.
--
-- Segmentation: a key closes the segment under construction unless it can only
-- open further pending state (a count, a builtin prefix, an operator, or -- in
-- visual/operator-pending mode -- a text object). The tape is a ring of the
-- last MAX_SEGMENTS segments, consecutive identical ones coalesce (`j×5`), and
-- only landing in a different real file buffer clears it.
local M = {}

local MAX_SEGMENTS = 8
local MAX_CHARS = 40
-- A note's statusline is the lean one (mode + file name + tape + cursor
-- position). Measured at 53 columns: 22 of them are chrome (mode, separators,
-- cursor position and padding), so the tape gets what the file name leaves.
-- Reserving it matters twice: without the cap nvim clips the *start* of the
-- right-aligned half and cuts a token in half, and a tape that overruns by even
-- two columns pushes the file name into the truncation point instead.
local NOTE_FT = { markdown = true, text = true }
local NOTE_CHROME = 22 -- mode + separators + cursor position + padding
local MIN_CHARS = 12
local INSERT_MARK = " ⟨ins⟩"
local COALESCE = "×"
-- One press is reported up to three times within ~7 ms (a Lua mapping, its
-- flushed key, its replay); two real presses are never that close.
local DUPLICATE_MS = 10

local uv = vim.uv or vim.loop

--- Characters the tape may take in the statusline of the current buffer.
local function max_chars()
  if not NOTE_FT[vim.bo.filetype] then
    return MAX_CHARS
  end
  local name = vim.fn.strdisplaywidth(vim.fn.expand("%:t"))
  return math.max(MIN_CHARS, math.min(MAX_CHARS, vim.o.columns - NOTE_CHROME - name))
end

-- { text = "ciw", n = 1 } per committed segment.
local segments = {}
-- Raw keys (one string per key) of the segment under construction.
local pending = {}
local in_insert = false
-- Set when a mapping reported the insert exit itself (`kj`), so the
-- InsertLeave fallback does not add a second segment.
local exit_reported = false
local last_insert_key = "<Esc>"
local last_buf = vim.api.nvim_get_current_buf()
-- Every registered mapping lhs, in `:map` display form, so a batch reported by
-- `on_key` can be told apart from a held prefix that nvim simply flushed.
local mapped = {}
-- Set by `q`: the key after it is the register name (or the `:`/`/` of a
-- cmdline), and neither belongs on the tape.
local skip_next = false
-- The last key handed to the grammar, for the duplicate check below.
local last_typed, last_typed_ms = nil, 0

local function refresh_mappings()
  mapped = {}
  for _, m in ipairs(vim.api.nvim_get_keymap("")) do
    mapped[m.lhs] = true
  end
end

local function redraw()
  vim.schedule(function()
    pcall(vim.cmd, "redrawstatus")
  end)
end

local function pend_raw()
  return table.concat(pending)
end

-- nvim spells a control key with its letter in uppercase (`<C-S>` for <C-s>),
-- which reads as a different chord than the one pressed -- and <C-s> is what
-- the save mapping is spelled with. Only single letters lose the shift:
-- `<C-Space>`, `<Esc>` and `<CR>` keep their names.
local function key_label(text)
  return (vim.fn.keytrans(text):gsub("<C%-(%u)>", function(letter)
    return "<C-" .. letter:lower() .. ">"
  end))
end

local function pend_text()
  return key_label(pend_raw())
end

local function seg_text(seg)
  if seg.n > 1 then
    return seg.text .. COALESCE .. seg.n
  end
  return seg.text
end

---@return string text to place in the statusline (empty when the tape is empty)
function M.status()
  local parts = {}
  for _, seg in ipairs(segments) do
    parts[#parts + 1] = seg_text(seg)
  end
  if #pending > 0 then
    parts[#parts + 1] = pend_text()
  end
  local tape = table.concat(parts, " ")
  local max = max_chars()
  local chars = vim.fn.strchars(tape)
  if chars > max then
    -- Keep the newest keys; the oldest end is the one worth losing.
    tape = "…" .. vim.fn.strcharpart(tape, chars - max + 1, max - 1)
  end
  if in_insert then
    return tape .. INSERT_MARK
  end
  return tape
end

_G.CarlyPendingKeys = M.status

local function push_segment(text)
  if text == nil or text == "" or text:find("<Plug>", 1, true) then
    return
  end
  local last = segments[#segments]
  if last and last.text == text then
    last.n = last.n + 1
  else
    segments[#segments + 1] = { text = text, n = 1 }
    while #segments > MAX_SEGMENTS do
      table.remove(segments, 1)
    end
  end
  redraw()
end

--- Fold trailing segments that are this mapping's own leading keys back into
--- it: nvim reports a mapping's first key on its own while it waits to see
--- whether a longer mapping matches, so `<Space>ff` arrives as `<Space>` then
--- `<Space>ff`.
local function absorb_prefix(text)
  while #segments > 0 do
    local last = segments[#segments]
    if last.n ~= 1 or #last.text >= #text or text:sub(1, #last.text) ~= last.text then
      return
    end
    table.remove(segments)
  end
end

local function commit_pending()
  if #pending == 0 then
    return
  end
  local text = pend_text()
  pending = {}
  push_segment(text)
end

local function clear()
  segments = {}
  pending = {}
  skip_next = false
  redraw()
end

--- Report a command that `on_key` cannot see, because it was consumed inside
--- insert mode. The `kj` mapping calls this before `<Esc>`.
function M.push(label)
  push_segment(label)
  exit_reported = true
end

function M.clear()
  clear()
end

-- Grammar ------------------------------------------------------------------

-- Keys that make the *next* key an argument rather than a new command.
local ARG_CONTINUES = { ['"'] = true } -- register: an operator still follows
local ARG_COMPLETES = {
  ["'"] = true,
  ["`"] = true,
  m = true,
  r = true,
  f = true,
  F = true,
  t = true,
  T = true,
  ["@"] = true,
}

-- Two-character operators: `gu`, `gU`, `g~`, `g?`, `gq`, `gw`, `g@` stay
-- pending until their motion or doubled key arrives.
local G_OPERATOR_AFTER = { u = true, U = true, ["~"] = true, ["?"] = true, q = true, w = true, ["@"] = true }

-- `zf`/`zF` are fold operators; everything else after `z` finishes the command.
local Z_OPERATOR_AFTER = { f = true, F = true }

-- Normal mode: keys that only open pending state and never end a segment.
local NORMAL_PREFIX = {
  g = true,
  z = true,
  Z = true,
  ["["] = true,
  ["]"] = true,
  ['"'] = true,
  ["'"] = true,
  ["`"] = true,
  m = true,
  r = true,
  ["@"] = true,
  v = true,
  V = true,
  ["\22"] = true, -- <C-v>
  ["\23"] = true, -- <C-w>
  d = true,
  y = true,
  c = true,
  ["<"] = true,
  [">"] = true,
  ["="] = true,
  ["!"] = true,
  f = true,
  F = true,
  t = true,
  T = true,
}

-- Operator-pending: a motion or text object closes. `d` is absent on purpose:
-- the second `d` of `dd` is the linewise object.
local OP_PREFIX = {
  g = true,
  z = true,
  ["["] = true,
  ["]"] = true,
  ['"'] = true,
  ["'"] = true,
  ["`"] = true,
  i = true,
  a = true,
  f = true,
  F = true,
  t = true,
  T = true,
  ["\23"] = true,
}

-- Visual: keys are buffered until a command executes on the selection.
local VISUAL_CLOSE = {
  d = true,
  y = true,
  c = true,
  x = true,
  X = true,
  s = true,
  S = true,
  C = true,
  D = true,
  Y = true,
  R = true,
  J = true,
  ["~"] = true,
  ["<"] = true,
  [">"] = true,
  u = true,
  U = true,
  p = true,
  P = true,
}

local OPERATOR = { d = true, y = true, c = true, ["<"] = true, [">"] = true, ["="] = true, ["!"] = true }
local INSERT_ENTRY =
  { i = true, a = true, o = true, s = true, S = true, C = true, R = true, I = true, A = true, O = true }
local VISUAL_ENTRY = { v = true, V = true, ["\22"] = true }

local function is_count(raw)
  if raw:match("^[1-9]$") then
    return true
  end
  -- `0` is a count only while a count is already being typed; otherwise it is
  -- the "start of line" motion.
  return raw == "0" and #pending > 0 and pend_raw():match("^%d+$") ~= nil
end

-- Prefix keys whose next key normally finishes the command (`zz`, `[d`, ...).
local PREV_TAIL = { ["g"] = true, ["z"] = true, ["["] = true, ["]"] = true, ["\23"] = true }

local function closes_now(raw, mode)
  local prev = pending[#pending]
  if prev then
    if ARG_CONTINUES[prev] then
      return false
    end
    if ARG_COMPLETES[prev] then
      return true
    end
    if prev == "g" and G_OPERATOR_AFTER[raw] then
      return false
    end
    if prev == "z" and Z_OPERATOR_AFTER[raw] then
      return false
    end
    if PREV_TAIL[prev] then
      return true
    end
  end
  if mode:sub(1, 1) == "v" then
    return VISUAL_CLOSE[raw] == true
  end
  if mode:sub(1, 2) == "no" then
    return not (OP_PREFIX[raw] or is_count(raw))
  end
  return not (NORMAL_PREFIX[raw] or is_count(raw))
end

--- Mode the key `raw` leaves behind, used to walk a batch of keys.
local function next_mode(raw, mode)
  local first = mode:sub(1, 1)
  if first == "v" then
    return VISUAL_CLOSE[raw] and "n" or mode
  end
  if mode:sub(1, 2) == "no" then
    return (OP_PREFIX[raw] or is_count(raw)) and mode or "n"
  end
  if OPERATOR[raw] then
    return "no"
  end
  if VISUAL_ENTRY[raw] then
    return "v"
  end
  if INSERT_ENTRY[raw] then
    return "i"
  end
  return "n"
end

--- UTF-8 aware chunks: one entry per typed key.
---
--- One typed key is not always one byte, and not always UTF-8: nvim encodes a
--- special key (an arrow, a <Cmd> mapping's key, or any chord a terminal
--- reports through the kitty / modifyOtherKeys protocol) as a K_SPECIAL
--- sequence -- Ctrl-s arrives as 0x80 0xfc 0x04 'S'. The byte after K_SPECIAL
--- says how long it is, and KS_MODIFIER (0xfc) prefixes a mask and the key
--- itself. Reading that 0xfc as a UTF-8 lead swallowed the rest of the key,
--- which is how one save reached the tape as `<80> ü<C-d>S`.
local function key_size(text, i)
  local byte = text:byte(i)
  if byte == 0x80 then
    if text:byte(i + 1) == 0xfc and text:byte(i + 3) == 0x80 then
      return 3 + key_size(text, i + 3) -- <mods> in front of a special key
    end
    return text:byte(i + 1) == 0xfc and 4 or 3
  end
  if byte >= 0xF0 then
    return 4
  end
  if byte >= 0xE0 then
    return 3
  end
  if byte >= 0xC0 then
    return 2
  end
  return 1
end

local function chunks(text)
  local out, i = {}, 1
  while i <= #text do
    local size = math.min(key_size(text, i), #text - i + 1)
    out[#out + 1] = text:sub(i, i + size - 1)
    i = i + size
  end
  return out
end

--- Drop the part of a held-prefix batch that repeats what was already
--- recorded: nvim flushes `iw` after reporting `i` on its own.
local function strip_overlap(text)
  local recorded = pend_raw()
  for size = math.min(#text, #recorded), 1, -1 do
    if text:sub(1, size) == recorded:sub(-size) then
      return text:sub(size + 1)
    end
  end
  return text
end

--- One press is reported two or three times here (a Lua mapping, its flushed
--- key, sometimes a replay). Events for the *same* key that arrive together
--- are one press; two real presses are far apart, so `gg` / `yy` / `zz` keep
--- both. Timed rather than compared with the pending buffer, because the twin
--- events can straddle a commit.
local function is_duplicate(text)
  local now = uv.hrtime() / 1e6
  local dup = text == last_typed and (now - last_typed_ms) < DUPLICATE_MS
  last_typed, last_typed_ms = text, now
  return dup
end

--- Walk keys through the grammar, committing wherever a command completes.
local function feed(text, mode)
  local sim = mode
  local batch = vim.fn.strchars(text) > 1
  local rest = batch and strip_overlap(text) or text
  if rest == "" then
    return
  end
  if sim:sub(1, 1) == "i" or sim:sub(1, 1) == "R" or sim:sub(1, 1) == "t" or sim:sub(1, 2) == "ni" then
    return -- insert-mode text is never part of the tape
  end
  if sim:sub(1, 1) == "c" then
    pending = {}
    return
  end
  for _, raw in ipairs(chunks(rest)) do
    if skip_next then
      -- The key after `q` is a register name, or the `:`/`/` that opens a
      -- cmdline while recording; it never reaches the tape itself.
      skip_next = false
      if raw == ":" or raw == "/" or raw == "?" then
        pending = {}
        sim = "c"
      end
    elseif raw == "\27" or raw == "\3" then
      -- <Esc>/<C-c> cancel what is pending; the fragment stays on the tape.
      if #pending > 0 then
        pending[#pending + 1] = raw
        commit_pending()
      end
      sim = "n"
    elseif raw == ":" or raw == "/" or raw == "?" then
      -- Cmdline entries and searches are excluded, with whatever led to them.
      pending = {}
      sim = "c"
    elseif raw == "q" and sim == "n" then
      -- Macro recording start/stop stays off the tape entirely.
      skip_next = true
      sim = "n"
    elseif not is_duplicate(raw) then
      local close = closes_now(raw, sim)
      pending[#pending + 1] = raw
      if close then
        commit_pending()
      end
      sim = next_mode(raw, sim)
    end
  end
  redraw()
end

refresh_mappings()
vim.schedule(refresh_mappings) -- after lazy plugins install their mappings
vim.api.nvim_create_autocmd({ "VimEnter", "BufEnter", "User" }, {
  pattern = { "*", "LazyDone" },
  callback = refresh_mappings,
})

-- Recording ----------------------------------------------------------------

local ns = vim.api.nvim_create_namespace("carly_pending_keys")

vim.on_key(function(key, typed)
  local mode = vim.api.nvim_get_mode().mode
  local first = mode:sub(1, 1)
  if typed == nil or typed == "" then
    return -- replay of a batch that was already reported
  end

  -- Insert, replace, insert-normal (<C-o>) and terminal: text typed there is
  -- not part of the tape. Remember the last key so an exit that no mapping
  -- reported can still be named.
  if first == "i" or first == "R" or first == "t" or mode:sub(1, 2) == "ni" then
    if key == typed then
      last_insert_key = key_label(key)
    else
      -- A mapping fired inside insert. It can be the mapping that leaves
      -- insert for us -- the save presses <Esc> on our behalf -- and then it,
      -- not the character before it, is the exit InsertLeave has to name.
      last_insert_key = key_label(typed)
    end
    return
  end

  -- Macro recording: nothing typed while recording belongs on the tape.
  if vim.fn.reg_recording() ~= "" then
    pending = {}
    return
  end

  -- A multi-key batch is either a real mapping (`<Space>ff`, which nvim keys
  -- as the whole lhs) or a held prefix that nvim flushed (op-pending `iw`).
  -- Only a registered mapping is atomic; the rest is walked key by key.
  if vim.fn.strchars(typed) > 1 and mapped[typed] then
    local text = key_label(typed)
    local recorded = pend_raw()
    if recorded ~= "" and typed:sub(1, #recorded) == recorded and not recorded:match("^%d+$") then
      -- The pending keys are this mapping's own leading keys, already reported
      -- one by one while nvim waited to see whether the mapping would match.
      pending = {}
    elseif #pending > 0 and recorded:match("^%d+$") then
      text = pend_text() .. text -- a count applied to a mapping
      pending = {}
    end
    absorb_prefix(text)
    push_segment(text)
    return
  end

  feed(typed, mode)
end, ns)

-- Insert mode is a hole in the tape: the command that opened it stays visible,
-- and whatever leaves insert mode becomes the next segment. Prompt buffers
-- (pickers, `:`-less inputs) have their own insert sessions and are skipped.
local function real_buffer()
  return vim.bo[vim.api.nvim_get_current_buf()].buftype == ""
end

vim.api.nvim_create_autocmd("InsertEnter", {
  callback = function()
    if not real_buffer() then
      return
    end
    commit_pending()
    in_insert = true
    redraw()
  end,
})

vim.api.nvim_create_autocmd("InsertLeave", {
  callback = function()
    if not real_buffer() then
      return
    end
    local mode = vim.api.nvim_get_mode().mode
    if mode:sub(1, 2) == "ni" then
      -- <C-o>: one normal command inside insert mode, not an exit.
      in_insert = true
      return
    end
    in_insert = false
    if not exit_reported then
      push_segment(last_insert_key)
    end
    last_insert_key = "<Esc>"
    exit_reported = false
    redraw()
  end,
})

-- The tape belongs to the work, not to the window: only landing in a different
-- real file buffer clears it. Pickers and prompts are floating and/or have a
-- buftype, so opening telescope does not wipe the tape.
vim.api.nvim_create_autocmd("BufEnter", {
  callback = function()
    local buf = vim.api.nvim_get_current_buf()
    if vim.api.nvim_win_get_config(0).relative ~= "" or vim.bo[buf].buftype ~= "" then
      return
    end
    if buf == last_buf then
      return
    end
    last_buf = buf
    clear()
  end,
})

return M
