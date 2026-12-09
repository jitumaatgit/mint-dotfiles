-- Self-check for pending_keys.lua. Run via ./smoke.sh at the repo root, or
-- directly with:
--   nvim --headless -u NONE -i NONE -l home/.config/nvim/lua/custom/pending_keys_test.lua
--
-- The tape is driven the way a user drives it: keys go through the real
-- grammar with `nvim_feedkeys`, and the save is the real mapping LazyVim
-- installs (`<C-s>` -> `<cmd>w<cr><esc>`). What is pinned is the name of the
-- key that was pressed -- `<C-s>`, not nvim's uppercase `<C-S>` spelling --
-- and, when the save is what leaves insert mode, that the save names the
-- insert exit instead of the last character typed.
--
-- Repeated keys (`gg`, `2dd`) arrive as separate batches on purpose: the
-- module drops same-key events within 10 ms because that window is a pair of
-- reports for one press, not two presses.

local here = (arg and arg[0] or debug.getinfo(1, "S").source:sub(2)):match("^(.*)[/\\][^/\\]*$") or "."
local root = vim.fn.fnamemodify(here, ":h:h")
package.path = ("%s/lua/?.lua;%s/lua/?/init.lua;%s"):format(root, root, package.path)
vim.opt.runtimepath:prepend(root)

-- LazyVim's save mapping, in the shape it installs.
vim.keymap.set({ "i", "x", "n", "s" }, "<C-s>", "<cmd>w<cr><esc>", { desc = "Save File" })

local M = require("custom.pending_keys")

local failed = 0
local function check(what, got, want)
  if got ~= want then
    failed = failed + 1
    print(("FAIL  %s\n        got  %q\n        want %q"):format(what, tostring(got), tostring(want)))
  else
    print("ok    " .. what)
  end
end

local function feed(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
  vim.wait(60)
end

local function tape()
  return _G.CarlyPendingKeys()
end

-- Insert mode is a hole in the tape, so the marker only exists between the
-- keystrokes of one feed. Sample it from a second on_key handler: the tape
-- module records first, this one reads after it.
local samples = {}
vim.on_key(function(_, typed)
  samples[#samples + 1] = { tape = tape(), mode = vim.api.nvim_get_mode().mode, typed = vim.fn.keytrans(typed or "") }
end)

local function tape_in_insert()
  for _, s in ipairs(samples) do
    if s.mode == "i" then
      return s.tape
    end
  end
  return nil
end

-- The save must be able to write, so the buffer needs a name outside the repo.
local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")
vim.cmd("file " .. vim.fn.fnameescape(tmp .. "/tape.md"))

local function scratch()
  M.clear()
  samples = {}
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one two three", "line two" })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
end

print("-- a save pressed in normal mode")
scratch()
feed("<C-s>")
check("save renders the key that was pressed", tape(), "<C-s>")

scratch()
feed("<C-s>")
feed("<C-s>")
check("repeated saves coalesce under the same label", tape(), "<C-s>×2")

-- Tern's terminal reports chords through the kitty / modifyOtherKeys
-- protocol, so nvim sees Ctrl-s as K_SPECIAL KS_MODIFIER ctrl 'S' -- the form
-- that used to reach the tape as `<80> ü<C-s>S`. It is one key.
scratch()
local modified_save = string.char(128, 252, 4, 83)
check("the terminal's encoding really is the modified key", vim.fn.keytrans(modified_save), "<C-S>")
vim.api.nvim_feedkeys(modified_save, "xt", false)
vim.wait(60)
check("a terminal-encoded save renders as one token", tape(), "<C-s>")

print("-- a save pressed while typing")
scratch()
feed("ciwXYZ<C-s>")
check("insert marker stays while the text is typed", tape_in_insert(), "ciw ⟨ins⟩")
check("the save names the insert exit", tape(), "ciw <C-s>")

scratch()
-- The typing and the save must be one batch: a drained typeahead leaves insert
-- mode before the next feed.
vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("ciwXYZ", true, false, true) .. modified_save, "xt", false)
vim.wait(60)
check("a terminal-encoded save names the insert exit too", tape(), "ciw <C-s>")

print("-- commands that already segmented correctly")
scratch()
feed("3j")
check("a count and its motion stay one segment", tape(), "3j")

scratch()
feed("g")
feed("g")
check("a g-prefixed command stays one segment", tape(), "gg")

scratch()
feed("diw")
check("operator-pending with a text object stays one segment", tape(), "diw")

scratch()
feed("gUiw")
check("a g operator and its text object stay one segment", tape(), "gUiw")

scratch()
feed("2d")
feed("d")
check("a count with a doubled operator stays one segment", tape(), "2dd")

print("-- the tape fits a note's statusline")
scratch()
vim.o.columns = 53
vim.cmd("file " .. vim.fn.fnameescape(tmp .. "/2026-12-08.md"))
vim.bo.filetype = "markdown"
M.push("0123456789012345678901234567890123456789") -- 40 chars, the ceiling
check("a narrow note trims the tape to the lean line", vim.fn.strdisplaywidth(tape()), 18)
check("the trim is the tape's own ellipsis", vim.fn.strcharpart(tape(), 0, 1), "…")
check("the trim keeps the newest keys", tape():sub(-3), "789")

vim.o.columns = 120
check("a wide note keeps the full tape", vim.fn.strdisplaywidth(tape()), 40)
check("a wide note does not trim", vim.fn.strcharpart(tape(), 0, 1), "0")

vim.o.columns = 53
vim.bo.filetype = "lua"
check("other buffers keep the 40-char cap", vim.fn.strdisplaywidth(tape()), 40)

vim.o.columns = 120
vim.bo.filetype = "markdown"

vim.fn.delete(tmp, "rf")

print(failed == 0 and "\nAll pending-keys checks passed." or ("\n" .. failed .. " check(s) FAILED."))
os.exit(failed == 0 and 0 or 1)
