# daily note — going to any date, going to today, and catching what lands in it

Three keystrokes around the daily note. Two take you to a note — any date you
type, or today straight away — and the third puts a task or a log line into
today's note while you are looking at something else.

The tangent capture (`docs/guide/tangent-capture.md`) is the sibling feature and
shares its whole write path. What this page adds is the *other* half of the day:
the note itself.

## Triggers

| Trigger | Where | What it does |
|---|---|---|
| `<Leader>nD` | inside nvim | prompt for a date, then open (or create) that date's daily note |
| `:DailyNoteFor [YYYY-MM-DD]` | inside nvim | open (or create) the given date's daily note; no argument prompts |
| `<Leader>nt` | inside nvim | go to today's note (`:ObsidianToday`) |
| `<Leader>d` | inside wezterm | go to today's note |
| `<Leader>D` | inside wezterm | float for a task or log entry |
| `<Super>d` | anywhere in the Cinnamon session | go to today's note |
| `<Super>a` | anywhere in the Cinnamon session | float for a task or log entry |
| `<Leader>nA` | inside nvim | float for a task or log entry |
| `:DailyNote` | inside nvim | go to today's note |
| `:DailyNoteCapture [task\|log]` | inside nvim | the same float, optionally starting in one mode |
| `nvim-daily-note [capture]` | any shell | what the system-wide hotkeys run |

`<CR>` saves and closes; `<C-c>` closes and changes nothing. `<Esc>` never
throws away a typed entry in one stroke: with text in the float the first
`<Esc>` only leaves insert mode, and a second one asks before discarding. An
empty float closes on a single `<Esc>`. `<Tab>` switches the float between task
and log, and the border says which one the next keystroke will be.

`nvim-daily-note`, `<Super>d` and `<Leader>d` go to today's note through
`:DailyNote` and `M.open()` — they are unchanged by `<Leader>nD` becoming the
date prompt. `<Leader>nA` still captures a task or log into today's note via
`M.capture()` (`:DailyNoteCapture`).

### Opening a daily note for any typed date

`<Leader>nD` (and `:DailyNoteFor` with no argument) opens `vim.ui.input` with the
prompt `Daily note date (YYYY-MM-DD): `. Type a date and press `<CR>`:

- **Accepted forms** — `YYYY-MM-DD` (`2026-12-25`), and also `/` separators or
  unpadded month/day (`2026/12/25`, `2026-12-5`).
- **Calendar-valid only** — impossible dates (`2026-02-30`, non-leap
  `2026-02-29`, month `13`, day `32`) are refused with an error notification and
  nothing is written to disk. `os.time`'s silent rollover to March is checked
  against a round-trip format.
- **Cancel or empty `<CR>`** — does nothing: no file, no window change, no
  notification.
- **PARA location** — `docs/30-dailynotes/YYYY/MM/YYYY-MM-DD.md`, resolved by
  obsidian.nvim's `daily_notes.folder` and `date_format` (loaded on demand when
  still lazy, so even from the dashboard the note gets obsidian.nvim's
  frontmatter `id`, `aliases` and `daily-notes` tag).
- **Template for *that* date** — `dailynote-template.md` Monday–Friday,
  `saturday-dailynote-template.md` on Saturdays,
  `sunday-dailynote-template.md` on Sundays. `apply_daily_template(ts)` is
  pointed at that day before `client:_daily(ts)` (never `client:today()`)
  creates the note, so `:DailyNoteFor 2026-11-28` never accidentally creates
  today's note or copies today's template.
- **Stamped for *that* date** — `# {DATE}{DayOfTheWeek}` becomes
  `# 2026-11-28 Saturday`, and every `@due({date} ...)` on a task line becomes
  that date (`@due(2026-11-28 21:30)`), never today's date.
- **Existing notes are never overwritten** — if the note is already open in a
  window in any tabpage, that window is focused; if loaded but hidden, its
  buffer goes in the current window; otherwise it opens with `:edit`.

`:DailyNoteFor 2026-12-25` skips the prompt and runs the same `M.open_for_date()`
directly, which is also the function a script or test calls with a date string.

## Going to today's note

`:DailyNote` (and `nvim-daily-note` through it) look for today's note rather
than assuming it needs opening:

1. **A window already showing it** — that window is focused. This is the whole
   requirement: `:edit` on an already-displayed note would leave the same buffer
   in two windows at once, and the second view would then diverge from the first
   on the next save. Any tabpage counts, because a note opened earlier today is
   usually still sitting in whatever tab you left it in.
2. **A loaded buffer in no window** — it is put in the current window.
3. **Nothing at all** — obsidian.nvim creates today's note, applying the vault's
   folder, frontmatter and template rules; nvim then opens it. This is the same
   path a capture uses, so a cold start cannot produce a note without a `## Log`.

