local ui = kiri.ui
local browser_mod = require("src.browser")
local t = require("src.strings")

local M = {}

local function is_picture(entry)
  return entry.kind == "image" and entry.thumbnail ~= nil
end

-- The pictures among the files shown, at the one in `path`; nil when that is none.
function M.open(state, path)
  local pictures, index = {}, nil
  for _, entry in ipairs(state.page and state.page.entries or {}) do
    if is_picture(entry) then
      local full = browser_mod.path_of(state, entry)
      pictures[#pictures + 1] = { path = full, source = entry.thumbnail, title = entry.name }
      if full == path then index = #pictures end
    end
  end
  return index and { pictures = pictures, index = index } or nil
end

function M.path(viewer)
  return viewer.pictures[viewer.index].path
end

function M.render(viewer)
  return ui.image_viewer {
    id = "viewer",
    pictures = viewer.pictures,
    index = viewer.index,
    actions = {
      { id = "viewer_share", label = t("share"), icon = "outlined.share" },
      { id = "viewer_open_with", label = t("open_with"), icon = "filled.open_in_new" },
      { id = "viewer_delete", label = t("delete"), icon = "outlined.delete_outline" },
    },
  }
end

return M
