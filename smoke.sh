#!/usr/bin/env bash
# Smoke test for dotfiles repo
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Deploy stow. --no-folding is not optional and not a style choice: without it,
# on a fresh clone stow folds ~/.config and ~/.omp into directory symlinks
# pointing at the repo, so every app write and all runtime state lands inside
# the repo and deleting it dangles $HOME. Verified in a throwaway $HOME: 9 links
# with .config folded versus 2177 per-file links. smoke.sh is the first thing
# run on a fresh clone, which makes it the worst place to get this wrong.
# install.sh has always passed it; ADR-0004.
stow --no-folding -t "$HOME" -d "$REPO_ROOT" home

# Verify that a key symlink exists
if [ ! -L "$HOME/.bashrc" ]; then
  echo "🚫 .bashrc symlink missing"
  exit 1
fi

# wezterm's utils.lua is plain Lua with no test framework available, so it ships
# a self-check. Run it from the repo path rather than the stowed one.
echo "🧪 Running wezterm utils self-check"
if ! lua5.1 "$REPO_ROOT/home/.config/wezterm/utils_test.lua"; then
  echo "🚫 utils self-check failed"
  exit 1
fi

# The quick-select patterns are Lua long strings, and a pattern ending in "]"
# needs a doubled bracket or Lua silently swallows the entries after it. That
# corruption passes `luac -p`, so this test loads the real config instead.
echo "🧪 Running wezterm quick-select pattern test"
if ! python3 "$REPO_ROOT/home/.config/wezterm/quick_select_test.py"; then
  echo "🚫 quick-select pattern test failed"
  exit 1
fi

# The tangent capture module is deliberately vanilla Lua, so it can be checked
# with no plugins in the way. -i NONE as well as -u NONE: the test asserts that
# registers come out untouched, which only means something if it is not
# starting from the machine's shada.
echo "🧪 Running tangent-capture self-check"
if ! nvim --headless -u NONE -i NONE -l "$REPO_ROOT/home/.config/nvim/lua/custom/tangent-capture_test.lua"; then
  echo "🚫 tangent-capture self-check failed"
  exit 1
fi

# The system-wide trigger picks an editor by process ancestry. --diagnose is the
# read-only form of that path: it must run and must not open a float while
# looking. It exits 0 even with no editor running, which is a valid state.
echo "🧪 Running nvim-tangent-capture resolution check"
if ! "$REPO_ROOT/home/.local/bin/nvim-tangent-capture" --diagnose >/dev/null 2>&1; then
  echo "🚫 nvim-tangent-capture --diagnose failed"
  exit 1
fi

# The daily-note module shares the engine but pins its own decisions: which
# section a task or a log entry lands in, how it is spelled, and that going to
# the daily note focuses the window already showing it instead of burning a
# buffer.
echo "🧪 Running daily-note self-check"
if ! nvim --headless -u NONE -i NONE -l "$REPO_ROOT/home/.config/nvim/lua/custom/daily-note_test.lua"; then
  echo "🚫 daily-note self-check failed"
  exit 1
fi

# The weekly note is generated once and then only opened, so the only way it
# gains a new checklist item is a retrofit on open. This pins both halves: a
# fresh note carries the "create daily notes for the next 7 days" task once,
# and opening it (fresh or old) never adds a second copy.
echo "🧪 Running weekly-note self-check"
if ! nvim --headless -u NONE -i NONE -l "$REPO_ROOT/home/.config/nvim/lua/custom/weekly-note_test.lua"; then
  echo "🚫 weekly-note self-check failed"
  exit 1
fi

# A generated note's `@due({date} HH:MM)` is read by checkmate-due-notify, whose
# comparison and dedup rules decide when a task alerts. --dry-run skips the
# state write and main() reads the real clock, so the alert-once rule for a
# fall-back day is only observable by driving run(cfg, now) with an injected
# clock; that is what this test does.
echo "🧪 Running checkmate-due-notify tests"
if ! python3 "$REPO_ROOT/tests/checkmate_due_notify_test.py"; then
  echo "🚫 checkmate-due-notify tests failed"
  exit 1
fi

