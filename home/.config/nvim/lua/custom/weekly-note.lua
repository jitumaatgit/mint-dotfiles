local M = {}

M.config = {
  include_inbox = true,
}

local function vault_path()
  local ok, client = pcall(require("obsidian").get_client)
  if ok and client.dir then
    return tostring(client.dir)
  end
  return vim.fn.expand("~/notes")
end
local function daily_notes_path()
  return vault_path() .. "/docs/30-dailynotes"
end
local function weekly_notes_path()
  return daily_notes_path() .. "/weeklynotes"
end

local JD_UNIX_EPOCH = 2440588
local SECONDS_PER_DAY = 86400

local function julian_day(y, m, d)
local a = math.floor((14 - m) / 12)
local y_adj = y + 4800 - a
local m_adj = m + 12 * a - 3
return d + math.floor((153 * m_adj + 2) / 5) + 365 * y_adj + math.floor(y_adj / 4) - math.floor(y_adj / 100) + math.floor(y_adj / 400) - 32045
end

local function jd_to_unix(jd)
  return (jd - JD_UNIX_EPOCH) * SECONDS_PER_DAY + 43200
end

local function unix_to_jd(t)
  return math.floor(t / SECONDS_PER_DAY) + JD_UNIX_EPOCH
end

local function jd_to_date(jd)
local d = os.date("*t", jd_to_unix(jd))
return { year = d.year, month = d.month, day = d.day }
end

-- Thursday of the ISO week containing 4 January, i.e. of week 1 of `year`.
local function first_thursday_jd(year)
  local jan4 = julian_day(year, 1, 4)
  local jan4_weekday = (jan4 + 1) % 7
  return jan4 - (jan4_weekday + 6) % 7 + 3
end

-- ISO-8601 week of day `jd`: Monday-based, week 1 holds the first Thursday of
-- the year, so a year has 52 or 53 weeks, not always 52.
local function iso_week_of_jd(jd)
  local weekday = (jd + 1) % 7 -- 0 = Sunday
  local thursday = jd - (weekday + 6) % 7 + 3
  local year = jd_to_date(thursday).year
  return {
    year = year,
    week = math.floor((thursday - first_thursday_jd(year)) / 7) + 1,
  }
end

-- 28 December always falls in the last ISO week of its year.
local function iso_weeks_in_year(year)
  return iso_week_of_jd(julian_day(year, 12, 28)).week
end

-- The weekly note covers Sunday..Saturday, which straddles two ISO weeks: its
-- Sunday is the last day of the previous one. Label the note with the ISO week
-- of the window's Thursday (ISO's anchor day), i.e. the week its Monday..Saturday
-- fall in -- the week it wraps up. Anchoring on the Sunday instead left every
-- note one week behind the `date +%V` of the days it contains.
local function get_iso_week_data(date)
  local jd = julian_day(date.year, date.month, date.day)
  local weekday = (jd + 1) % 7
  local sunday = jd - weekday

  local iso = iso_week_of_jd(sunday + 4)
  iso.sunday_jd = sunday
  return iso
end

local function format_date(d)
	return string.format("%04d-%02d-%02d", d.year, d.month, d.day)
end

local function get_day_name(d)
local days = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
local t = os.time(d)
if not t then return "Unknown" end
return days[os.date("*t", t).wday]
end

local function get_week_dates(iso_data)
	local dates = {}
	for i = 0, 6 do
		local d = jd_to_date(iso_data.sunday_jd + i)
		table.insert(dates, {
			date = d,
			date_str = format_date(d),
			day_name = get_day_name(d),
		})
	end
	return dates
end

local function get_daily_note_path(d)
	local year = string.format("%04d", d.year)
	local month = string.format("%02d", d.month)
	return string.format("%s/%s/%s/%s.md", daily_notes_path(), year, month, format_date(d))
end

local function extract_section(content, section_name)
	local pattern = "## " .. section_name .. "\n(.-)\n## "
	local match = content:match(pattern)
	if not match then
		pattern = "## " .. section_name .. "\n(.*)$"
		match = content:match(pattern)
	end
	return match and match:gsub("^%s+", ""):gsub("%s+$", "") or nil
end

