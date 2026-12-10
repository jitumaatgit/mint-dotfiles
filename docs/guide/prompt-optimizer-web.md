# prompt optimizer — browser dashboard, not the desktop app

The prompt-optimizer runs in Docker behind nginx on `localhost:8081`: the
dashboard at `/`, the MCP endpoint at `/mcp`. The Electron AppImage in
`~/.local/opt/PromptOptimizer` talks to the same backend, so the desktop app was
never needed — it was only another window onto the same server.

The menu entry that launched it is gone; the entry that remains opens the
dashboard in the browser.

| Entry | Exec | What it does |
|---|---|---|
| `promptoptimizer-web.desktop` | `xdg-open http://localhost:8081/` | "Prompt Optimizer (web)" — dashboard in the default browser |
| ~~`promptoptimizer.desktop`~~ | ~~`~/.local/bin/promptoptimizer`~~ | removed; launched the AppImage |

## Why the old entry is gone for good

`promptoptimizer.desktop` had no source in this repo and none in the home-git
snapshot: it was written by hand when the AppImage was installed (entry dated
Oct 8, the `~/.local/bin/promptoptimizer` wrapper Oct 9), and no dotfiles
installer, patch script, package, or AppImage integration tool creates it —
there is no `appimagekit`/AppImageLauncher hook on this machine. So nothing can
recreate it on the next `install.sh` or `stow -R`. Deleting the file *is* the
permanent removal; the note you are reading is the record of that decision.

`~/.local/bin/promptoptimizer` and the AppImage are deliberately left in place:
the wrapper still launches the desktop build from a shell, it is simply no
longer reachable from the application menu.

## Deploy and verify

The web entry is stowed like every other desktop file, from
`home/.local/share/applications/promptoptimizer-web.desktop`. `install.sh` and
`smoke.sh` both `stow --no-folding … home`, which deploys it.

```sh
desktop-file-validate ~/.local/share/applications/promptoptimizer-web.desktop
test ! -e ~/.local/share/applications/promptoptimizer.desktop && echo "desktop entry removed"
curl -sS -o /dev/null -w '%{http_code}\n' http://localhost:8081/   # 200
```

If the dashboard does not answer, the container is the thing to look at — this
entry only opens a URL and cannot start the stack.

## Open it in a Little Zen window

`xdg-open` hands the URL to Zen, which drops it in the most recent space as a
tab. A space-routing rule makes the dashboard open in a Little Zen window
instead, so it behaves like the app it replaced:

| Field | Value |
|---|---|
| Match type | `contains` |
| Reference | `localhost:8081` |
| Open in | Little Zen (`little-window`) |

The rule lives in the profile, not in this repo:
`~/.zen/xuqgzebr.Default (release)/zen-space-routing.jsonlz4` — the bytes
`mozLz40\0`, a little-endian `uint32` uncompressed size, then one LZ4 block
holding `{"routes":[{"id","reference","openIn","matchType"}],"defaultRouteExternal":…}`.
Routes are tried in order and the first match wins; `contains` is a
case-insensitive substring test on the URI. The route editor appends, so the
older `127.0.0.1` rule (every other loopback URL → most recent space) stays
first — harmless here, since neither reference is a substring of the other's
URLs. Two rules that can match the same URL need the more specific one on top.

Zen reads that file once, in the routing manager's constructor, and
`saveRoutes()` writes the whole in-memory table back. Consequences:

- a hand-edited file only takes effect at the **next Zen start**;
- the UI edit (Library → Routing → New: reference `localhost:8081`, "Open it
  in" Little Zen, Add route) takes effect **immediately** and rewrites the
  file, so use it when the rule has to work without a restart.

```sh
xdg-open http://localhost:8081/     # expect a small Little Zen window, not a tab
```

Observed (2026-12-10): with the rule in place, `xdg-open http://localhost:8081/`
raises a `Prompt Optimizer — Little Zen` window instead of adding a tab to the
space, and the window carries an "Opened in Little Zen" hint whose *Open in*
control moves the page to a full window (`Ctrl+W` closes it).

`127.0.0.1:8081` does *not* match this rule — the loopback rule catches it
first. Add a second `contains` rule for `127.0.0.1:8081` on the same "Open it
in" value if a launcher ever spells the address that way.

