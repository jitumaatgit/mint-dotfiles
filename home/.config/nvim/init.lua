-- Configure SQLite library path for sqlite.lua (used by yanky's sqlite storage).
-- Candidate paths are probed in lua/_sqlite_path.lua; first readable wins.
require("_sqlite_path")

-- bootstrap lazy.nvim, LazyVim and your plugins
require("config.lazy")
require("config.markdown-folding")
require("snippets")

-- Auto-move completed tasks to Completed section
require("custom.task-auto-complete").setup()

-- Filter tasks by file-level tags (requires obsidian.nvim)
require("custom.obsidian-task-filter").setup({
  picker = "telescope", -- Uses telescope for better UI
  show_completed = false,
  preview_context = 3,
})

-- Patch trouble.nvim's section.refresh so the throttle uv_check handler
-- never gets pinned at ~78% CPU via a stuck `section.fetching = true`.
-- See notes/docs/20-resources/neovim/trouble-nvim-fetch-leak-2026-07-04.md
-- (notes repo) for the full root-cause writeup.
require("custom.trouble-fetch-fix").setup()

-- Spawn omp terminal on first save of prompt notes
require("custom.omp-prompt").setup()
-- Open random note from ~/notes
require("custom.random-note")
-- Seed new vault notes with their creation-day daily note
require("custom.daily-related-link").setup()
-- `<leader>nD` / `:DailyNoteFor` open a daily note for any typed date; `:DailyNote`,
-- `<Super>d` and nvim-daily-note go to today's; `<leader>nA` captures a task/log.
require("custom.daily-note").setup()
-- Keep today's "## Notes created today" and "## Notes modified today" sections
-- current whenever a note is written (`:NotesMadeToday` rebuilds them by hand
-- for any date)
require("custom.notes-made-today").setup()
-- Capture a tangent into today's `## Tangent Parking Lot` without leaving the
-- note you are in (`<leader>nT`, or the system-wide nvim-tangent-capture).
require("custom.tangent-capture").setup()

-- Firenvim-only minimal UI (textarea takeover)
if vim.g.started_by_firenvim then
  vim.o.laststatus = 0
  vim.o.showtabline = 0
  vim.o.lines = 10
  vim.o.columns = 80
end

vim.g.firenvim_config = {
  globalSettings = { alt = "all" },
  localSettings = {
    [".*"] = {
      cmdline = "neovim",
      content = "text",
      priority = 0,
      selector = "textarea",
      takeover = "once",
    },
  },
}

-- Clipboard provider: CopyQ. `copyq-yank` (~/.local/bin) feeds the text to
-- `copyq add -` as well as `copyq copy -`, because `copy` alone only sets the
-- system clipboard (CopyQ ignores clipboard changes it makes itself) and yanks
-- never reached its history.
local copyq_copy = "copyq-yank"

-- Yanks must actually reach the "+ register for the provider to run. Keep
-- LazyVim's SSH guard: over SSH this nvim is on the remote host, where copyq
-- does not exist, so leave the clipboard untouched there.
vim.opt.clipboard = vim.env.SSH_CONNECTION and "" or "unnamedplus"

vim.g.clipboard = {
  name = "copyq",
  copy = { ["+"] = copyq_copy, ["*"] = copyq_copy },
  paste = { ["+"] = "copyq clipboard", ["*"] = "copyq clipboard" },
  cache_enabled = 0,
}

-- Disable remote providers that are not installed (silences :checkhealth vim.provider warnings).
-- Re-enable by removing the relevant line if you install the host module.
vim.g.loaded_node_provider = 0
vim.g.loaded_perl_provider = 0
vim.g.loaded_python3_provider = 0
vim.g.loaded_ruby_provider = 0
