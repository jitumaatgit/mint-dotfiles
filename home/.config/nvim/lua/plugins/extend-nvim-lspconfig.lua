return {
  "neovim/nvim-lspconfig",
  opts = {
    servers = {
      marksman = {
        enabled = true, -- Re-enabled with completion disabled
        -- nvim 0.12 `vim.lsp.config` contract: root_dir(bufnr, on_dir) must
        -- CALL on_dir(path). Returning a path (the 0.10/0.11 style) is
        -- discarded, so marksman never started and lsp_symbols found nothing
        -- in markdown buffers.
        root_dir = function(bufnr, on_dir)
          local fname = vim.api.nvim_buf_get_name(type(bufnr) == "number" and bufnr or 0)
          local root = vim.fs.root(fname, { ".marksman.toml", ".git" })
          on_dir(root or vim.fn.getcwd())
        end,
        on_attach = function(client, bufnr)
          -- Disable completion provider to avoid space→dash conversion
          -- obsidian.nvim provides completion instead
          client.server_capabilities.completionProvider = nil
          -- Detach from large files to avoid slowdown
          if vim.api.nvim_buf_line_count(bufnr) > 5000 then
            vim.lsp.buf_detach_client(bufnr, client.id)
          end
        end,
      },
      -- stylua: ignore
      ["*"] = {
        keys = {
          { "K",  false }, -- Disable LazyVim's default K (hover) - using smart-peek instead
          -- { "gr", false }, -- disable references
          { "gd", function() Snacks.picker.lsp_definitions() end,      desc = "Goto Definition",       has = "definition" },
          { "gR", function() Snacks.picker.lsp_references() end,       desc = "References",            nowait = true },
          { "gI", function() Snacks.picker.lsp_implementations() end,  desc = "Goto Implementation" },
          { "gy", function() Snacks.picker.lsp_type_definitions() end, desc = "Goto T[y]pe Definition" },
        }
      },
    },
  },
}
