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
  end,
}
