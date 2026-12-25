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
    -- The clock replaces the cursor position (line:col), so it sits where that
    -- was: lualine_y for code buffers, lualine_z in the notes extension below.
    -- LazyVim's own clock in lualine_z would then show the same time twice.
    -- U+F43A (clock), written as escapes so the glyph survives editors that
    -- drop private-use characters; same icon LazyVim used in lualine_z.
    local function clock()
      return { function() return "\239\144\186 " .. os.date("%R") end, padding = { left = 1, right = 1 } }
    end
    local y = opts.sections.lualine_y or {}
    for i, component in ipairs(y) do
      if (type(component) == "table" and component[1] or component) == "location" then
        y[i] = clock()
      end
    end
    opts.sections.lualine_y = y
    opts.sections.lualine_z = {}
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
        lualine_z = { clock() },
      },
    })
  end,
}
