local ui = kiri.ui
local path_mod = require("src.path")
local t = require("src.strings")

local M = {}

local function count_lines(text)
  if not text or text == "" then
    return 0
  end
  local n = 1
  for _ in text:gmatch("\n") do
    n = n + 1
  end
  return n
end

function M.render_sheet(editor)
  local text = editor.text or ""
  local status = t("lines", count_lines(text))
  if editor.dirty then
    status = t("editor_unsaved", status)
  end

  return ui.bottom_sheet({
    id = "editor_sheet",
    title = path_mod.basename(editor.path),
    content = ui.column({
      children = {
        ui.note({ text = status }),
        -- Above the text, which takes all the height that is left.
        ui.button({
          id = "editor_save",
          label = t("editor_save"),
          enabled = editor.dirty == true,
        }),
        ui.text_field({
          id = "editor_text",
          value = text,
          label = t("editor_text"),
          single_line = false,
          monospace = true,
        }),
      },
    }),
  })
end

return M
