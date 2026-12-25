-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here
-- shorthand for mapping keys
local map = vim.keymap.set

-- Move the current line/selection with Alt+Shift+j/k. Plain Alt+j/k is bound
-- by Tern to scrollback scrolling, so the shifted chord is what reaches Neovim.
map("n", "<A-J>", "<cmd>execute 'move .+' . v:count1<cr>==", { desc = "Move Down" })
map("n", "<A-K>", "<cmd>execute 'move .-' . (v:count1 + 1)<cr>==", { desc = "Move Up" })
map("i", "<A-J>", "<esc><cmd>m .+1<cr>==gi", { desc = "Move Down" })
map("i", "<A-K>", "<esc><cmd>m .-2<cr>==gi", { desc = "Move Up" })
map("v", "<A-J>", ":<C-u>execute \"'<,'>move '>+\" . v:count1<cr>gv=gv", { desc = "Move Down" })
map("v", "<A-K>", ":<C-u>execute \"'<,'>move '<-\" . (v:count1 + 1)<cr>gv=gv", { desc = "Move Up" })

-- gj/gk for wrapped lines; add to jumplist when jumping >= 3 lines
vim.keymap.set(
  { "n", "x" },
  "j",
  [[v:count ? (v:count >= 3 ? "m'" . v:count . 'j' : 'j') : 'gj']],
  { noremap = true, expr = true, silent = true }
)

vim.keymap.set(
  { "n", "x" },
  "k",
  [[v:count ? (v:count >= 3 ? "m'" . v:count . 'k' : 'k') : 'gk']],
  { noremap = true, expr = true, silent = true }
)

-- `kj` is consumed inside insert mode, so the statusline tape cannot see it;
-- report it before leaving insert.
vim.keymap.set("i", "kj", function()
  require("custom.pending_keys").push("kj")
  return vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
end, { expr = true, desc = "Exit insert mode" })
vim.keymap.set("t", "<C-n>", "<C-\\><C-n>", { desc = "Exit terminal mode" })
vim.keymap.set("t", "<Esc>", "<C-\\><C-n>", { desc = "Exit terminal mode" })
vim.keymap.set("n", "gj", [[/^#\+ .*<CR>]], { desc = "Next markdown heading" })
vim.keymap.set("n", "gk", [[?^#\+ .*<CR>]], { desc = "Previous markdown heading" })

-- Pressing Esc clears search highlight
vim.keymap.set("n", "<Esc>", "<cmd>nohlsearch<cr>")

-- Search the last yanked text (`"0`) from Normal mode: `<leader>*` sets the
-- search pattern literally like visual `*` and jumps to the next occurrence;
-- `n`/`N` continue. Handles charwise, linewise and multi-line yanks; a count
-- jumps to the [count]th occurrence.
vim.keymap.set("n", "<leader>*", function()
  local info = vim.fn.getreginfo("0")
  local lines = vim.tbl_map(function(line)
    return (line:gsub("\\", "\\\\"))
  end, info.regcontents)
  local text = table.concat(lines, "\\n")
  if text == "" then
    vim.notify("No yanked text to search", vim.log.levels.WARN)
    return
  end
  local pattern = "\\V" .. text
  vim.fn.setreg("/", pattern)
  vim.fn.histadd("/", pattern)
  vim.v.searchforward = 1
  local ok = pcall(vim.cmd, ("normal! %dn"):format(vim.v.count1))
  if not ok then
    vim.notify("No match for yanked text", vim.log.levels.WARN)
  end
end, { desc = "Search next occurrence of last yanked text" })

-- Add undo break-points
map("i", ",", ",<c-g>u")
map("i", ".", ".<c-g>u")
map("i", ";", ";<c-g>u")

-- `U` as redo: the built-in undo-line is nearly useless with tree undo
map("n", "U", "<C-r>", { desc = "Redo" })

-- smart deletion, dd
-- It solves the issue, where you want to delete empty line, but dd will override you last yank.
-- Code above will check if u are deleting empty line, if so - use black hole register.
-- [src: https://www.reddit.com/r/neovim/comments/w0jzzv/comment/igfjx5y/?utm_source=share&utm_medium=web2x&context=3]
local function smart_dd()
  if vim.api.nvim_get_current_line():match("^%s*$") then
    return '"_dd'
  else
    return "dd"
  end
end

vim.keymap.set("n", "dd", smart_dd, { noremap = true, expr = true })

-- Map Shift+Enter to insert a newline in normal mode
vim.keymap.set("n", "<S-CR>", "a<CR><ESC>", { desc = "Split line" })
-- Map Shift+Enter in insert mode
vim.keymap.set("i", "<S-CR>", "<CR>", { desc = "Split line" })

-- UFO fold keymaps
vim.keymap.set("n", "zR", require("ufo").openAllFolds, { desc = "Open all folds" })
vim.keymap.set("n", "zM", require("ufo").closeAllFolds, { desc = "Close all folds" })
vim.keymap.set("n", "zr", require("ufo").openFoldsExceptKinds, { desc = "Open folds except kinds" })
vim.keymap.set("n", "zm", require("ufo").closeFoldsWith, { desc = "Close folds with" })

-- Smart peek: UFO peek → Custom fold peek → LSP hover
vim.keymap.set("n", "K", function()
  require("config.smart-peek").smart_peek()
end, { desc = "Smart peek (fold or LSP hover)" })

-- Noice search all messages
vim.keymap.set("n", "<leader>sna", function()
  local ok, noice = pcall(require, "noice")
  if ok and noice and noice.cmd then
    noice.cmd("all")
  else
    vim.cmd("Noice")
  end
end, { desc = "Noice: Search/Show All" })
