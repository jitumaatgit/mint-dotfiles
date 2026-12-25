local publish_diagnostics = vim.lsp.handlers["textDocument/publishDiagnostics"]

local function marksman_publish_diagnostics(err, result, ctx, config)
  if err == nil and result and result.diagnostics then
    local vault = vim.fs.normalize(vim.fn.expand("~/notes")) .. "/"
    result.diagnostics = vim.tbl_filter(function(diagnostic)
      if diagnostic.source ~= "Marksman" or tostring(diagnostic.code) ~= "2" then
        return true
      end

      local target = diagnostic.message:match("document '([^']+)'")
      -- Only suppress absolute targets outside the vault. Relative/basename
      -- links stay checked so genuine broken links in ~/notes still surface.
      if not target or target:sub(1, 1) ~= "/" then
        return true
      end

      return vim.startswith(vim.fs.normalize(target), vault)
    end, result.diagnostics)
  end

  return publish_diagnostics(err, result, ctx, config)
end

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
        handlers = {
          ["textDocument/publishDiagnostics"] = marksman_publish_diagnostics,
        },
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
          { "gI", function() Snacks.picker.lsp_implementations() end, desc = "Goto Implementation",   has = "implementation" },
          { "gy", function() Snacks.picker.lsp_type_definitions() end, desc = "Goto Type Definition", has = "typeDefinition" },
        }
      }
    },
  },
}