The skeleton a new note is made from depends on the day: Monday to Friday
`dailynote-template.md`, Saturday `saturday-dailynote-template.md`, Sunday
`sunday-dailynote-template.md` (which leaves adderall out).
The choice is made where the note is created. `note-capture.lua`'s
`daily_template()` resolves it, is applied to obsidian.nvim's
`daily_notes.template` before `client:today()` runs, and is what the verbatim
fallback copies; `plugins/obsidian.lua` also redefines `:ObsidianToday` to
apply it, so `<leader>nt`, `<leader>ny` and `<leader>nu` select the template
of the day they open, not of today. `scripts/notes_made_today.py`, the vault's
other creator, makes the same choice.

Both templates begin with `# {DATE}{DayOfTheWeek}`. obsidian.nvim substitutes
only its own `{{token}}` form, so `note-capture.lua` fills that heading in as
`# 2026-11-30 Monday` right after the note is created — the same replacement
`scripts/notes_made_today.py` performs. The placeholder is matched on any
line, because obsidian writes the template body after the note's frontmatter;
opening an older daily note that still carries it heals the heading.

### Due times

A template task may carry a due datetime whose date comes from the note being
created:

```markdown
- [ ] take sleeping pill (21:30, 1 hr before bed) ⏫ @energy(low) @priority(high) @due({date} 21:30)
```

`{date}` (or `{DATE}`) must be the first thing inside `@due(...)`, and is
replaced with the note's own date — `2026-12-08 21:30` — never with the day the
note happens to be rendered. The date comes from the note's filename, so
`:ObsidianToday -1` and a Python-rebuilt past day are stamped with the date
they are for. The optional time is 24-hour `HH:MM`; a malformed value is kept
byte-identical with a warning rather than half-rendered into something
plausible.

A value *without* a time (`@due({date})`) names a day, not an instant, and both
readers resolve it to the **same** moment: 23:59 local, the end of that day.
`checkmate-due-notify` alerts there and `daily_task_brief.py` counts it overdue
there, so a date-only task cannot be overdue in one tool and pending in the
other. (Until 2026-12-08 the notifier read it as 00:00, a fifteen-hour window
of disagreement; the dedup state was migrated so the change did not re-alert
tasks already notified.) Templates still write an explicit time, so the common
case never depends on this rule.

Only task lines are rendered, and only when a note is created: the `## Log`
stats line (`- *{time}* *f{}* *m{}*`), prose that documents the tag, and
already-absolute dues are untouched, so a second render is a no-op.

**Overdue is a naive local wall-clock comparison, `due <= now`,** in both
readers: no UTC, no offsets, matching the filename and the `## Log` stamps.
Around a DST transition:

- **Fall back** — 01:00–01:59 happens twice. A due at 01:30 alerts at its
  first occurrence. Through the repeated hour the comparison is briefly false
  again (01:15 is "before" 01:30), and the second 01:30 is suppressed by the
  notifier's dedup state, not by the clock. The task still alerts exactly once
  (dedup is keyed on file, due and description).
- **Spring forward** — 02:00–02:59 does not exist. A due at 02:30 fires at the
  first real instant past it, 03:00: late, never early.

The state, not the comparison, is what makes alerting monotone. Anything that
shows "overdue" from the comparison alone — a picker, a statusline — will show
a fall-back task as not overdue for the repeated half hour; that is expected
of wall-clock semantics, not a bug.

`:ObsidianToday ±N` steps by calendar day, not by ±86400 seconds, because a
fall-back day is 25 hours long.

The tag is not this feature's invention: `checkmate-due-notify` alerts on it
(the systemd timer behind the ntfy notifications) and
`~/notes/scripts/daily_task_brief.py` counts those tasks as checkmate-owned.
`@due({date} ...)` exists only between template and note — a note still holding
a token is reported as an unexpanded template by both readers instead of being
counted as an undated task.

`nvim-daily-note` with no editor running starts one whose only job is the note,
and it stays open: unlike the capture float, there is nothing to return to.
With a shell it takes over the current terminal; otherwise it spawns a wezterm
window.

### What the hotkey does to your windows

Pressing `<Super>a` or `<Super>d` while an nvim is already running means the
note's window comes to the front and the float opens there — never a second
window. That is two separate lookups, because the editor and the window holding
it are found by different means:

1. **Inside nvim**, the window (in any tabpage) already showing the note is
   focused, and the float opens on it. A note left open in another split or tab
   is the note the hotkey means; a float that appears somewhere else looks like
   the hotkey did nothing, while the entry still lands silently.
2. **Outside nvim**, the terminal window holding that editor is raised. tmux
   panes are selected first, then the X window is activated; `wezterm cli
   activate-pane` cannot do this part, because it only acts inside the *focused*
   GUI window and leaves the X11 focus where it was.

A new window appears only when no editor can be reached at all, and it takes
focus on its own — that is the feedback. Every other outcome is reported with
a desktop notification, because a keybinding has no terminal to print to and a
capture that lands in a background window is indistinguishable from one that
never happened. The notification says which of the two happened, and a failure
says why.

Limitation worth knowing: the X window is found by its name, which wezterm sets
to the title of the tab it is showing. If two visible windows are titled the
same, the raise is skipped rather than guessed at, and the notification reports
what happened.

