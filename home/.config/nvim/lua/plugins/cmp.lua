return {
  -- Bridge nvim-cmp sources (obsidian.nvim, 99) into blink.cmp via blink.compat's
  -- lua/cmp/init.lua shim. Real nvim-cmp stays disabled via LazyVim coding.blink's
  -- optional enabled=false fragment (never require'd).
  {
    "saghen/blink.compat",
    version = "*",
    lazy = true,
    opts = {},
  },

  -- Native blink provider (module = "cmp_git.blink"). Explicit spec is required
  -- because cmp-git used to come only from lang/git.lua as an nvim-cmp dependency.
  -- config = function() end prevents lazy.nvim from calling cmp_git.setup(opts)
  -- (cmp_git.blink normalizes its own config in Core.new(provider_opts)).
  {
    "petertriho/cmp-git",
    lazy = true,
    config = function() end,
  },

  {
    "saghen/blink.cmp",
    dependencies = { "saghen/blink.compat" },
    opts = {
      snippets = {
        preset = "default", -- native vim.snippet (also enables friendly-snippets)
      },
      keymap = {
        preset = "none",
        ["<C-l>"] = { "select_and_accept" },
        ["<C-e>"] = { "cancel" },
        ["<C-y>"] = { "show" },
        ["<C-j>"] = { "select_next", "fallback" },
        ["<C-k>"] = { "select_prev", "fallback" },
        ["<Tab>"] = { "snippet_forward", "select_next", "fallback" },
        ["<S-Tab>"] = { "snippet_backward", "select_prev", "fallback" },
      },
      sources = {
        -- global default stays LazyVim's { "lsp", "path", "snippets", "buffer" };
        -- bridged sources are explicitly scoped per filetype below instead of
        -- using sources.compat shorthand (which would make them global).
        providers = {
          -- Native vim.snippet cannot expand friendly-snippets' ${CURRENT_*} vars;
          -- hide those blank date/time snippets and use date_time instead.
          snippets = {
            transform_items = function(_, items)
              local broken = { date = true, dateDMY = true, dateMDY = true, time = true, timeHMS = true, datetime = true }
              local kept = {}
              for _, item in ipairs(items) do
                if not broken[item.label] then table.insert(kept, item) end
              end
              return kept
            end,
          },
          date_time = { name = "DateTime", module = "date_completion_source" },
          obsidian = { name = "obsidian", module = "blink.compat.source" },
          obsidian_new = { name = "obsidian_new", module = "blink.compat.source" },
          obsidian_tags = { name = "obsidian_tags", module = "blink.compat.source" },
          ["99"] = { name = "99", module = "blink.compat.source" },
          git = { name = "Git", module = "cmp_git.blink" },
        },
        per_filetype = {
          markdown = { inherit_defaults = true, "date_time", "obsidian", "obsidian_new", "obsidian_tags" },
          ["99prompt"] = { "99" }, -- no defaults: only 99's agents/files source, matching cmp.setup.buffer
          gitcommit = { inherit_defaults = true, "git" },
          octo = { inherit_defaults = true, "git" },
        },
      },
    },
  },
}
