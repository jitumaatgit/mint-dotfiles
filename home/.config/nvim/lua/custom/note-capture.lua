-- note-capture.lua
--
-- The engine every capture in this config shares. It resolves today's daily
-- note, creates it when it does not exist, formats an entry, inserts it into a
-- section, writes it through the buffer when one is loaded and atomically
-- through a temp file when it is not -- and the float that collects the text.
-- One place for the write path is the point: the rules below are the ones that
-- cost real notes when they are got wrong.
--
-- The features on top are specs (tangent-capture.lua, daily-note.lua): a name,
-- the section the entry lands in, and how one entry is spelled.
--
-- Invariants this module is built around (see docs/guide/tangent-capture.md and
-- docs/guide/daily-note.md):
--   * No register, mark, jumplist entry or undo state belongs to a capture:
--     the float is its own scratch buffer and nothing is ever yanked, so
--     closing it is enough to leave the note you were in untouched.
--   * The write is durable the moment <CR> is pressed: it never waits for a
--     later :w of somebody else's buffer. When the target file *is* already
--     open in a buffer the text is appended through that buffer instead of the
--     file, because writing the file underneath a loaded buffer leaves the
--     buffer stale and its next :w silently reverts the entry.
--   * A crash between "user pressed <CR>" and "bytes on disk" must not be able
--     to truncate a note, hence the temp-file + rename in atomic_write().
--   * Timestamps are local time, matching the daily-note filename and the
--     `## Log` stamps they sit beside. Nothing else in this vault is UTC.

local M = {}

local VAULT = "~/notes"
local MAX_FLOAT_HEIGHT = 6

-- Mirror of plugins/obsidian.lua's daily_notes stanza, used only when
-- obsidian.nvim has not been loaded (it is lazy, ft=markdown). When it *is*
-- loaded its own client answers, so the two can never disagree in practice.
local DAILY_SUBDIR = "docs/30-dailynotes"
local DAILY_FORMAT = "%Y/%m/%Y-%m-%d"

local uv = vim.uv or vim.loop

--- Read a `g:` variable that may be set from Lua (booleans) or Vimscript
--- (0/1, "0"/"1"). Absent or empty means "use the default".
---@param name string
---@param default boolean
---@return boolean
function M.flag(name, default)
  local value = vim.g[name]
  if value == nil or value == "" then
    return default
  end
  return value == true or value == 1 or value == "1" or value == "true"
end

--- Daily note for `ts` (epoch seconds; nil = now), resolved the way the
--- vault actually lays it out (docs/30-dailynotes/YYYY/MM/YYYY-MM-DD.md).
---
--- obsidian.nvim is asked first when it is loaded, because it owns
--- `daily_notes.folder` and `daily_notes.date_format` -- the mirror below is
--- only for sessions that never load the plugin (a scratch buffer, a test).
---@param ts integer|nil
---@return string
function M.daily_note_path(ts)
  local obsidian = package.loaded["obsidian"]
  if obsidian and obsidian.get_client then
    local ok, path = pcall(function()
      return obsidian.get_client():daily_note_path(ts)
    end)
    if ok and path then
      return tostring(path)
    end
  end

  return string.format("%s/%s/%s.md", vim.fn.expand(VAULT), DAILY_SUBDIR, os.date(DAILY_FORMAT, ts or os.time()))
end

--- The daily-note skeleton for the day of `ts` (epoch seconds; nil = now):
--- Saturday and Sunday have their own templates, the weekday one otherwise.
---
--- Both creation paths need it -- obsidian.nvim reads
--- `daily_notes.template` from its options when it makes the note, and the
--- verbatim fallback in M.ensure_file copies the file directly -- so this is
--- the one place the weekday/weekend split is decided. The instant
--- arithmetic is obsidian.nvim's own `Client.daily` shape, so an offset
--- command (`:ObsidianToday -1`, `:ObsidianToday 1`) selects the template
--- of the day it opens, not of today.
---@param ts integer|nil
---@return string template vault path
function M.daily_template(ts)
  local wday = os.date("*t", ts or os.time()).wday
  if wday == 7 then
    return "docs/50-templates/saturday-dailynote-template.md"
  elseif wday == 1 then
    return "docs/50-templates/sunday-dailynote-template.md"
  end
  return "docs/50-templates/dailynote-template.md"
