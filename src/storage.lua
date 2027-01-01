local path_mod = require("src.path")
local prefs_mod = require("src.prefs")
local t = require("src.strings")

local M = {}

local DEFAULT_STORAGES = {
  { path = "/sdcard", kind = "internal" },
  { path = "/sdcard/Android/data", kind = "app_data" },
  { path = "/sdcard/Android/obb", kind = "app_obb" },
  { path = "/data/local/tmp", kind = "tmp" },
  { path = "/system", kind = "system" },
  { path = "/", kind = "root" },
}

local function storage_icon(kind)
  if kind == "internal" then
    return "outlined.phone_android"
  elseif kind == "app_data" or kind == "app_obb" then
    return "outlined.android"
  elseif kind == "tmp" then
    return "outlined.terminal"
  elseif kind == "system" then
    return "outlined.shield"
  elseif kind == "profile" then
    return "outlined.work_outline"
  end
  return "outlined.folder_open"
end

local function storage_label(storage)
  if storage.kind ~= "profile" then return t("storage_" .. storage.kind) end
  local label = storage.label or t("storage_profile")
  return storage.paused and t("storage_paused", label) or label
end

-- Whether `path` is in a work profile that is paused.
function M.is_paused(storages, path)
  for _, storage in ipairs(storages or {}) do
    if storage.paused and (path .. "/"):sub(1, #storage.path + 1) == storage.path .. "/" then
      return true
    end
  end
  return false
end

-- Whether `path` lies outside what the user keeps files in.
function M.is_outside(path)
  for _, root in ipairs { "/sdcard", "/storage", "/data/local/tmp" } do
    if path == root or path:sub(1, #root + 1) == root .. "/" then return false end
  end
  return true
end

function M.default_storages()
  return DEFAULT_STORAGES
end

function M.build_drawer(state)
  local storages = state.storages or DEFAULT_STORAGES
  local storage_items = {}
  for _, s in ipairs(storages) do
    storage_items[#storage_items + 1] = {
      id = "nav:" .. s.path,
      label = storage_label(s),
      icon = storage_icon(s.kind),
      selected = state.path == s.path,
    }
  end

  local sections = {
    { title = t("storages"), items = storage_items },
  }

  local bm_items = {}
  for _, p in ipairs(state.bookmarks) do
    bm_items[#bm_items + 1] = {
      id = "nav:" .. p,
      label = path_mod.basename(p),
      icon = "outlined.bookmark_border",
      selected = state.path == p,
      action = { id = "unbookmark:" .. p, label = t("bookmark_remove"), icon = "filled.close" },
    }
  end
  if not prefs_mod.has_bookmark(state.bookmarks, state.path) then
    bm_items[#bm_items + 1] = {
      id = "bookmark_here",
      label = t("bookmark_add", path_mod.basename(state.path)),
      icon = "outlined.bookmark_add",
    }
  end
  sections[#sections + 1] = { title = t("bookmarks"), items = bm_items }

  local recents = state.recents or {}
  if #recents > 0 then
    local rec_items = {}
    for i = 1, math.min(#recents, 6) do
      local p = recents[i]
      rec_items[#rec_items + 1] = {
        id = "nav:" .. p,
        label = path_mod.basename(p),
        icon = "outlined.history",
        selected = state.path == p,
      }
    end
    sections[#sections + 1] = { title = t("recent"), items = rec_items }
  end

  if state.root then
    local id = state.system_writable and "system_lock" or "system_unlock"
    local item = { id = id, label = t(id), icon = "outlined.shield", selected = false }
    sections[#sections + 1] = { title = t("storage_system"), items = { item } }
  end

  return kiri.ui.drawer {
    id = "nav_drawer",
    open = state.drawer_open == true,
    title = t("files"),
    sections = sections,
  }
end

return M
