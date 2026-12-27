local ui = kiri.ui
local t = require("src.strings")

local M = {}

M.FOLDER = "/sdcard/Download"

-- What another app handed over to be saved, or nil when there is nothing.
function M.received()
  local opened = kiri.value(kiri.app.opened())
  if not opened then return nil end
  local files = {}
  for i, file in ipairs(opened.files) do
    files[i] = { uri = file.uri, name = (file.name:gsub("/", "_")) }
  end
  return files
end

local function trimmed(name)
  return name:match("^%s*(.-)%s*$")
end

function M.is_name(name)
  local text = trimmed(name)
  return text ~= "" and text ~= "." and text ~= ".." and not text:find("/", 1, true)
end

function M.can_save(files)
  for _, file in ipairs(files) do
    if not M.is_name(file.name) then return false end
  end
  return true
end

function M.request(files, folder)
  local named = {}
  for i, file in ipairs(files) do
    named[i] = { uri = file.uri, name = trimmed(file.name) }
  end
  return { op = "save", files = named, target = folder }
end

function M.render_bar(files, busy)
  local child
  if #files == 1 then
    child = ui.text_field {
      id = "save_name",
      label = t("file_name"),
      value = files[1].name,
      error = not M.is_name(files[1].name) and t("name_invalid") or nil,
    }
  else
    child = ui.note { text = t("saving_files", #files) }
  end
  return ui.bottom_bar {
    child = child,
    buttons = {
      ui.button { id = "save_cancel", label = t("cancel"), quiet = true },
      ui.button {
        id = "save_here",
        label = t("save_here"),
        enabled = M.can_save(files) and not busy,
      },
    },
  }
end

return M