# checkmate's archive drops the headings a task sat under. This module decides
# when a task must carry its owning `##### Goal: X` into `## Archived`; it is
# pure Lua so the heading/archive-section rules are checked without plugins.
echo "🧪 Running task-goal-archive self-check"
if ! nvim --headless -u NONE -i NONE -l "$REPO_ROOT/home/.config/nvim/lua/custom/task-goal-archive_test.lua"; then
  echo "🚫 task-goal-archive self-check failed"
  exit 1
fi

# The statusline tape names a control key the way it was pressed (`<C-s>`, not
# nvim's `<C-S>` spelling), and a save pressed while typing must name the
# insert exit instead of leaking the last character typed onto the tape. The
# save is LazyVim's own mapping, driven through real feedkeys, so the module is
# checked where the bug lives rather than through its internals.
echo "🧪 Running pending-keys tape self-check"
if ! nvim --headless -u NONE -i NONE -l "$REPO_ROOT/home/.config/nvim/lua/custom/pending_keys_test.lua"; then
  echo "🚫 pending-keys tape self-check failed"
  exit 1
fi

# The system-wide trigger picks an editor by process ancestry. --diagnose is the
# read-only form of that path: it must run and must not open a float while
# looking. It exits 0 even with no editor running, which is a valid state.
echo "🧪 Running nvim-daily-note resolution check"
if ! "$REPO_ROOT/home/.local/bin/nvim-daily-note" --diagnose >/dev/null 2>&1; then
  echo "🚫 nvim-daily-note --diagnose failed"
  exit 1
fi

# The regression guard for the one bug that actually bit: the capture branch
# once stopped assigning its cold-start command, so the script handed wezterm
# nothing to run and <Super>a opened a blank terminal that looked like "a new
# terminal". Resolution is forced to fail with an empty XDG_RUNTIME_DIR, so the
# stub terminal below records whatever the cold start would really exec.
echo "🧪 Checking nvim-daily-note cold-start argv"
cold_dir=$(command mktemp -d)
command rm -rf "$cold_dir"
command mkdir -p "$cold_dir/stub"
command tee "$cold_dir/stub/wezterm" "$cold_dir/stub/x-terminal-emulator" \
    "$cold_dir/stub/notify-send" >/dev/null <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >"$(dirname "$0")/argv"
EOF
command chmod +x "$cold_dir/stub/wezterm" "$cold_dir/stub/x-terminal-emulator" "$cold_dir/stub/notify-send"

for action in "" capture; do
  rm -f "$cold_dir/stub/argv"
  XDG_RUNTIME_DIR="$cold_dir" PATH="$cold_dir/stub:$PATH" \
    "$REPO_ROOT/home/.local/bin/nvim-daily-note" $action </dev/null >/dev/null 2>&1
  if [[ ! -f "$cold_dir/stub/argv" ]]; then
    echo "🚫 nvim-daily-note ${action:-open}: cold start spawned no terminal"
    exit 1
  fi
  if ! grep -q 'nvim' "$cold_dir/stub/argv"; then
    echo "🚫 nvim-daily-note ${action:-open}: cold start ran no editor: $(cat "$cold_dir/stub/argv")"
    exit 1
  fi
  echo "   ${action:-open} -> $(cat "$cold_dir/stub/argv")"
done
command rm -rf "$cold_dir"

