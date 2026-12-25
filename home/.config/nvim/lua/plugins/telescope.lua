-- Telescope is kept lazy-loaded for kanban.nvim and manual :Telescope calls.
-- Default picker is fzf-lua; <leader>ss/<leader>sS are handled by snacks.lua.
return {
  "nvim-telescope/telescope.nvim",
  cmd = "Telescope",
  dependencies = {
    "nvim-lua/plenary.nvim",
  },
  opts = {
    defaults = {
      -- layout_strategy = "ivy", -- wasnt working with kanban.nvim
      layout_config = {
        height = 0.30,
      },
      mappings = {
        i = {
          ["<C-j>"] = "move_selection_next",
          ["<C-k>"] = "move_selection_previous",
        },
      },
    },
  },
}