## Catching a task or a log entry

One float, two modes. `<Tab>` switches between them and the border label
follows:

```
╭─ Task > ─────────────────────────────────╮
│ call VOA back about 503-802-9101          │
╰───────────────────────────────────────────╯
```

Where the entry goes is not a choice in the UI — it is which mode the float is
in, and each mode has a fixed destination, so a keystroke never needs a
decision:

| Mode | Section | Shape |
|---|---|---|
| Task | `#### Tasks` (under `### To-Do`) | `- [ ] call VOA back about 503-802-9101` |
| Log | `## Log` | `- **17:29** read for an hour` |

The shapes are the vault's, not this feature's invention:

- A task is a **checkbox**, because that is what the rest of the tooling reads.
  checkmate archives `- [x]` items into `## Archived` (carrying the goal they
  were filed under), and `obsidian-task-filter.lua` greps `- [ ]`.
- A log line carries the **clock and not the date**. The section already sits
  under a dated note, and every existing entry reads `- **17:29** ...`. The
  timestamp is local time, for the reason the tangent capture gives: the
  filename and every neighbouring `## Log` stamp are local, and a UTC stamp
  would date an evening line to the next day.

`nvim-daily-note capture task` and `nvim-daily-note capture log` open the float
already in that mode, for a shell binding or a script that knows which it wants.
Bare `task` or `log` is shorthand for the same.

## Where the rules live

A task does not go under `#### Tasks` by accident. The section is found by its
exact heading text and the search stops at the next heading of the same or a
higher level, so `#### Tasks` runs to the `## Notepad` that follows it and not
into the section above. A **task lands directly under the heading** — newest
first, so the section reads in reverse chronological order — because the
section can carry `##### Goal: <name>` subsections and an end-of-section append
would file the new task under the last goal. A **log entry lands after the
last non-blank line** of its section, so a trailing `### Goal: <name>` heading
keeps capturing entries, the day's stamps stay in the order they happened, and
the blank line before the next `##` stays put. A missing section is created
at the end of the file.

Archiving is checkmate's (`<leader>tg` → `## Archived`). The move drops the
headings above a task, so a task filed under `##### Goal: <name>` carries that
goal with it: `- [x] call ride2care ... @goal(get dental under control)`. Only
root tasks are annotated — children travel with their parent. The rule lives in
`home/.config/nvim/lua/custom/task-goal-archive.lua`; its self-check is
`home/.config/nvim/lua/custom/task-goal-archive_test.lua`, run by `./smoke.sh`.

The date is resolved by obsidian.nvim when it is loaded, because it owns
`daily_notes.folder` and `daily_notes.date_format`; the module mirrors that
stanza for sessions that never load the plugin.

## Configuration

| `g:` variable | Default | Effect |
|---|---|---|
| `daily_note_task_heading` | `#### Tasks` | Section a task lands in. |
| `daily_note_log_heading` | `## Log` | Section a log entry lands in. |
| `daily_note_log_timestamp` | `1` | `0` writes the bare bullet, dropping `**HH:MM**`. |

Commands: `:DailyNote` (today's note), `:DailyNoteFor [YYYY-MM-DD]` (typed date),
`:DailyNoteCapture [mode]` (float), `:DailyNoteCapture! [mode]` (float, quit
when done — what a cold start runs).

## Layout

| What | Where |
|---|---|
| Float, insert rules, write path, RPC entry point | `home/.config/nvim/lua/custom/note-capture.lua` |
| Section choices, entry shapes, navigation | `home/.config/nvim/lua/custom/daily-note.lua` |
| Self-check | `home/.config/nvim/lua/custom/daily-note_test.lua` |
| System-wide triggers | `home/.local/bin/nvim-daily-note`, `home/.local/lib/nvim-editor-socket.sh` |
| OS hotkey registration | `patches/apply-cinnamon-note-keybindings.sh` |
| WezTerm bindings | `home/.config/wezterm/wezterm.lua`, self-check in `note_keys_test.py` |

## How the system-wide trigger finds your editor

`nvim-daily-note` resolves an editor exactly as `nvim-tangent-capture` does,
because both live in `home/.local/lib/nvim-editor-socket.sh`: `$NVIM`, then the
tmux pane running nvim (matched by process ancestry, pane → client → server),
then any editor with a terminal, then none. The full rationale for why that is
the only thing that works on a client-server nvim is in
`docs/guide/tangent-capture.md`.

```sh
nvim-daily-note --diagnose              # which editor it would use, without acting
nvim-daily-note capture --diagnose      # same, for the capture float
```

## Install and verify

```sh
./patches/apply-cinnamon-note-keybindings.sh            # register all three hotkeys
./patches/apply-cinnamon-note-keybindings.sh --check     # already part of ./smoke.sh
./smoke.sh
```

Then **restart nvim** — the module is loaded at startup.

```sh
nvim --headless -u NONE -i NONE -l home/.config/nvim/lua/custom/daily-note_test.lua
nvim-daily-note --diagnose
```