end

--- Point obsidian.nvim's next daily-note creation at the right skeleton.
---
--- A no-op when the plugin is not loaded; the M.ensure_file fallback then
--- creates the note from M.daily_template() directly, so an unloaded plugin
--- cannot produce a weekday note on a Saturday either.
---
--- The path is absolute on purpose. obsidian.nvim's `resolve_template`
--- (templates.lua) tries `<templates_dir>/<name>` and then `Path:new(<name>)`
--- -- and that second candidate is resolved against the *process cwd*, not the
--- workspace. A vault-relative name therefore only worked when nvim was
--- started inside ~/notes; from $HOME `:ObsidianToday 1` died with
--- "Template 'docs/50-templates/...' not found".
---@param ts integer|nil
function M.apply_daily_template(ts)
  local obsidian = package.loaded["obsidian"]
  if obsidian and obsidian.get_client then
    obsidian.get_client().opts.daily_notes.template =
        vim.fn.expand(VAULT .. "/" .. M.daily_template(ts))
  end
end

--- The heading written into a newly created daily note.
---@param ts integer|nil
---@return string
function M.daily_heading(ts)
  return os.date("%Y-%m-%d %A", ts or os.time())
end

--- The bare `YYYY-MM-DD` of a daily note, or nil when its path carries none.
---@param path string
---@return string|nil
local function date_in_path(path)
  return path:match("(%d%d%d%d%-%d%d%-%d%d)%.md$")
end

--- Unix time for the date `offset_days` calendar days from `ts`, at noon.
---
--- `os.time() + offset_days * 86400` is wrong across a DST transition: from
--- 00:30 on a fall-back day, +86400 lands at 23:30 *the same* day, so
--- `:ObsidianToday 1` would reopen today's note. obsidian.nvim's own
--- `Client.daily` computes it that way (client.lua), which is why the caller
--- passes this timestamp to `_daily` instead. Noon keeps the result
--- unambiguous, and os.time normalises an out-of-range day.
---@param offset_days integer|nil
---@param ts integer|nil
---@return integer
function M.daily_timestamp(offset_days, ts)
  local t = os.date("*t", ts or os.time())
  return os.time({ year = t.year, month = t.month, day = t.day + (offset_days or 0), hour = 12 })
end

local DUE_TAG = "@due%(([^)]*)%)"
local TASK_LINE = "^%s*[-*+]%s+%[.%]"

--- Is `value` a 24-hour `HH:MM`? Minutes are required and two digits: the
--- shape both readers of the tag (`checkmate-due-notify`,
--- `daily_task_brief.py`) parse. `9:00` and `12pm` parse nowhere.
---@param value string
---@return boolean
local function is_due_time(value)
  local hour, minute = value:match("^(%d%d):(%d%d)$")
  return hour ~= nil and tonumber(hour) < 24 and tonumber(minute) < 60
end

--- Resolve one `@due(...)` argument for the note dated `date`.
---
--- An absolute value is returned untouched: rendering must be idempotent, and
--- a hand-written due is the reader's to validate, not this function's. A
--- placeholder this note cannot resolve returns nil plus a reason, so the
--- caller can leave the line alone and say why -- halving a bad value into a
--- plausible-looking one would hide the mistake from the reader that warns.
---@param raw string
---@param date string YYYY-MM-DD
---@return string|nil, string|nil
local function render_due_value(raw, date)
  local body = vim.trim(raw)
  local head, tail = body:match("^(%S+)%s*(.*)$")
  if not head then
    return nil, "empty @due()"
  end
  if head == "{date}" or head == "{DATE}" then
    if tail == "" then
      return date
    end
    if not is_due_time(tail) then
      return nil, "time must be HH:MM, got '" .. tail .. "'"
    end
    return date .. " " .. tail
  end
  if body:find("{", 1, true) then
    return nil, "unknown placeholder in @due(" .. body .. ")"
  end
  return raw
end

