# nvim plugin patches

Local fixes applied on top of lazy.nvim checkouts. lazy.nvim refuses to update a
plugin whose working tree is dirty, which is why these live here as diffs rather
than as hand edits in `~/.local/share/nvim/lazy/<plugin>`.

**Do not run `:Lazy update` directly.** Use:

```bash
patches/nvim-plugin-patches/apply.sh --update   # stray check -> clean -> :Lazy update -> re-apply -> verify
patches/nvim-plugin-patches/apply.sh --check     # drift gate; exits 1 if a patch is missing or obsolete
patches/nvim-plugin-patches/apply.sh             # apply missing patches
patches/nvim-plugin-patches/apply.sh --clean     # drop patches (before a manual :Lazy update)
```

`--check` also scans every other lazy checkout with lazy.nvim's own predicate,
`git ls-files -d -m`, and reports `DIRTY <plugin> (<path>)`: a green marker list
alone does not prove `:Lazy update` will proceed, because lazy.nvim refuses any
tree with tracked modifications or deletions. Untracked files do **not** block
an update — in particular the generated `doc/tags` that `:helptags` leaves in
half the checkouts is harmless and needs no cleanup.

`--update` is ordered so a failure never leaves the trees unpatched: stray dirty
checkouts abort it *before* `--clean` runs, and if `:Lazy update` itself exits
non-zero the patches are re-applied before the script returns 1.

`--check` distinguishes these states per patch:

| state | meaning |
| --- | --- |
| `PATCHED` | marker present; upstream has not fixed it yet, nothing to do |
| `UNPATCHED` | marker absent and the diff still applies; run `apply.sh` |
| `UPSTREAM-FIXED?` | marker absent and the diff no longer applies; read upstream, then delete the entry |
| `DIRTY` | an unrelated checkout has tracked changes; lazy.nvim will refuse to update it |

## Patches

### `noice-get-handler-guard.patch` — noice.nvim

`lua/noice/ui/init.lua`, `M.get_handler`: `event:match("([a-z]+)_(.*)")` returns
`nil` for an event name without `group_type` shape, and the next line
`"on_" .. event_type` then raises *attempt to concatenate a local 'event_type'
(a nil value)*, aborting the message router. Guard with an early `return`.

Upstream status (checked 2026-11-13, noice.nvim `7bfd942`, CHANGELOG 4.10.0):
the guard is **not** upstream; the unguarded concat is still at
`lua/noice/ui/init.lua:172`. Keep.

### `nvim-notify-empty-message.patch` — nvim-notify

`lua/notify/render/wrapped-compact.lua`: `custom_wrap` returns an empty list for
an empty message, so `message[1] = " " .. message[1]` raises *attempt to
concatenate a nil value* and the notification renderer dies. Guard the nil case.

Upstream status (checked 2026-11-13, nvim-notify `8701bec`, no CHANGELOG in
repo, git log quiet): still `message[1] = " " .. message[1]` unguarded. Keep.

### `nvim-notify-replace-closed.patch` — nvim-notify

`lua/notify/service/init.lua`, `NotificationService:replace`: a `replace` target
that is no longer open (its tab was closed, or a `hide` timeout expired) is
reported with `vim.notify("No matching notification found to replace")` and the
new notification is dropped. pomo.nvim redraws a running timer every second by
replacing its sticky notification, so closing the tab that hosted the timer
turned into one error per second — and because this config points `vim.notify`
at nvim-notify with `merge_duplicates = false`, every one of those errors
became another popup (and another sound). The countdown itself never came back.

Push the new notification when the target is gone: the caller's intent is
"show this, reusing the old popup if it still exists", and the module's API
comment already documents `replace` as "replace an existing notification if
still open".

Upstream status (checked 2026-12-08, nvim-notify `8701bec` = `origin/master`
tip, no CHANGELOG in repo): `replace` still calls `vim.notify` and returns
without pushing. Keep.

### `obsidian-alias-tostring.patch` — obsidian.nvim

`lua/obsidian/note.lua`, `Note.from_lines`: the `aliases` branch concatenates
`path` (an `obsidian.Path` table) into a warning string, so a non-string alias
in frontmatter crashes note parsing instead of warning — while the neighbouring
`id` and `tags` branches already use `tostring(path)`. Wrap it.

The patch also adds the comment line
`-- mint-dotfiles patch: path is an obsidian.Path table, not a string` because
the marker has to be unique: `tostring(path)` already appears three times in
that file.

Upstream status (checked 2026-11-13, obsidian.nvim `726b60c` = `origin/main`
tip, CHANGELOG "Unreleased"): the alias branch still concatenates `path`
unwrapped. Keep.

## Dropped, do not re-add

* **nvim-lspconfig** — a `~/bin` -> `~/.local/bin` tweak inside
  `lsp/emmylua_ls.lua`'s doc comment (regenerated into `doc/configs.{md,txt}`).
  Documentation only, no behaviour; dropped 2026-11-13 so the plugin can update
  (it was 16 commits behind and could not move).

## Related

Plugin *configuration* never belongs here — it goes in
`home/.config/nvim/lua/plugins/`. This directory is only for changes to plugin
code that upstream has not made.