-- Daily notes spell this line `*Hours of Sleep:* 7` (current template) or
-- `**Hours of Sleep:** 7` (older notes, sometimes `_7_` or `7+`); a day left
-- unrecorded is empty or `?`.
local function extract_sleep(content)
	local raw = content:match("Hours of Sleep:%s*([^\n]*)")
	if not raw then
		return nil
	end
	local hours = raw:gsub("[*_]", ""):match("^%s*(%d+%.?%d*)")
	return hours and tonumber(hours) or nil
end

local function extract_energy_avg(content)
	local total = 0
	local count = 0
	for focus in content:gmatch("%*%*f(%d+%.?%d*)%*%*") do
		total = total + tonumber(focus)
		count = count + 1
	end
	if count > 0 then
		return total / count
	end
	return nil
end

local function extract_mood_avg(content)
	local total = 0
	local count = 0
	for mood in content:gmatch("%*%*m(%d+%.?%d*)%*%*") do
		total = total + tonumber(mood)
		count = count + 1
	end
	if count > 0 then
		return total / count
	end
	return nil
end

local function read_daily_note(path)
	local file = io.open(path, "r")
	if not file then return nil end
	local content = file:read("*a")
	file:close()
	return content
end

local function ensure_dir(path)
  vim.fn.mkdir(path, "p")
end

local function calculate_week_stats(week_dates)
	local total_sleep = 0
	local sleep_count = 0
	local total_energy = 0
	local energy_count = 0
	local total_mood = 0
	local mood_count = 0

	for _, d in ipairs(week_dates) do
		local path = get_daily_note_path(d.date)
		local content = read_daily_note(path)
		if content then
			local sleep = extract_sleep(content)
			if sleep then
				total_sleep = total_sleep + sleep
				sleep_count = sleep_count + 1
			end
			local energy = extract_energy_avg(content)
			if energy then
				total_energy = total_energy + energy
				energy_count = energy_count + 1
			end
			local mood = extract_mood_avg(content)
			if mood then
				total_mood = total_mood + mood
				mood_count = mood_count + 1
			end
		end
	end

	local sleep_avg = sleep_count > 0 and (total_sleep / sleep_count) or nil
	local energy_avg = energy_count > 0 and (total_energy / energy_count) or nil
	local mood_avg = mood_count > 0 and (total_mood / mood_count) or nil

	return sleep_avg, energy_avg, mood_avg
end

-- Calculate adjacent week (direction: -1 for prev, +1 for next)
local function get_adjacent_week(iso_data, direction)
  local new_week = iso_data.week + direction
  local new_year = iso_data.year

  if new_week < 1 then
    new_year = new_year - 1
    new_week = iso_weeks_in_year(new_year)
  elseif new_week > iso_weeks_in_year(new_year) then
    new_year = new_year + 1
    new_week = 1
  end

  return { year = new_year, week = new_week }
end

local function generate_week_navigation(iso_data)
  local prev_week = get_adjacent_week(iso_data, -1)
  local next_week = get_adjacent_week(iso_data, 1)

  local prev_filename = string.format("%04d-W%02d", prev_week.year, prev_week.week)
  local next_filename = string.format("%04d-W%02d", next_week.year, next_week.week)

  local prev_link = string.format("← [[%s|Week %02d]]", prev_filename, prev_week.week)
  local next_link = string.format("[[%s|Week %02d]] →", next_filename, next_week.week)
  local current = string.format("**Week %d**", iso_data.week)

  return string.format("%s · %s · %s", prev_link, current, next_link)
end

local function get_goals_from_dump()
  local path = vault_path() .. "/docs/goal-dump.md"
  local file = io.open(path, "r")
  if not file then return {} end
  local content = file:read("*a")
  file:close()

  local goals = {}
  local in_goals = false
  for line in content:gmatch("([^\n]+)") do
    if line:match("^## ") then
      in_goals = line == "## Goals"
    elseif in_goals then
      local goal = line:match("^### Goal:%s*(.-)%s*$")
      if goal and goal ~= "" then
        table.insert(goals, goal)
      end
    end
  end
  return goals
end

