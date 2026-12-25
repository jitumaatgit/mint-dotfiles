-- Custom picker overrides on the fzf-lua plugin spec itself so they dedupe by
-- keys.id inside one plugin (cross-plugin lazy key handlers race otherwise).
-- fzf-lua defaults come from lazyvim.plugins.extras.editor.fzf (lazyvim.json).

local function has_lsp(bufnr, method)
  return vim.iter(vim.lsp.get_clients({ bufnr = bufnr })):any(function(client)
    return client:supports_method(method)
  end)
end

-- Open buffer markdown headings in fzf-lua (hidden line number before TAB).
local function pick_markdown_headings(bufnr)
  local lines = {}
  for row, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    local hashes, title = line:match("^(#+)%s+(.+)$")
    if hashes then
      lines[#lines + 1] = string.format("%d\t%s %s", row, hashes, title)
    end
  end
  if #lines == 0 then
    vim.notify("No markdown headings in buffer", vim.log.levels.INFO)
    return
  end
  require("fzf-lua").fzf_exec(lines, {
    fzf_opts = {
      ["--delimiter"] = "\t",
      ["--with-nth"] = "2..",
      ["--prompt"] = "Headings> ",
    },
    actions = {
      ["default"] = function(selected)
        if not selected or not selected[1] then return end
        local lnum = tonumber(selected[1]:match("^(%d+)"))
        if not lnum then return end
        vim.api.nvim_win_set_cursor(0, { lnum, 0 })
        vim.cmd("normal! zvzz")
      end,
    },
  })
end

---@param workspace boolean true for the workspace variant
local function pick_symbols(workspace)
  local bufnr = vim.api.nvim_get_current_buf()
  local method = workspace and "workspace/symbol" or "textDocument/documentSymbol"
  if not workspace and vim.bo[bufnr].filetype == "markdown" then
    pick_markdown_headings(bufnr)
    return
  end
  if has_lsp(bufnr, method) then
    if workspace then
      Snacks.picker.lsp_workspace_symbols()
    else
      Snacks.picker.lsp_symbols()
    end
    return
  end
  Snacks.picker.treesitter()
end

return {
  {
    "ibhagwan/fzf-lua",
    keys = {
      -- Markdown <leader>ss uses fzf-lua headings; other symbols keep Snacks over fzf's LSP-only ones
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
