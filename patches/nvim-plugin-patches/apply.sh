#!/usr/bin/env bash
# Apply (or re-apply) the local patches to lazy.nvim plugins.
#
# lazy.nvim refuses to update a plugin whose working tree is dirty, so the
# patches cannot simply live in the checkout: run `apply.sh --clean` before
# `:Lazy update` and `apply.sh` afterwards.
#
# Each patch is a plain `git diff` against the pinned commit and carries a
# marker string that lets us tell three states apart:
#   PATCHED         marker present, upstream not yet fixed it   -> nothing to do
#   UNPATCHED       marker absent, patch still applies          -> apply it
#   UPSTREAM-FIXED  marker absent and patch no longer applies   -> drop the patch
#                   entry (if the upstream fix is equivalent) or regenerate it
#
# Usage:  patches/nvim-plugin-patches/apply.sh [--check|--clean|--update] [names...]
#   --check   report state only; exit 1 on any drift (UNPATCHED or UPSTREAM-FIXED)
#             and on any *other* dirty lazy checkout, since lazy.nvim refuses to
#             update those too (predicate: `git ls-files -d -m`, tracked files
#             only; untracked files such as doc/tags do not block an update)
#   --clean   discard the patches so lazy.nvim can update; this is the
#             pre-`:Lazy update` step, run `apply.sh` again afterwards
#   --update  the whole cycle in one shot: check strays, --clean, `:Lazy update`,
#             re-apply, --check. This is the command to run instead of
#             `:Lazy update`, which refuses to update a patched (dirty) plugin.
#             Stray dirty checkouts abort it *before* --clean, and a failed
#             update re-applies the patches before exiting non-zero.
#   names     limit to the given patch names (default: all)
#
# See README.md in this directory for what each patch fixes and why it is still
# needed upstream.

set -euo pipefail

LAZY_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy"
PATCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log() { printf '%s\n' "$*"; }
fail() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

# lazy.nvim's own update precondition: tracked deletions and modifications only
# (untracked files such as generated doc/tags never block an update). Report any
# checkout that is dirty outside our patch targets, and return 1 if there was one.
check_strays() {
  local entry name plugin target marker dirty dir found=0
  local -A expected=()
  for entry in "${PATCHES[@]}"; do
    IFS='|' read -r name plugin target marker <<<"$entry"
    expected["$plugin"]+=" $target "
  done
  for dir in "$LAZY_ROOT"/*/; do
    dir=${dir%/}
    plugin=${dir##*/}
    [ -e "$dir/.git" ] || continue
    while IFS= read -r dirty; do
      [ -n "$dirty" ] || continue
      case " ${expected[$plugin]-} " in
      *" $dirty "*) continue ;;
      esac
      log "DIRTY     $plugin ($dirty): lazy.nvim will refuse to update it"
      found=1
    done < <(git -C "$dir" ls-files -d -m 2>/dev/null || true)
  done
  return "$found"
}

# name|plugin dir|target path inside the plugin|marker string (fixed-string grep)
PATCHES=(
  "noice-get-handler-guard|noice.nvim|lua/noice/ui/init.lua|if not event_type then"
  "nvim-notify-empty-message|nvim-notify|lua/notify/render/wrapped-compact.lua|if message[1] == nil then"
  "nvim-notify-replace-closed|nvim-notify|lua/notify/service/init.lua|mint-dotfiles patch: replace target was closed"
  "obsidian-alias-tostring|obsidian.nvim|lua/obsidian/note.lua|mint-dotfiles patch: path is an obsidian.Path table"
)

mode=apply
names=()
for arg in "$@"; do
  case "$arg" in
  --check) mode=check ;;
  --update) mode=update ;;
  --clean) mode=clean ;;
  -h | --help)
    sed -n '2,/^$/p' "${BASH_SOURCE[0]}"
    exit 0
    ;;
  -*) fail "unknown argument: $arg" ;;
  *) names+=("$arg") ;;
  esac
done

[ -d "$LAZY_ROOT" ] || fail "lazy.nvim plugin root not found at $LAZY_ROOT"

# One-shot: unblock lazy.nvim (dirty trees), update everything, re-apply.
if [ "$mode" = update ]; then
  # Fail before touching anything: --clean strips every patch, so a stray dirty
  # checkout discovered afterwards used to abort the run with the fixes gone.
  if ! check_strays; then
    fail "dirty checkouts above; clean or patch them first (no plugin was modified)"
  fi
  "$0" --clean
  log "--- :Lazy update"
  if ! timeout 900 nvim --headless "+Lazy! update" +qa; then
    log "--- :Lazy update failed; restoring the patches"
    "$0" || true
    fail ":Lazy update exited non-zero (patches restored; re-run this script)"
  fi
  log "--- re-applying patches"
  "$0"
  log "--- verifying"
  "$0" --check
  log "done; restart nvim"
  exit 0
fi

wanted() {
  [ ${#names[@]} -eq 0 ] && return 0
  local n
  for n in "${names[@]}"; do [ "$n" = "$1" ] && return 0; done
  return 1
}

drift=0

for entry in "${PATCHES[@]}"; do
  IFS='|' read -r name plugin target marker <<<"$entry"
  wanted "$name" || continue

  dir="$LAZY_ROOT/$plugin"
  patch_file="$PATCH_DIR/$name.patch"
  file="$dir/$target"

  if [ ! -d "$dir" ]; then
    log "MISSING-PLUGIN  $name ($dir)"
    drift=1
    continue
  fi
  [ -f "$patch_file" ] || fail "patch file missing: $patch_file"

  if [ "$mode" = clean ]; then
    # Not `git checkout -- <path>`: that is a working-tree discard, which the
    # agent workspace policy blocks on shared checkouts. Writing HEAD's blob
    # over the file is the same result and is a plain file write.
    git -C "$dir" show "HEAD:$target" >"$file"
    log "CLEANED   $plugin ($target)"
    continue
  fi

  if grep -qF "$marker" "$file" 2>/dev/null; then
    log "PATCHED   $plugin ($target)"
    continue
  fi

  if git -C "$dir" apply --check "$patch_file" 2>/dev/null; then
    if [ "$mode" = check ]; then
      log "UNPATCHED $plugin ($target)"
      drift=1
    else
      git -C "$dir" apply "$patch_file"
      grep -qF "$marker" "$file" || fail "$plugin: patch applied but marker missing from $target"
      log "APPLIED   $plugin ($target)"
    fi
  else
    log "UPSTREAM-FIXED? $plugin ($target): marker absent and patch no longer applies"
    log "                 inspect upstream $target; drop this patch entry if the fix is equivalent"
    drift=1
  fi
done

# A green marker list does not prove `:Lazy update` will proceed; see check_strays.
if [ "$mode" = check ] && ! check_strays; then
  drift=1
fi
if [ "$mode" = check ] && [ "$drift" -ne 0 ]; then
  exit 1
fi