# The complaint that led to the notifications: the hotkey either worked or did
# not, and nothing said which. This forces the "cannot start anything" ending
echo "🧪 Checking nvim-daily-note failure reporting"
fail_dir=$(command mktemp -d)
command rm -rf "$fail_dir"
command mkdir -p "$fail_dir/bin"
# A PATH with exactly the tools the script is allowed to use and no terminal to
# start: wezterm and xdotool live in /usr/bin, so hiding them needs the allowlist
# to be the whole PATH rather than a directory in front of it.
for tool in nvim sed awk sort cut timeout tmux id bash env printf rm mkdir tee; do
  real=$(command -v "$tool" 2>/dev/null) || continue
  # Builtins need no symlink, and symlinking a bare name creates a link pointing
  # at itself.
  [[ "$real" == /* ]] || continue
  command ln -s "$real" "$fail_dir/bin/$tool"
done
# An absolute shebang: the stub cannot find the interpreter through a PATH that
# exists only to hide a terminal.
command tee "$fail_dir/bin/notify-send" >/dev/null <<'EOF'
#!/bin/bash
# ${0%/*} rather than dirname: this PATH exists to hold nothing that could
# start a terminal, so the stub cannot depend on one.
printf '%s\n' "$*" >"${0%/*}/argv"
EOF
command chmod +x "$fail_dir/bin/notify-send"

XDG_RUNTIME_DIR="$fail_dir" PATH="$fail_dir/bin" \
  "$REPO_ROOT/home/.local/bin/nvim-daily-note" capture </dev/null >/dev/null 2>&1 || true
argv_file="$fail_dir/bin/argv"
if [[ ! -f "$argv_file" ]]; then
  echo "🚫 nvim-daily-note reported its failure nowhere (notify-send not called)"
  exit 1
fi
if ! grep -qi 'not opened' "$argv_file"; then
  echo "🚫 nvim-daily-note reported the wrong thing: $(cat "$argv_file")"
  exit 1
fi
echo "   failure -> $(command tr '\n' ' ' <"$argv_file")"
command rm -rf "$fail_dir"

# The resolution contract is that exactly the socket address arrives on stdout.
# The caller reads it with a command substitution, so anything the
# terminal-raising helpers print would be handed on as part of the address --
# and that address is then used as a socket path, which fails in a way that
# reads as a wedged editor. A stub terminal reporting a title no window can have
# makes all of raise_wezterm_pane() run, ending on its "no such window" branch,
# without touching a real window.
echo "🧪 Checking editor resolution prints nothing but the socket"
raise_dir=$(command mktemp -d)
command rm -rf "$raise_dir"
command mkdir -p "$raise_dir/bin"
command tee "$raise_dir/bin/wezterm" >/dev/null <<'EOF'
#!/bin/bash
printf 'WINID TABID PANEID WORKSPACE SIZE TITLE CWD\n'
printf '   99    99      0 default 80x24 smoke-no-such-window title\n'
EOF
command chmod +x "$raise_dir/bin/wezterm"
resolve_out=$(PATH="$raise_dir/bin:$PATH" bash -c '
  source "$1/home/.local/lib/nvim-editor-socket.sh"
  raise_wezterm_pane 0 || true
' _ "$REPO_ROOT" 2>/dev/null)
if [[ -n "$resolve_out" ]]; then
  echo "🚫 raise_wezterm_pane polluted stdout: '$resolve_out'"
  exit 1
fi
echo "   clean"
command rm -rf "$raise_dir"

# The note hotkeys live in dconf, outside this repo, so --check is the only thing
# that notices them drifting or never having been applied at all. One call checks
# all three (tangent, daily note, capture) because they share the slot logic.
echo "🧪 Checking Cinnamon note keybindings"
if ! "$REPO_ROOT/patches/apply-cinnamon-note-keybindings.sh" --check; then
  echo "🚫 note keybindings not registered; run patches/apply-cinnamon-note-keybindings.sh"
  exit 1
fi

# Unlike the note keys, this one's command is not a script this repo versions,
# so on a fresh clone with no CopyQ installed the keying cannot exist and a
# hard failure here would be wrong. --check is also what asserts the autostart
# entry: dconf alone gives a hotkey that silently dies at the next login.
if command -v copyq >/dev/null; then
  echo "🧪 Checking Cinnamon copyq keybinding"
  if ! "$REPO_ROOT/patches/apply-cinnamon-copyq-keybinding.sh" --check; then
    echo "🚫 copyq keybinding not registered; run patches/apply-cinnamon-copyq-keybinding.sh"
    exit 1
  fi
else
  echo "⏭  copyq not installed; skipping copyq keybinding check"
fi

# wezterm keybinding check: an event with no handler is silent, and a duplicate
# binding silently disables one of the two. Loaded, not grep'd, for the reason
# quick_select_test.py documents.
echo "🧪 Running wezterm note-keybinding check"
if ! python3 "$REPO_ROOT/home/.config/wezterm/note_keys_test.py"; then
  echo "🚫 wezterm note-keybinding check failed"
  exit 1
fi

# The Chicago95 Cinnamon override has to stay applied to the theme, not just to
# a copy of it. --check is a pure read and exits 1 when the live stylesheet has
# drifted from the versioned payload, which is exactly what happens when the
# theme is re-extracted from upstream. Skips itself when the theme is not
# installed, so this stays runnable on a fresh clone.
if [ -f "$HOME/.themes/Chicago95/cinnamon/cinnamon.css" ]; then
  echo "🧪 Running Chicago95 Cinnamon override sync check"
  if ! "$REPO_ROOT/patches/apply-cinnamon6-override.sh" --check; then
    echo "🚫 Cinnamon override out of sync; re-run patches/apply-cinnamon6-override.sh"
    exit 1
  fi

  echo "🧪 Running Cinnamon selector coverage gate"
  if ! python3 "$REPO_ROOT/patches/cinnamon6-coverage.py" --gate --quiet; then
    echo "🚫 Cinnamon selector coverage regressed"
    exit 1
  fi
else
  echo "⏭  Chicago95 not installed; skipping Cinnamon override checks"
fi

# The Adapta-Nokto payload is the same class of managed artifact, with the same
# failure mode: the theme is a downloader checkout, so a re-download rewrites
# its stylesheet. Read-only --check, and it skips itself when the dark theme is
# not installed, exactly like the Chicago95 block above.
if [ -f "$HOME/.themes/Adapta-Nokto/cinnamon/cinnamon.css" ]; then
  echo "🧪 Running Adapta-Nokto notification override sync check"
  if ! THEME_DIR="$HOME/.themes/Adapta-Nokto" \
       PAYLOAD="$REPO_ROOT/patches/adapta-notification.css" \
       "$REPO_ROOT/patches/apply-cinnamon6-override.sh" --check; then
    echo "🚫 Adapta notification override out of sync; re-run the applier with THEME_DIR/PAYLOAD as in docs/guide/chicago95-cinnamon-port.md"
    exit 1
  fi
else
  echo "⏭  Adapta-Nokto not installed; skipping dark-theme override check"
fi

# The OMP bash service-call normalizer is owned by home-git (mint-dotfiles tracks
# only .omp/agent/config.yml and models.yml under home/.omp/agent), so it is read
# from $HOME and skipped when it is not deployed yet — the same conditional shape
# as the copyq and Chicago95 checks above. Without it a named `bash` service call
# that also carries timeout or async dies on upstream validation before anything
# runs: https://github.com/can1357/oh-my-pi/issues/13870
if command -v bun >/dev/null && [ -f "$HOME/.omp/agent/hooks/pre/bash.ts" ]; then
  echo "🧪 Running OMP bash service-hook self-check"
  if ! hook_check=$(bun test "$REPO_ROOT/tests/bash-service-hook.test.ts" 2>&1); then
    printf '%s\n' "$hook_check"
    echo "🚫 OMP bash service-hook self-check failed"
    exit 1
  fi
else
  echo "⏭  OMP bash service hook not deployed (or bun missing); skipping"
fi

# Plugin patches live inside the lazy.nvim checkouts, so a clone without those
# plugins cannot be checked (same conditional shape as copyq/Chicago95 above).
# --check is a pure read: it exits 1 when a patch is missing — e.g. after
# `apply.sh --clean` followed by a manual `:Lazy update` — or when upstream
# fixed the bug and the patch entry should be retired. Without this gate that
# drift is silent until noice/nvim-notify/obsidian crash again.
LAZY_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
if [ -d "$LAZY_ROOT/noice.nvim" ]; then
  echo "🧪 Checking nvim plugin patches"
  if ! "$REPO_ROOT/patches/nvim-plugin-patches/apply.sh" --check; then
    echo "🚫 nvim plugin patches not applied; run patches/nvim-plugin-patches/apply.sh"
    exit 1
  fi
else
  echo "⏭  lazy.nvim plugins not installed; skipping nvim plugin patch check"
fi

# The patched replace fallback has one observable contract: a timer whose
# notification was closed (tab closed) keeps rendering, instead of raising one
# replace error per tick -- which this config's `vim.notify = nvim-notify`
# wiring turns into a popup storm. `apply.sh --check` above only proves the
# patch text is present, not that the path works.
if [ -d "$LAZY_ROOT/nvim-notify" ] && [ -d "$LAZY_ROOT/pomo.nvim" ]; then
  echo "🧪 Running nvim-notify replace regression test"
  if ! nvim --headless -u NONE -i NONE -l "$REPO_ROOT/tests/nvim_notify_replace_test.lua"; then
    echo "🚫 nvim-notify replace regression test failed"
    exit 1
  fi
else
  echo "⏭  nvim-notify/pomo.nvim not installed; skipping replace regression test"
fi

echo "✅ Smoke test passed"
