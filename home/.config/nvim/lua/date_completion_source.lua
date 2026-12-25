--- Blink.cmp source providing literal date/time/datetime items using os.date.
--- Replaces the typed keyword via an explicit textEdit range so '-' and ':' in
--- timestamps never go through snippet-variable or keyword-guessing logic.
local source = {}

function source.new()
  return setmetatable({}, { __index = source })
end

local function items()
  return {
    {
      label = "date",
      filterText = "date",
      kind = require("blink.cmp.types").CompletionItemKind.Text,
      insertTextFormat = vim.lsp.protocol.InsertTextFormat.PlainText,
      textEdit = { newText = os.date("%Y-%m-%d") },
    },
    {
      label = "time",
      filterText = "time",
      kind = require("blink.cmp.types").CompletionItemKind.Text,
      insertTextFormat = vim.lsp.protocol.InsertTextFormat.PlainText,
      textEdit = { newText = os.date("%H:%M") },
    },
    {
      label = "datetime",
      filterText = "datetime",
      kind = require("blink.cmp.types").CompletionItemKind.Text,
      insertTextFormat = vim.lsp.protocol.InsertTextFormat.PlainText,
      textEdit = { newText = os.date("%Y-%m-%d %H:%M") },
    },
  }
end

function source:get_completions(ctx, callback)
  local cur_line, cur_col = unpack(ctx.cursor)
  local start_char = (ctx.bounds and ctx.bounds.start_col or cur_col) - 1
  local range = {
    start = { line = cur_line - 1, character = start_char },
    ["end"] = { line = cur_line - 1, character = cur_col },
  }
  local list = items()
  for _, item in ipairs(list) do
    item.textEdit.range = vim.deepcopy(range)
  end
  callback({
    is_incomplete_forward = false,
    is_incomplete_backward = false,
    items = list,
  })
end

return source
