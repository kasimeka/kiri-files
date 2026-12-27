local ui = kiri.ui
local path_mod = require("src.path")
local t = require("src.strings")

local M = {}

-- What another app is told the file is; the kinds without one open here.
M.MIME_TYPES = {
  image = "image/*",
  audio = "audio/*",
  video = "video/*",
  pdf = "application/pdf",
  package = "application/vnd.android.package-archive",
  any = "*/*",
}

local KINDS = {
  { id = "text", icon = "outlined.description" },
  { id = "archive", icon = "outlined.folder_zip" },
  { id = "image", icon = "outlined.image" },
  { id = "audio", icon = "outlined.music_note" },
  { id = "video", icon = "outlined.movie" },
  { id = "pdf", icon = "outlined.library_books" },
  { id = "package", icon = "outlined.android" },
  { id = "any", icon = "outlined.insert_drive_file" },
}

---@param path string
function M.render_sheet(path)
  local rows = {}
  for i, kind in ipairs(KINDS) do
    rows[i] = ui.list_item {
      id = "open_as:" .. kind.id,
      headline = t("open_as_" .. kind.id),
      icon = kind.icon,
    }
  end
  return ui.bottom_sheet {
    id = "open_as_sheet",
    title = t("open_as_title", path_mod.basename(path)),
    content = ui.list { items = rows, spacing_dp = 6 },
  }
end

return M