local function get_unfinished_tasks_from_last_week(iso_data, goals)
  local valid_goals = {}
  for _, goal in ipairs(goals) do
    valid_goals[goal] = true
  end

  local prev = get_adjacent_week(iso_data, -1)
  local path = string.format("%s/%04d/%04d-W%02d.md", weekly_notes_path(), prev.year, prev.year, prev.week)
  local file = io.open(path, "r")
  if not file then return {} end
  local content = file:read("*a")
  file:close()

  local planned = content:match("## Planned Tasks\n(.-)\n## ")
  if not planned then
    planned = content:match("## Planned Tasks\n(.*)$")
  end
  if not planned then return {} end

  local tasks_by_goal = {}
  local current_goal
  local lines = {}
  for line in (planned .. "\n"):gmatch("([^\n]*)\n") do
    local goal = line:match("^### Goal:%s*(.-)%s*$")
    if goal then
      current_goal = valid_goals[goal] and goal or nil
      lines = {}
    elseif current_goal and line:match("^%s*%-%s*%[%s*%]%s*") then
      if not tasks_by_goal[current_goal] then
        tasks_by_goal[current_goal] = {}
      end
      lines = tasks_by_goal[current_goal]
      table.insert(lines, { line })
    elseif current_goal and #lines > 0 then
      local group = lines[#lines]
      local indent = line:match("^(%s*)")
      local previous_indent = group[1]:match("^(%s*)")
      if line == "" or #indent > #previous_indent then
        table.insert(group, line)
      else
        lines = {}
      end
    else
      lines = {}
    end
  end

  return tasks_by_goal
end

local function get_inbox_notes(week_dates)
  local this_week = {}
  local older = {}
  local start_time = os.time(week_dates[1].date)
  local end_time = os.time()
  local EXCLUDED_ROOT_NOTES = { ["agents-windows"] = true, ["README"] = true }

  local glob_result = vim.fn.glob(vault_path() .. "/*.md", false, true)
  for _, filepath in ipairs(glob_result) do
    local stat = vim.loop.fs_stat(filepath)
    if stat then
      local ctime = stat.ctime.sec
      local name = vim.fn.fnamemodify(filepath, ":t:r")
      if EXCLUDED_ROOT_NOTES[name] then
        -- skip permanent root reference files
      elseif ctime >= start_time and ctime <= end_time then
        table.insert(this_week, name)
      elseif ctime < start_time then
        table.insert(older, { name = name, ctime = ctime })
      end
    end
  end

  table.sort(this_week)
  table.sort(older, function(a, b) return a.ctime < b.ctime end)

  local inbox_notes = {}
  local seen = {}
  for _, name in ipairs(this_week) do
    table.insert(inbox_notes, name)
    seen[name] = true
  end
  for i = 1, math.min(5, #older) do
    if not seen[older[i].name] then
      table.insert(inbox_notes, older[i].name)
    end
  end

  table.sort(inbox_notes)
  return inbox_notes
end

local function cache_daily_notes(week_dates)
  local cache = {}
  for _, d in ipairs(week_dates) do
    cache[d.date_str] = read_daily_note(get_daily_note_path(d.date))
  end
  return cache
end

-- Split a digest section into ordered { goal = <name|nil>, lines = {...} }
-- buckets, where `### Goal:` sub-headings start a new bucket.
local function split_goal_buckets(section)
  local buckets = {}
  local current = { goal = nil, lines = {} }
  for line in (section .. "\n"):gmatch("([^\n]*)\n") do
    local goal = line:match("^### Goal:%s*(.-)%s*$")
    if goal then
      table.insert(buckets, current)
      current = { goal = goal, lines = {} }
    else
      table.insert(current.lines, line)
    end
  end
  table.insert(buckets, current)
  return buckets
end

-- `group_by_goal` collects bullets across the week under `### <goal>` headings.
-- It only applies when at least one daily note uses the `### Goal:` convention;
-- otherwise the original per-day rendering is preserved.
local function add_section_digest(lines, cache, week_dates, section_name, group_by_goal)
  if group_by_goal then
    local order = {}
    local groups = {}
    local any_goal = false
    for _, d in ipairs(week_dates) do
      local content = cache[d.date_str]
      if content then
        local section = extract_section(content, section_name)
        if section and section ~= "" then
          for _, bucket in ipairs(split_goal_buckets(section)) do
            if bucket.goal then any_goal = true end
            local body = table.concat(bucket.lines, "\n"):gsub("^%s+", ""):gsub("%s+$", "")
            if body ~= "" then
              local key = bucket.goal or "(ungrouped)"
              if not groups[key] then
                groups[key] = {}
                table.insert(order, key)
              end
              table.insert(groups[key], body)
            end
          end
        end
      end
    end
    if any_goal then
      for _, key in ipairs(order) do
        table.insert(lines, string.format("### %s", key))
        for _, body in ipairs(groups[key]) do
          table.insert(lines, body)
        end
        table.insert(lines, "")
      end
      return
    end
  end

  for _, d in ipairs(week_dates) do
    local content = cache[d.date_str]
    if content then
      local section = extract_section(content, section_name)
      if section and section ~= "" then
        table.insert(lines, string.format("### %s (%s)", d.day_name, d.date_str))
        table.insert(lines, section)
        table.insert(lines, "")
      end
    end
  end
end

-- Body of heading `name` at `level`, up to the next heading of the same or
-- higher level (<= `level` hashes).
local function extract_subsection(content, name, level)
  local target = string.rep("#", level) .. " " .. name
  local lines = {}
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    table.insert(lines, line)
  end
  local start
  for i, line in ipairs(lines) do
    if line == target then
      start = i
      break
    end
  end
  if not start then return nil end
  local out = {}
  for i = start + 1, #lines do
    local hlevel = #(lines[i]:match("^(#+)%s") or "")
    if hlevel > 0 and hlevel <= level then break end
    table.insert(out, lines[i])
  end
  return table.concat(out, "\n")
end

-- Unchecked tasks from each day's `### To-Do` -> `#### Tasks` subsection.
-- The recurring Must Do / Startup / throughout day / turndown blocks live
-- under `### Daily`, so they are excluded by construction.
local function collect_incomplete_tasks(daily_cache, week_dates)
  local groups = {}
  for _, d in ipairs(week_dates) do
    local content = daily_cache[d.date_str]
    if content then
      local todo = extract_subsection(content, "To-Do", 3)
      local tasks = todo and extract_subsection(todo, "Tasks", 4)
      if tasks then
        local items = {}
        for line in tasks:gmatch("([^\n]+)") do
          if line:match("^%s*%-%s*%[%s*%]%s*") then
            table.insert(items, line)
          end
        end
        if #items > 0 then
          table.insert(groups, { day = d, items = items })
        end
      end
    end
  end
  return groups
end

-- Every weekly note carries one task telling the reader to build the coming
-- week's daily notes, so the week's tasks can be placed ahead of time. The
-- label is also the detector: an item already ticked off means the work is
-- done, not that a second copy is due.
local DAILY_NOTES_TASK = "- [ ] create daily notes for the next 7 days so the week's tasks can be placed ahead of time"
local DAILY_NOTES_TASK_PATTERN = "^%s*[-*+] %[[ x]%]%s+create daily notes for the next 7 days"

-- Heading line index and the index of the next H2 (or #lines + 1) for
-- `## name`, or nil when the note has no such section.
local function find_section(lines, name)
  local heading = "## " .. name
  for i, l in ipairs(lines) do
    if l == heading then
      local stop = #lines + 1
      for j = i + 1, #lines do
        if lines[j]:match("^## ") then
          stop = j
          break
        end
      end
      return i, stop
    end
  end
  return nil
end

-- Insert `line` under `## name`: after the section's last checkbox with
-- `after_tasks` (a plain list), otherwise right after the heading's intro line
-- so it never lands inside someone else's subsection.
local function insert_in_section(lines, name, line, after_tasks)
  local start, stop = find_section(lines, name)
  if not start then
    return false
  end
  local anchor = start
  if after_tasks then
    for i = start + 1, stop - 1 do
      if lines[i]:match("^%s*[-*+] %[") then
        anchor = i
      end
    end
  end
  if anchor == start then
    for i = start + 1, stop - 1 do
      if lines[i] == "" then
        anchor = i
        break
      end
    end
  end
  table.insert(lines, anchor + 1, line)
  return true
end

-- Add the task unless the note already has it, checked or not. Safe to run on
-- every open: it is a no-op once the item exists.
function M.ensure_daily_notes_task(content)
  local lines = vim.split(content, "\n", { plain = true })
  for _, line in ipairs(lines) do
    if line:lower():match(DAILY_NOTES_TASK_PATTERN) then
      return content
    end
  end
  -- Older notes still call this section Startup; essential notes have neither
  -- it nor Workflow, so Planned Tasks is their workflow list.
  if not (insert_in_section(lines, "Workflow", DAILY_NOTES_TASK, true)
        or insert_in_section(lines, "Startup", DAILY_NOTES_TASK, true)
        or insert_in_section(lines, "Planned Tasks", DAILY_NOTES_TASK, false)) then
    return content
  end
  return table.concat(lines, "\n")
end

local function generate_weekly_note_content(iso_data, week_dates, mode)
  local lines = {}
  local essential = mode == "essential"
  local sleep_avg, energy_avg, mood_avg = calculate_week_stats(week_dates)
  local inbox_notes = M.config.include_inbox and get_inbox_notes(week_dates) or {}
  local daily_cache = cache_daily_notes(week_dates)

  table.insert(lines, "---")
  table.insert(lines, string.format('id: "%d-W%02d"', iso_data.year, iso_data.week))
  table.insert(lines, "aliases: []")
  table.insert(lines, "tags: []")
  table.insert(lines, "---")
  table.insert(lines, "")
  table.insert(lines, generate_week_navigation(iso_data))
  table.insert(lines, "")
  table.insert(lines, string.format("# Weekly Note Week %d", iso_data.week))
	table.insert(lines, "")
  table.insert(lines, "> [!NOTE] Snapshot — add tasks to daily notes, not here.")
  table.insert(lines, "")

  if not essential then
    table.insert(lines, "## Health dashboard")
    table.insert(lines, "")
    table.insert(lines, string.format("Week of %d-W%02d", iso_data.year, iso_data.week))
    if sleep_avg then
      table.insert(lines, string.format("- Sleep avg: %.1f/7 hours", sleep_avg))
    else
      table.insert(lines, "- Sleep avg: _/7 hours")
    end
    table.insert(lines, "- Top 3 completion: _/7 days")
    table.insert(lines, "- Housing applications: _")
    if mood_avg then
      table.insert(lines, string.format("- Mood avg: %.1f/5", mood_avg))
    else
      table.insert(lines, "- Mood avg: _/5")
    end
    if energy_avg then
      table.insert(lines, string.format("- Energy avg: %.1f/10", energy_avg))
    else
      table.insert(lines, "- Energy avg: _/10")
    end
    table.insert(lines, "- Health issues: [Y/N]")
    table.insert(lines, "- Week rating: _/10")
    table.insert(lines, "")

    table.insert(lines, "---")
    table.insert(lines, "## Workflow")
    table.insert(lines, "")
    table.insert(lines, "- [ ] review [[workflow-for-weekly-note]]")
    table.insert(lines, "- [ ] move files to appropriate PARA folders.")
    table.insert(lines, "- [ ] clear email inbox")
    table.insert(lines, "- [ ] look ahead and behind 1 week on calendar, edit as needed")
    table.insert(lines, "- [ ] go through this weeks daily notes.")
    table.insert(lines, "- [ ] Set Goals")
    table.insert(lines, "- [ ] Move Items from backlog into todo that will help accomplish goals")
    table.insert(lines, "- [ ] add time sensitive tasks to calendar")
    table.insert(lines, "- [ ] confirm the urgent & important list is honest")
    table.insert(lines, "")
  end

  table.insert(lines, "---")
  table.insert(lines, "## Week at a Glance")
  table.insert(lines, "")

  for _, d in ipairs(week_dates) do
    local link_path = string.format("docs/30-dailynotes/%04d/%02d/%s", d.date.year, d.date.month, d.date_str)
    local link_text = string.format("- [[%s|%s %s]]", link_path, d.day_name, d.date_str)
    table.insert(lines, link_text)
  end
  table.insert(lines, "")

  if not essential and M.config.include_inbox then
    table.insert(lines, "---")
    table.insert(lines, "## Inbox")
    table.insert(lines, "")
    table.insert(lines, "Notes created this week that need to be PARA filed:")
    table.insert(lines, "")
    if #inbox_notes > 0 then
      for _, note in ipairs(inbox_notes) do
        table.insert(lines, string.format("- [[%s]]", note))
      end
    else
      table.insert(lines, "- (none)")
    end
    table.insert(lines, "")
  end

  if not essential then
    table.insert(lines, "---")
    table.insert(lines, "## Tangent Parking Lot")
    table.insert(lines, "")
    add_section_digest(lines, daily_cache, week_dates, "Tangent Parking Lot", true)

    table.insert(lines, "---")
    table.insert(lines, "## Summary Digest")
    table.insert(lines, "")
    add_section_digest(lines, daily_cache, week_dates, "Summary")
  end
  table.insert(lines, "---")
  table.insert(lines, "## Incomplete Tasks")
  table.insert(lines, "")
  local incomplete = collect_incomplete_tasks(daily_cache, week_dates)
  if #incomplete == 0 then
    table.insert(lines, "- (none)")
  else
    for _, g in ipairs(incomplete) do
      table.insert(lines, string.format("### %s (%s)", g.day.day_name, g.day.date_str))
      for _, item in ipairs(g.items) do
        table.insert(lines, item)
      end
      table.insert(lines, "")
    end
  end

  if not essential then
    table.insert(lines, "---")
    table.insert(lines, "## End Of Week Review")
    table.insert(lines, "- What did I get done this week versus what I planned to get done?")
    table.insert(lines, "- What unexpectedly arose this week that blocked my productivity?")
    table.insert(lines, "- What worked well?")
    table.insert(lines, "- Where did I get stuck?")
    table.insert(lines, "- What did I learn?")
    table.insert(lines, "- Am I showing up for the key people in my life (spouses, boss, close friends, close family)?")
    table.insert(lines, "- When did I feel most energized?")
    table.insert(lines, "")
  end

  table.insert(lines, "---")
  table.insert(lines, "## Planned Tasks")
  table.insert(lines, "Actions that will ensure I make progress on my goals")
  table.insert(lines, "")
  local goals = get_goals_from_dump()
  local carried_tasks = get_unfinished_tasks_from_last_week(iso_data, goals)
  if #goals == 0 then
    table.insert(lines, "- (goal dump missing or empty — see [[goal-dump]])")
  end
  for _, goal in ipairs(goals) do
    table.insert(lines, string.format("### Goal: %s", goal))
    local tasks = carried_tasks[goal]
    if tasks then
      for _, group in ipairs(tasks) do
        for _, task_line in ipairs(group) do
          if task_line ~= "" then
            table.insert(lines, task_line)
          end
        end
      end
    end
    table.insert(lines, "")
  end

	return table.concat(lines, "\n")
end

local WEEKLY_NOTE_PATTERN = "^%d%d%d%d%-W%d%d$"

function M.follow_weekly_link()
  local ok, util = pcall(require, "obsidian.util")
  if not ok then
    return false
  end

  local location, _, link_type = util.parse_cursor_link()
  if not location then
    return false
  end

  local is_wiki_link = false
  if type(link_type) == "table" then
    is_wiki_link = link_type.value == "Wiki" or link_type.value == "WikiWithAlias"
  elseif type(link_type) == "string" then
    is_wiki_link = link_type == "Wiki" or link_type == "WikiWithAlias"
  end

  if is_wiki_link and location:match(WEEKLY_NOTE_PATTERN) then
    local year, week = location:match("^(%d%d%d%d)%-W(%d%d)$")
    if year and week then
      M.create_weekly_note({ week = tonumber(week), year = tonumber(year) })
      return true
    end
  end

  return false
end

local function get_iso_data_from_week(year, week)
  local thursday = first_thursday_jd(year) + (week - 1) * 7
  return {
    year = year,
    week = week,
    sunday_jd = thursday - 4,
  }
end

-- Which window shows `path`, matched on the full buffer name so a pattern
-- never picks the wrong note.
local function window_showing(path)
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)) == path then
      return win
    end
  end
  return nil
end

-- Window already showing `path`, otherwise a new one opened from the current
-- window with `cmd`. Re-opening a weekly note must not stack duplicates.
local function show_beside(path, cmd)
  local win = window_showing(path)
  if win then
    return win
  end
  vim.cmd(cmd .. " " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_win()
end

-- The weekly note is a snapshot of the two live lists it digests, so opening it
-- puts them beside it: goal-dump.md in a right-hand column with
-- task-and-tangent-dump.md directly below it. They are vault notes, not sections
-- of the weekly note, which is why they need windows of their own. The note
-- keeps the window it was opened in and gets the focus back.
local function apply_weekly_layout()
  local note_win = vim.api.nvim_get_current_win()
  local goal = vault_path() .. "/docs/goal-dump.md"
  local dump = vault_path() .. "/docs/task-and-tangent-dump.md"
  local goal_win
  if vim.loop.fs_stat(goal) then
    goal_win = show_beside(goal, "rightbelow vsplit")
  end
  if vim.loop.fs_stat(dump) then
    vim.api.nvim_set_current_win(goal_win or note_win)
    show_beside(dump, "belowright split")
  end
  vim.api.nvim_set_current_win(note_win)
end

function M.create_weekly_note(opts)
	local today = os.date("*t")
	local iso_data = get_iso_week_data(today)

  if opts and opts.week and opts.year then
    iso_data = get_iso_data_from_week(tonumber(opts.year), tonumber(opts.week))
  end

	local year_dir = string.format("%s/%04d", weekly_notes_path(), iso_data.year)
	ensure_dir(year_dir)

	local filename = string.format("%04d-W%02d.md", iso_data.year, iso_data.week)
	local filepath = string.format("%s/%s", year_dir, filename)

	local file = io.open(filepath, "r")
	if file then
    local existing = file:read("*a")
    -- Retrofit the setup task into notes written before it existed. An open
    -- buffer with unsaved edits wins: writing the file now would be undone by
    -- its next save, so leave the disk alone and let the next open add it.
    local buf = vim.fn.bufnr(filepath)
    local dirty = buf ~= -1 and vim.api.nvim_get_option_value("modified", { buf = buf })
    if not dirty then
      local updated = M.ensure_daily_notes_task(existing)
      if updated ~= existing then
        local out = io.open(filepath, "w")
        if out then
          out:write(updated)
          out:close()
        end
      end
    end
		file:close()
		vim.cmd("edit " .. filepath)
		apply_weekly_layout()
		return
	end

	local week_dates = get_week_dates(iso_data)
  local content = M.ensure_daily_notes_task(generate_weekly_note_content(iso_data, week_dates, opts and opts.mode))

	file = io.open(filepath, "w")
	if file then
		file:write(content)
		file:close()
		vim.cmd("edit " .. filepath)
		apply_weekly_layout()
	else
		vim.notify("Failed to create weekly note", vim.log.levels.ERROR)
	end
end

function M.create_weekly_note_for_date(date_str, opts)
	local year, month, day = date_str:match("(%d+)%-(%d+)%-(%d+)")
	if not year then
		vim.notify("Invalid date format. Use YYYY-MM-DD", vim.log.levels.ERROR)
		return
	end

	local date = {
		year = tonumber(year),
		month = tonumber(month),
		day = tonumber(day),
	}

	local iso_data = get_iso_week_data(date)
	M.create_weekly_note({ week = iso_data.week, year = iso_data.year, mode = opts and opts.mode })
end

local function get_current_week_context()
  local bufname = vim.api.nvim_buf_get_name(0)
  local year, week = bufname:match("(%d%d%d%d)%-W(%d%d)%.md$")
  if year and week then
    return { year = tonumber(year), week = tonumber(week) }
  end
  return nil
end

vim.api.nvim_create_user_command("ObsidianWeekly", function(args)
  if args.args and args.args ~= "" then
    M.create_weekly_note_for_date(args.args)
  else
    M.create_weekly_note()
  end
end, { nargs = "?", desc = "Create or open weekly note" })

vim.api.nvim_create_user_command("ObsidianWeeklyEssential", function(args)
  if args.args and args.args ~= "" then
    M.create_weekly_note_for_date(args.args, { mode = "essential" })
  else
    M.create_weekly_note({ mode = "essential" })
  end
end, { nargs = "?", desc = "Create or open the essential (fast) weekly note" })

vim.api.nvim_create_user_command("ObsidianWeeklyPrev", function()
  local context = get_current_week_context()
  local iso_data
  if context then
    iso_data = context
  else
    iso_data = get_iso_week_data(os.date("*t"))
  end
  local prev = get_adjacent_week(iso_data, -1)
  M.create_weekly_note({ week = prev.week, year = prev.year })
end, { desc = "Open previous weekly note" })

vim.api.nvim_create_user_command("ObsidianWeeklyNext", function()
  local context = get_current_week_context()
  local iso_data
  if context then
    iso_data = context
  else
    iso_data = get_iso_week_data(os.date("*t"))
  end
  local next = get_adjacent_week(iso_data, 1)
  M.create_weekly_note({ week = next.week, year = next.year })
end, { desc = "Open next weekly note" })

return M
