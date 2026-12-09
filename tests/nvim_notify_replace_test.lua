-- Regression test for the nvim-notify `replace` fallback (patch
-- nvim-notify-replace-closed.patch). Run via ./smoke.sh at the repo root, or:
--   nvim --headless -u NONE -i NONE -l tests/nvim_notify_replace_test.lua
--
-- The reported bug: a pomo.nvim timer shows its countdown as one sticky
-- notification and re-sends it every second with `replace = <that record>`.
-- Closing the tab that hosted the timer closed the notification, after which
-- nvim-notify dropped every update with "No matching notification found to
-- replace" -- once per second. Wired the way this config wires it
-- (`vim.notify` is nvim-notify, `merge_duplicates = false`), each of those
-- errors became another popup and another sound.
--
-- The contract asserted here is the user-visible one: after the timer's tab is
-- closed, no replace error is raised and a notification still shows the
-- remaining time. Unpatched, both assertions fail.

local lazy = (vim.env.XDG_DATA_HOME or (vim.env.HOME .. "/.local/share")) .. "/nvim/lazy"
for _, plugin in ipairs({ "pomo.nvim", "nvim-notify" }) do
  if vim.fn.isdirectory(lazy .. "/" .. plugin) == 0 then
    print(("SKIP  %s is not installed at %s"):format(plugin, lazy))
    os.exit(0)
  end
  vim.opt.runtimepath:append(lazy .. "/" .. plugin)
end

local notify = require("notify")
notify.setup({
  render = "wrapped-compact",
  stages = "fade_in_slide_out",
  timeout = 5000,
  merge_duplicates = false,
  max_width = 50,
  max_height = 10,
})

local failed = 0
local function check(what, ok, detail)
  if not ok then
    failed = failed + 1
    print(("FAIL  %s%s"):format(what, detail and ("\n        " .. detail) or ""))
  else
    print("ok    " .. what)
  end
end

local errors = 0
local ticks = 0
local orig = notify.notify
notify.notify = function(msg, level, opts)
  local s = tostring(msg or "")
  if s:find("No matching notification found to replace", 1, true) then
    errors = errors + 1
  elseif s:find("left...", 1, true) then
    ticks = ticks + 1
  end
  return orig(msg, level, opts)
end
-- Exactly the config's wiring: vim.notify re-enters nvim-notify.
vim.notify = notify.notify

require("pomo").setup({
  update_interval = 1000,
  notifiers = {
    { name = "Default", opts = { sticky = true, title_icon = "T", text_icon = "t" } },
  },
  timers = {},
  sessions = {},
})
require("pomo").start_timer(60, { name = "probe" })

vim.wait(1500)
check("the timer ticked before the tab closed", ticks > 0, ("ticks=%d"):format(ticks))

-- Move away, then close the tab that hosts the notification float.
vim.cmd("tabnew")
vim.cmd("tabclose 1")
vim.wait(2500)

check("ticks continue after the tab closed", ticks > 1, ("ticks=%d"):format(ticks))
check("no replace error was raised", errors == 0, ("errors=%d"):format(errors))

-- The countdown must be on screen somewhere: the pushed fallback notification
-- renders into a fresh valid buffer.
local shown = false
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "notify" then
    for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if line:find("left...", 1, true) then
        shown = true
      end
    end
  end
end
check("the countdown is shown again", shown)

print(("-- %s"):format(failed == 0 and "all checks passed" or (failed .. " check(s) failed")))
os.exit(failed == 0 and 0 or 1)