--- Fill a freshly created daily note: its `{DATE}{DayOfTheWeek}` heading and
--- the `{date}` placeholder inside `@due(...)` on task lines.
---
--- One rule for every creator (`:ObsidianToday`, `:DailyNote`, `<leader>nD` /
--- `:DailyNoteFor`, the fallback copy) is the point: a due authored once in the
--- template becomes an absolute local datetime on the day the note is for, and
--- the task turns overdue at that moment because `checkmate-due-notify` reads
--- the same tag.
---
--- The note's own filename is the authority for the date, not the clock: a
--- note for yesterday (`:ObsidianToday -1`, a Python-recreated day) must not
--- be stamped today.
---
--- Only the heading line and task lines carrying `@due(` are touched, and
--- only when something actually changed. Writing goes through the loaded
--- buffer when there is one, for the reason in this module's header.
---@param path string
---@param ts integer|nil
---@return boolean changed
function M.render_daily_note(path, ts)
  local buf = M.buffer_for(path)
  local lines
  if buf then
    lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  elseif vim.fn.filereadable(path) == 1 then
    lines = vim.fn.readfile(path)
  else
    return false
  end

  -- The heading is rendered on any line, because obsidian.nvim writes the
  -- template body after the note's frontmatter; the due is rendered only on a
  -- checkbox line, so prose and the `## Log` stats line cannot be rewritten.
  local date = date_in_path(path)
  local day_ts = ts
  if date then
    local year, month, day = date:match("(%d%d%d%d)-(%d%d)-(%d%d)")
    day_ts = os.time({
      year = tonumber(year),
      month = tonumber(month),
      day = tonumber(day),
      hour = 12,
    })
  else
    date = os.date("%Y-%m-%d", day_ts or os.time())
  end

  local changed = false
  for i, line in ipairs(lines) do
    if line == "# {DATE}{DayOfTheWeek}" then
      lines[i] = "# " .. M.daily_heading(day_ts)
      changed = true
    elseif line:match(TASK_LINE) then
      local bad
      local rendered = line:gsub(DUE_TAG, function(raw)
        local value, reason = render_due_value(raw, date)
        if not value then
          bad = bad or reason
          return nil
        end
        if value == raw then
          return nil
        end
        return "@due(" .. value .. ")"
      end)
      if bad then
        vim.notify(
          ("%s: cannot render @due: %s"):format(path, bad),
          vim.log.levels.WARN
        )
      end
      if rendered ~= line then
        lines[i] = rendered
        changed = true
      end
    end
  end

  if not changed then
    return false
  end
  if buf then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("silent write")
    end)
  else
    vim.fn.writefile(lines, path)
  end
  return true
end

--- Create `path` when it does not exist yet, from the template for `ts`
--- (epoch seconds; nil = now: weekday vs Saturday vs Sunday skeleton).
---
--- Prefers obsidian.nvim, which applies the vault's folder, frontmatter and
--- template rules; only falls back to copying the template verbatim.
---@param path string
---@param ts integer|nil
---@return boolean ok, string|nil err
function M.ensure_file(path, ts)
  if uv.fs_stat(path) then
    return true
  end

  local dir = vim.fn.fnamemodify(path, ":h")
  vim.fn.mkdir(dir, "p")
  if vim.fn.isdirectory(dir) == 0 then
    return false, "cannot create directory " .. dir
  end

  local obsidian = package.loaded["obsidian"]
  if obsidian and obsidian.get_client then
    M.apply_daily_template(ts)
    local ok = pcall(function()
      local client = obsidian.get_client()
      if client._daily then
        client:_daily(ts or os.time())
      else
        client:today()
      end
    end)
    if ok and uv.fs_stat(path) then
      M.render_daily_note(path, ts)
      return true
    end
  end

  local template = vim.fn.expand(VAULT .. "/" .. M.daily_template(ts))
  local body
  if vim.fn.filereadable(template) == 1 then
    body = vim.fn.readfile(template)
  else
    body = { "# " .. os.date("%Y-%m-%d", ts or os.time()), "" }
  end
  if vim.fn.writefile(body, path) ~= 0 then
    return false, "cannot write " .. path
  end
  -- The fallback copy is the only creator that never goes through
  -- render_daily_note otherwise, so the heading and any `@due({date} ...)`
  -- are filled in here too. One rule, every creator.
  M.render_daily_note(path, ts)
  return true
