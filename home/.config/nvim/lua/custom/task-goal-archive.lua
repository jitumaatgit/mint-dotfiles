-- Goal context for archived tasks.
--
-- checkmate moves a completed task into `## Archived`, which drops the headings
-- it sat under: a task filed under a `Goal:` heading then loses all trace of
-- the goal it served. These helpers compute, before the move, a per-line
-- rewrite carrying that goal as a TODO.txt-style marker so an archive can be
-- counted per goal.
--
-- Format: `@goal(<name>)`, where <name> is the text after the nearest
-- enclosing `Goal:` heading, with whitespace runs collapsed to a single space.
-- `%`, `(` and `)` are percent-encoded (`%25`, `%28`, `%29`) so the marker is
-- unambiguous and checkmate's balanced-paren metadata scan still works.
--
-- A marker already on the line is replaced in place (never appended twice),
-- duplicates are dropped, and every other tag (`@done`, `@project`, ...) is
-- left byte-identical. A trailing `\r` from a CRLF buffer is never part of the
-- rewrite range, so line endings are preserved.
--
-- Pure Lua (no `vim.*`): the caller owns the buffer and applies the edits.

local M = {}

-- A marker never contains `)` inside the name: `)` is percent-encoded above.
local MARKER = "@goal%([^)]*%)"

local function headings(lines)
  local out, fenced = {}, false
  for i, line in ipairs(lines) do
    if line:find("^%s*```") or line:find("^%s*~~~") then
      fenced = not fenced
    elseif not fenced then
      local indent, hashes, title = line:match("^(%s*)(#+)%s+(.-)%s*$")
      if hashes and #indent <= 3 then
        out[#out + 1] = { row = i - 1, level = #hashes, title = title }
      end
    end
  end
  return out
end

local function archive_bounds(hs, line_count)
  for i, h in ipairs(hs) do
    if h.level == 2 and h.title == "Archived" then
      for j = i + 1, #hs do
        if hs[j].level <= 2 then
          return h.row, hs[j].row - 1
        end
      end
      return h.row, line_count - 1
    end
  end
  return nil, nil
end

-- Nearest enclosing `Goal:` heading above `row`, walking the ancestor chain.
local function goal_for(hs, row)
  local level = 7
  for i = #hs, 1, -1 do
    local h = hs[i]
    if h.row < row and h.level < level then
      level = h.level
      if h.title:match("^Goal%s*:") then
        return h.title
      end
    end
  end
end

-- `Goal: get dental under control` -> `get dental under control`
-- Empty names produce no marker: there is nothing to count.
local function goal_name(title)
  local name = title:match("^Goal%s*:%s*(.-)%s*$")
  if not name then
    return nil
  end
  name = name:gsub("%s+", " ")
  name = name:match("^%s*(.-)%s*$")
  if name == "" then
    return nil
  end
  return (name:gsub("%%", "%%25"):gsub("%(", "%%28"):gsub("%)", "%%29"))
end

-- Rewrite one line body (already stripped of any trailing `\r`) so it carries
-- exactly one `@goal(name)` marker. Returns nil when the line is already right.
local function annotate(body, name)
  local desired = "@goal(" .. name .. ")"
  local spans, init = {}, 1
  while true do
    local s, e = body:find(MARKER, init)
    if not s then
      break
    end
    spans[#spans + 1] = { s, e }
    init = e + 1
  end

  if #spans == 0 then
    return (body:gsub("%s+$", "")) .. " " .. desired
  end

  local out, pos = {}, 1
  for i, span in ipairs(spans) do
    local s, e = span[1], span[2]
    out[#out + 1] = body:sub(pos, s - 1)
    if i == 1 then
      out[#out + 1] = desired
    else
      -- drop the single byte that separated a duplicate marker from its
      -- predecessor, so removing the duplicate does not leave a double space
      local prev = out[#out]
      if prev:sub(-1):match("%s") then
        out[#out] = prev:sub(1, -2)
      end
    end
    pos = e + 1
  end
  out[#out + 1] = body:sub(pos)

  local rewritten = table.concat(out)
  return rewritten ~= body and rewritten or nil
end

--- @param lines string[] buffer lines, 1-indexed
--- @param archivable fun(row: integer): boolean 0-indexed row is a completed root todo
--- @return { row: integer, col: integer, end_col: integer, text: string }[]
function M.edits(lines, archivable)
  local hs = headings(lines)
  local arch_from, arch_to = archive_bounds(hs, #lines)
  local edits = {}
  for i, line in ipairs(lines) do
    local row = i - 1
    local in_archive = arch_from and row > arch_from and row <= arch_to
    if archivable(row) and not in_archive then
      local goal = goal_for(hs, row)
      local name = goal and goal_name(goal)
      if name then
        -- Columns are byte offsets within the line body; the `\r` of a CRLF
        -- line stays outside the range so it survives untouched.
        local body = line:match("^(.-)\r*$")
        local rewritten = annotate(body, name)
        if rewritten then
          edits[#edits + 1] = {
            row = row,
            col = 0,
            end_col = #body,
            text = rewritten,
          }
        end
      end
    end
  end
  return edits
end

return M
