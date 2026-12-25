-- Custom picker overrides on the fzf-lua plugin spec itself so they dedupe by
-- keys.id inside one plugin (cross-plugin lazy key handlers race otherwise).
-- fzf-lua defaults come from lazyvim.plugins.extras.editor.fzf (lazyvim.json).

local function has_lsp(bufnr, method)
  return vim.iter(vim.lsp.get_clients({ bufnr = bufnr })):any(function(client)
    return client:supports_method(method)
  end)
end

-- Markdown headings, shaped like snacks' own `lsp_symbol` items so the list
-- renders and jumps exactly like the LSP picker.
local function heading_items(bufnr)
  local items = {}
  for row, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    local hashes, title = line:match("^(#+)%s+(.+)$")
    if hashes then
      items[#items + 1] = {
        idx = #items + 1,
        name = title,
        text = title,
        kind = "String",
        pos = { row, #hashes + 2 },
      }
    end
  end
  return items
end

---@param workspace boolean true for the workspace variant
local function pick_symbols(workspace)
  local bufnr = vim.api.nvim_get_current_buf()
  local method = workspace and "workspace/symbol" or "textDocument/documentSymbol"
  if has_lsp(bufnr, method) then
    if workspace then
      Snacks.picker.lsp_workspace_symbols()
    else
      Snacks.picker.lsp_symbols()
    end
    return
  end
  if vim.bo[bufnr].filetype == "markdown" then
    Snacks.picker.pick({
      source = "headings",
      title = "Headings",
      items = heading_items(bufnr),
      format = "lsp_symbol",
    })
  else
    Snacks.picker.treesitter()
  end
end

return {
  {
    "ibhagwan/fzf-lua",
    keys = {
      -- Keep Snacks symbol pickers with markdown-headings fallback over fzf's LSP-only ones
      { "<leader>ss", function() pick_symbols(false) end, desc = "Goto Symbol" },
      { "<leader>sS", function() pick_symbols(true) end,  desc = "Goto Symbol (Workspace)" },
      -- Keep custom grep excluding words.txt
      {
        "<leader>sg",
        function()
          Snacks.picker.grep({
            exclude = { "dictionaries/words.txt" },
          })
        end,
        desc = "Grep",
      },
      -- Open git log in vertical view with checkout confirm (overrides fzf's git_commits)
      {
        "<leader>gl",
        function()
          Snacks.picker.git_log({
            finder = "git_log",
            format = "git_log",
            preview = "git_show",
            confirm = "git_checkout",
            layout = "vertical",
          })
        end,
        desc = "Git Log",
      },
    },
  },
}