end

--- The number of `#`s on a markdown heading line, nil for anything else.
---@param line string
---@return integer|nil
local function heading_level(line)
  local hashes = line:match("^(#+)%s")
  if hashes then
    return #hashes
  end
  return nil
end

--- Does `line` read exactly `heading`, allowing the trailing whitespace some
--- editors leave behind? `"#### Tasks"` must not match `"#### Tasks later"`.
---@param line string
---@param heading string
---@return boolean
local function is_heading(line, heading)
  local hashes = heading:match("^(#+)")
  local name = heading:sub(#hashes + 1):gsub("^%s+", ""):gsub("%s+$", "")
  return line:match("^" .. hashes .. "%s+" .. vim.pesc(name) .. "%s*$") ~= nil
end

--- The line a `"head"` insert goes before: the first line of the section's own
--- content.
---
--- A blank line or an HTML comment directly under the heading is not content
--- -- the daily template may put a note there -- so a capture goes below that
--- preamble and above the first entry, sub-heading or prose line. That is what
--- keeps the section's loose entries one contiguous group instead of leaving a
--- new entry stranded above the comment. A section with no content at all
--- reports the line after the heading (and its comment), so the blank line
--- before the next `##` stays where it is.
---@param lines string[]
---@param at integer line the section's heading is on
---@param stop integer first line after the section
---@return integer
local function head_index(lines, at, stop)
  local after_comment = at
  local in_comment = false
  for i = at + 1, stop - 1 do
    local line = lines[i]
    if in_comment then
      after_comment = i
      if line:find("-->", 1, true) then
        in_comment = false
      end
    elseif line:match("^%s*$") then
      -- Blank: layout, not content.
    elseif line:match("^%s*<!%-%-") then
      after_comment = i
      in_comment = line:find("-->", 1, true) == nil
    else
      return i
    end
  end
  return after_comment + 1
end

--- Insert `bullets` into the section of `lines` headed by `heading`.
---
--- Pure: returns a new list and never touches its input, so it can be
--- exercised without a vault (see daily-note_test.lua).
---
--- Where the entry lands is `place`:
---   * `"bottom"` (the default) after the last non-blank line of the section,
---     which keeps the blank line separating the section from the next heading
---     where it is, and lets a section that ends in a sub-heading capture into
---     that sub-section.
---   * `"top"` immediately under the heading line. A section that carries
---     `##### Goal:` subsections must not have loose entries appended after
---     them -- `#### Tasks` would file a new task under somebody's goal -- so
---     its capture goes straight under the heading, and going there every time
---     also reads as reverse chronological order (newest first).
---   * `"head"` the top of the section's own content: below the heading and any
---     comment/blank preamble under it, above the first entry and above every
---     sub-heading. A section that groups entries under `### Goal:` headings
---     must not capture a loose entry into whichever goal happens to be last,
---     and this is the placement that keeps those loose entries together.
--- A section of any depth can be named -- the search stops at the next heading
--- of the same or a higher level, so `#### Tasks` runs to the `## Notepad`
--- that follows it. A missing section is appended at the end of the file.
---@param lines string[]
---@param heading string
---@param bullets string[]
---@param place "top"|"head"|"bottom"|nil
---@return string[]
function M.insert(lines, heading, bullets, place)
  local out = {}
  for i = 1, #lines do
    out[i] = lines[i]
  end

  local hashes = heading:match("^(#+)")
  local level = hashes and #hashes or 2

  local at
  for i, line in ipairs(out) do
    if is_heading(line, heading) then
      at = i
      break
    end
  end

  if not at then
    while #out > 0 and out[#out]:match("^%s*$") do
      table.remove(out)
    end
    if #out > 0 then
      out[#out + 1] = ""
    end
    out[#out + 1] = heading
    at = #out
  end

  local stop = #out + 1
  for i = at + 1, #out do
    local child = heading_level(out[i])
    if child and child <= level then
      stop = i
      break
    end
  end

  local last
  if place == "top" then
    -- Directly under the heading, before anything else the section holds:
    -- even when the section is otherwise empty this stays a heading + entry
    -- with no blank in between, matching how the template writes the section.
    last = at
  elseif place == "head" then
    last = head_index(out, at, stop) - 1
  else
    last = at
    for i = at + 1, stop - 1 do
      if out[i]:match("%S") then
        last = i
      end
    end
  end

  for i = #bullets, 1, -1 do
    table.insert(out, last + 1, bullets[i])
  end
  return out
end

--- The markdown lines one entry occupies.
---
--- `prefix` starts the first line and `suffix` ends the entry on its last
--- non-blank line. Either can push a line past `textwidth`, so any entry that
--- still has a line over the limit is rewrapped onto indented continuation
--- lines; pasted multi-line text keeps that shape, which is how existing
--- entries in this vault are written.
---@param text string
---@param prefix string
---@param suffix string?
---@return string[]
function M.bullet_lines(text, prefix, suffix)
  local lines = vim.split(vim.trim(text), "\n", { plain = true })
  while #lines > 1 and lines[#lines]:match("^%s*$") do
    table.remove(lines)
  end

  local out = {}
  for i, line in ipairs(lines) do
    if i == 1 then
      out[i] = prefix .. line
    elseif line:match("^%s*$") then
      out[i] = ""
    else
      out[i] = "  " .. line
    end
  end

  -- A captured thought hard-wraps at 'textwidth' while it is typed, but the
  -- bullet's prefix and the stamp are added on top, so a line can still end up
  -- past the limit. The stamp marks the end of the entry, not the end of its
  -- first wrapped line.
  if suffix and suffix ~= "" then
    local last = #out
    while last > 1 and out[last]:match("^%s*$") do
      last = last - 1
    end
    out[last] = out[last] .. suffix
  end

  local width = vim.o.textwidth
  local too_wide = false
  for _, line in ipairs(out) do
    if width > 0 and #line > width then
      too_wide = true
      break
    end
  end
  if not too_wide then
    return out
  end

  -- Rewrap each blank-line-separated block. The entry's first line keeps the
  -- bullet itself; every other line is indented two spaces, and the words plus
  -- the stamp are spread evenly rather than packed, so no stub line is left
  -- behind.
  local rewrapped = {}
  local i = 1
  while i <= #out do
    if out[i]:match("^%s*$") then
      rewrapped[#rewrapped + 1] = out[i]
      i = i + 1
    else
      local words = {}
      while i <= #out and not out[i]:match("^%s*$") do
        for word in out[i]:gmatch("%S+") do
          words[#words + 1] = word
        end
        i = i + 1
      end
      local first_indent = (#rewrapped == 0) and "" or "  "
      local function indent(n)
        return (n == 1 and first_indent) or "  "
      end
      local count, k = 0, 1
      while k <= #words do
        local budget = width - #indent(count + 1)
        local cur = words[k]
        k = k + 1
        while k <= #words and #cur + 1 + #words[k] <= budget do
          cur = cur .. " " .. words[k]
          k = k + 1
        end
        count = count + 1
      end
      local block = {}
      local idx = 1
      for n = 1, count do
        local budget = width - #indent(n)
        local remaining = 0
        for j = idx, #words do
          remaining = remaining + #words[j] + 1
        end
        local target = math.ceil(remaining / (count - n + 1))
        local cur = ""
        while idx <= #words do
          local candidate = cur == "" and words[idx] or (cur .. " " .. words[idx])
          if cur ~= "" and (#candidate > budget or (#cur >= target and n < count)) then
            break
          end
          cur = candidate
          idx = idx + 1
        end
        block[n] = indent(n) .. cur
      end

      -- A lone bullet prefix is an empty list item. The word that could not
      -- fit is unbreakable (a URL has no spaces), so it keeps the prefix
      -- company even when the line passes 'textwidth'.
      if first_indent == "" and #block > 1 and block[1] == (prefix:gsub("%s+$", "")) then
        local word, rest = block[2]:match("^%s*(%S+)(.*)$")
        block[1] = block[1] .. " " .. word
        if rest:match("%S") then
          block[2] = "  " .. rest:gsub("^%s+", "")
        else
          table.remove(block, 2)
        end
      end
      for _, line in ipairs(block) do
        rewrapped[#rewrapped + 1] = line
      end
    end
  end
  return rewrapped
end

--- Replace `path` with `lines` without ever leaving a half-written file behind.
---@param path string
---@param lines string[]
---@return boolean ok, string|nil err
local function atomic_write(path, lines)
  local dir = vim.fn.fnamemodify(path, ":h")
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, "p")
  end

  local tmp = string.format("%s/.%s.note-capture.tmp", dir, vim.fn.fnamemodify(path, ":t"))
  if vim.fn.writefile(lines, tmp) ~= 0 then
    return false, "cannot write " .. tmp
  end

  -- rename() replaces the inode, so the temp file's mode would otherwise win
  -- over the note's (writefile creates 0644 before umask). `% 0x1000` peels the
  -- S_IFREG bits off st_mode, giving the permission bits on their own.
  local stat = uv.fs_stat(path)
  if stat then
    uv.fs_chmod(tmp, stat.mode % 0x1000)
  end

  local ok, err = uv.fs_rename(tmp, path)
  if not ok then
    uv.fs_unlink(tmp)
    return false, tostring(err)
  end
  return true
end

--- The loaded buffer holding `path`, if any.
---@param path string
---@return integer|nil
function M.buffer_for(path)
  local abs = uv.fs_realpath(path) or path
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= "" and (name == path or (uv.fs_realpath(name) or name) == abs) then
        return buf
      end
    end
  end
  return nil
end

--- Append `bullets` to a section of a note.
---
--- `path` nil means today's daily note. Blank bullets are a no-op: pressing
--- <CR> on an empty float is a cancel, not an entry. `place` is the insert
--- placement and defaults to the section's end; see M.insert.
---@param path string|nil
---@param heading string
---@param bullets string[]
---@param place "top"|"head"|"bottom"|nil
---@return string|nil path, string|nil err
function M.append(path, heading, bullets, place)
  if type(bullets) ~= "table" or #bullets == 0 then
    return nil
  end

  path = path or M.daily_note_path()
  if not uv.fs_stat(path) then
    local ok, err = M.ensure_file(path)
    if not ok then
      return nil, err
    end
  end

  -- Read from the buffer when there is one: the on-disk copy may be behind it,
  -- and rebuilding the file from disk would throw the buffer's pending edits
  -- away underneath the user.
  local buf = M.buffer_for(path)
  local lines = buf and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or vim.fn.readfile(path)
  lines = M.insert(lines, heading, bullets, place)

  if buf and vim.bo[buf].modifiable and not vim.bo[buf].readonly then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    -- nvim_buf_call() swaps the buffer into a temporary window without firing
    -- autocommands and restores the cursor and current buffer afterwards, so
    -- the window the user is looking at does not move.
    local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
      vim.cmd("silent write!")
    end)
    if not ok then
      return nil, tostring(err)
    end
    return path
  end

  local ok, err = atomic_write(path, lines)
  if not ok then
    return nil, err
  end
  return path
end

---@class CaptureMode
---@field name string          "task", "log", "tangent"
---@field label string         what a confirmation says: "Task"
---@field title string         border label: "Task > "
---@field heading string       section the entry lands in: "#### Tasks"
---@field place "top"|"head"|"bottom"|nil where in the section the entry lands; "top" = right under the heading, "head" = below the heading's comment/blank preamble, nil = the section's end
---@field bullet fun(text: string): string[]

---@class CaptureState
---@field win integer
---@field buf integer
---@field conf table
---@field modes CaptureMode[]
---@field mode integer
---@field oneshot boolean
---@field insert boolean
--- Where the entry goes: a literal path, a function returning one (so a target
--- that can change is read when the entry lands, not when the float opened), or
--- nil for today's daily note.
---@field path string|fun():string|nil

---@type CaptureState|nil
local state = nil

---@param st CaptureState
---@return CaptureMode
local function current_mode(st)
  return st.modes[st.mode]
end

--- Redraw the border label. A mode with more than one entry in `modes` is
--- switchable with <Tab>, and the label is the only thing that says which one
--- the keystroke is going to land in.
---@param st CaptureState
---@param mode CaptureMode
local function set_title(st, mode)
  st.conf.title = { { " " .. vim.trim(mode.title) .. " ", "FloatTitle" } }
  if vim.api.nvim_win_is_valid(st.win) then
    pcall(vim.api.nvim_win_set_config, st.win, st.conf)
  end
end

--- Close the float, if one is open, and let the window underneath have focus.
local function close_float()
  local st = state
  state = nil
  if not st then
    return
  end
  if st.win and vim.api.nvim_win_is_valid(st.win) then
    pcall(vim.api.nvim_win_close, st.win, true)
  end
  if st.buf and vim.api.nvim_buf_is_valid(st.buf) then
    pcall(vim.api.nvim_buf_delete, st.buf, { force = true })
  end
  -- Insert mode is not per-window: closing a float that was typing does not
  -- clear it, so the note underneath would start swallowing keystrokes. Only
  -- leave insert when the capture did not start from insert itself (which it
  -- can, via the RPC entry point).
  if not st.insert and vim.fn.mode():match("^[iR]") then
    vim.cmd("stopinsert")
  end
end

--- Save the float's contents and close it. Cancels on blank input.
---@param st CaptureState
local function commit_float(st)
  local text = table.concat(vim.api.nvim_buf_get_lines(st.buf, 0, -1, false), "\n")
  local mode = current_mode(st)
  local oneshot = st.oneshot
  local target = type(st.path) == "function" and st.path() or st.path
  close_float()

  if text:match("%S") then
    local path, err = M.append(target, mode.heading, mode.bullet(text), mode.place)
    if path then
      vim.notify(mode.label .. " → " .. vim.fn.fnamemodify(path, ":t"), vim.log.levels.INFO, { title = mode.name })
    else
      vim.notify(mode.label .. " NOT saved: " .. tostring(err), vim.log.levels.ERROR, { title = mode.name })
    end
  end

  -- One-shot mode is the system-wide entry point: nvim was started purely to
  -- show this float, so there is nothing to return to.
  if oneshot then
    vim.schedule(function()
      vim.cmd("qa!")
    end)
  end
end

--- Grow the float so a pasted paragraph is visible, up to MAX_FLOAT_HEIGHT.
---@param st CaptureState
local function resize_float(st)
  if not vim.api.nvim_win_is_valid(st.win) then
    return
  end
  local height = math.max(1, math.min(MAX_FLOAT_HEIGHT, vim.api.nvim_buf_line_count(st.buf)))
  if st.conf.height ~= height then
    st.conf.height = height
    pcall(vim.api.nvim_win_set_config, st.win, st.conf)
  end
end

--- Open the capture float. `<CR>` saves, `<Tab>` switches between `modes` when
--- there is more than one, and `<Esc>` never loses an entry in one stroke: with
--- text typed, the first `<Esc>` (insert mode) only leaves insert, and a second
--- one (normal mode) asks before discarding. An empty float cancels at once.
---@param opts { modes: CaptureMode[], mode: string|?, oneshot: boolean|?, path: string|? }|nil
function M.capture(opts)
  opts = opts or {}
  local modes = opts.modes
  if type(modes) ~= "table" or #modes == 0 then
    return
  end

  local start = 1
  if type(opts.mode) == "string" then
    for i, mode in ipairs(modes) do
      if mode.name == opts.mode then
        start = i
        break
      end
    end
  end

  if state then
    if vim.api.nvim_win_is_valid(state.win) then
      vim.api.nvim_set_current_win(state.win)
      vim.cmd("startinsert")
      return
    end
    state = nil
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false

  local width = math.max(30, math.min(72, vim.o.columns - 24))
  -- Remembered so closing the float can put the mode back: the capture forces
  -- insert mode, and insert mode is global state, not a property of the window
  -- that goes away with the float.
  local entered_insert = vim.fn.mode():match("^[iR]") ~= nil

  local conf = {
    relative = "editor",
    row = math.max(1, math.floor(vim.o.lines / 3) - 1),
    col = math.max(0, math.floor((vim.o.columns - width) / 2)),
    width = width,
    height = 1,
    style = "minimal",
    border = "rounded",
    -- The prompt lives in the border rather than as virtual text inside the
    -- line: virtual text would sit under the cursor's column arithmetic and
    -- shift the caret, this cannot.
    title = { { " " .. vim.trim(modes[start].title) .. " ", "FloatTitle" } },
    title_pos = "left",
    noautocmd = true,
    zindex = 60,
  }

  local st = {
    win = vim.api.nvim_open_win(buf, true, conf),
    buf = buf,
    conf = conf,
    modes = modes,
    mode = start,
    oneshot = opts.oneshot == true,
    insert = entered_insert,
    path = opts.path,
  }
  state = st

  -- style="minimal" clears numbers/signcolumn/cursorline but not a globally set
  -- winbar, and LazyVim sets one for navic's breadcrumbs.
  vim.wo[st.win].winbar = ""
  vim.wo[st.win].statusline = ""
  vim.wo[st.win].wrap = true

  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, nowait = true, silent = true, desc = desc })
  end

  local function cancel()
    local oneshot = st.oneshot
    close_float()
    if oneshot then
      vim.schedule(function()
        vim.cmd("qa!")
      end)
    end
  end

  local function has_text()
    return table.concat(vim.api.nvim_buf_get_lines(st.buf, 0, -1, false), "\n"):match("%S") ~= nil
  end

  map({ "i", "n" }, "<CR>", function()
    commit_float(st)
  end, "Save entry")
  map({ "i", "n" }, "<Esc>", function()
    if not has_text() then
      cancel()
      return
    end
    if vim.fn.mode():match("^[iR]") then
      -- A stray <Esc> while typing means "leave insert", not "throw this away".
      vim.cmd("stopinsert")
      return
    end
    -- Already in normal mode: discarding typed text needs a deliberate yes.
    -- Cancelling the prompt (or <Esc> in it) keeps the float open.
    if vim.fn.confirm("Discard " .. current_mode(st).label .. "?", "&Discard\n&Keep editing", 2) == 1 then
      cancel()
    end
  end, "Leave insert / cancel")
  map({ "i", "n" }, "<C-c>", cancel, "Cancel")

  if #modes > 1 then
    map({ "i", "n" }, "<Tab>", function()
      local next = st.mode % #st.modes + 1
      set_title(st, st.modes[next])
      st.mode = next
    end, "Switch what the entry is")
  end

  local group = vim.api.nvim_create_augroup("NoteCaptureFloat", { clear = true })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = group,
    buffer = buf,
    callback = function()
      resize_float(st)
    end,
  })
  -- The float is the whole point of one-shot mode: if it is dismissed some
  -- other way (a remote :q, a signal) the placeholder nvim should not linger.
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    pattern = tostring(st.win),
    once = true,
    callback = function()
      -- Only a close this module did not initiate lands here: close_float()
      -- clears `state` before closing the window.
      if state == st then
        state = nil
        if st.oneshot then
          vim.schedule(function()
            vim.cmd("qa!")
          end)
        end
      end
    end,
  })

  vim.cmd("startinsert")
end

--- Start the RPC server that system-wide triggers connect to.
---
--- A socket cannot be conjured on the other end: `nvim --server` needs an
--- address, so every instance that wants to be reachable has to publish one.
--- `serverstart()` with no argument generates `$XDG_RUNTIME_DIR/nvim.<pid>.<n>`,
--- which is how nvim-daily-note finds it again.
---@return string|nil address
function M.ensure_server()
  if #vim.fn.serverlist() > 0 then
    return vim.v.servername
  end
  local ok, addr = pcall(vim.fn.serverstart)
  if not ok or type(addr) ~= "string" or addr == "" then
    vim.schedule(function()
      vim.notify(
        "note capture: could not start RPC server; the system-wide hotkey will not reach this nvim",
        vim.log.levels.WARN
      )
    end)
    return nil
  end
  return addr
end

return M
