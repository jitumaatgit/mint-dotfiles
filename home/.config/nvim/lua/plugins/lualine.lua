-- Tape of the normal-mode commands you typed (see lua/custom/pending_keys.lua).
--
-- `showcmdloc = "statusline"` only makes nvim redraw the statusline per key; it
-- does not put the keys there unless the statusline asks for them, and its own
-- `%S` item renders mapping prefixes as raw key codes in this config. The tape
-- comes from `vim.on_key` instead, exposed as a `%{...}` expression because
-- lualine caches a function component's rendered string.
return {
  "nvim-lualine/lualine.nvim",
  opts = function(_, opts)
    require("custom.pending_keys")
    opts.sections = opts.sections or {}
    local x = opts.sections.lualine_x or {}
    -- Leftmost of lualine_x, right where the mode/ruler information sits.
    table.insert(x, 1, { "%{v:lua.CarlyPendingKeys()}", padding = { left = 1, right = 1 } })
    opts.sections.lualine_x = x

    -- Notes get a lean statusline. LazyVim puts the symbol breadcrumbs (trouble's
    -- component, or aerial's when that is off) in lualine_c: in today's daily note
    -- the heading chain alone is 86 columns, and the tape -- first of the
    -- right-aligned half -- is what gets clipped in a narrow pane. Only the file
    -- name and the tape are read in a note, so a lualine extension (filetype
    -- scoped) replaces the whole line there; code buffers keep LazyVim's sections.
    opts.extensions = opts.extensions or {}
    table.insert(opts.extensions, {
      filetypes = { "markdown", "text" },
      sections = {
        lualine_a = { "mode" },
        lualine_b = {},
        lualine_c = {
          {
            "filename",
            path = 0, -- just the name: no branch, no directories, no breadcrumbs
            symbols = { modified = " ●", readonly = "", unnamed = "[No Name]", newfile = "[New]" },
          },
        },
        lualine_x = { { "%{v:lua.CarlyPendingKeys()}", padding = { left = 1, right = 1 } } },
        lualine_y = {},
        lualine_z = { { "location", padding = { left = 1, right = 1 } } },
      },
    })
  end,
}
