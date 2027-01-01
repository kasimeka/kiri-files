local ui = kiri.ui
local path_mod = require("src.path")
local storage_mod = require("src.storage")
local t = require("src.strings")

local M = {}

M.PAGE_ROWS = 256

-- Read here although their type is not `text/`.
local TEXT_MIMES = {
  ["*/*"] = true,
  ["application/json"] = true,
  ["application/xml"] = true,
  ["application/javascript"] = true,
  ["application/x-sh"] = true,
  ["application/sql"] = true,
  ["application/x-yaml"] = true,
}

-- What the folder shows of its files and in which order; the host works it out, since only it holds them all.
function M.view_args(state)
  return {
    path = state.path,
    sort = state.sort_key,
    order = state.sort_order == "desc" and "descending" or "ascending",
    show_hidden = state.hidden == "show",
  }
end

function M.page_args(state, offset, refresh)
  local args = M.view_args(state)
  args.offset = offset
  args.limit = M.PAGE_ROWS
  args.refresh = refresh
  return args
end

-- One list, and one scroll position, per folder and way of showing it.
function M.list_id(state)
  return table.concat(
    { state.path, state.sort_key, state.sort_order, state.hidden, state.search_query },
    "\n"
  )
end

function M.searching(state)
  return state.search_query ~= ""
end

-- What is found lies in the folder searched or below it; a listing has the folder shown.
function M.path_of(state, entry)
  return path_mod.join(entry.folder or state.path, entry.name)
end

function M.entry_at(state, path)
  for _, e in ipairs(state.page and state.page.entries or {}) do
    if M.path_of(state, e) == path then return e end
  end
  return nil
end

function M.may_be_text(entry)
  local mime = entry.mime or "*/*"
  return entry.kind == "code" or mime:sub(1, 5) == "text/" or TEXT_MIMES[mime] == true
end

local function entry_subtitle(state, e)
  local base = e.detail or ""
  if M.searching(state) and e.folder and e.folder ~= state.path then
    local below = state.path == "/" and e.folder:sub(2) or e.folder:sub(#state.path + 2)
    base = base ~= "" and (below .. " · " .. base) or below
  end
  if e.entry_kind == "symlink" and e.symlink_target then
    return "-> " .. e.symlink_target .. (base ~= "" and (" · " .. base) or "")
  end
  if e.mode_symbolic and e.mode_symbolic ~= "" then
    return base ~= "" and (base .. " · " .. e.mode_symbolic) or e.mode_symbolic
  end
  return base
end

function M.render_body(state, sel_count)
  if state.failure then
    return ui.error_card {
      message = storage_mod.is_paused(state.storages, state.path) and t("is_paused")
        or state.failure,
      action_id = "refresh",
      action_label = t("try_again"),
    }
  end

  local page = state.page
  if not page then return ui.loading {} end

  if page.total == 0 then
    return ui.empty { text = t(M.searching(state) and "no_matches" or "empty_folder") }
  end

  local rows = {}
  for i, e in ipairs(page.entries) do
    local path = M.path_of(state, e)
    local selected = state.selected[path] == true
    rows[i] = ui.list_item {
      id = "item:" .. path,
      headline = e.name,
      supporting = entry_subtitle(state, e),
      max_lines = 1,
      icon = e.icon or (e.directory and "outlined.folder" or "outlined.insert_drive_file"),
      thumbnail = e.thumbnail,
      selected = selected,
      checkbox_checked = sel_count > 0 and selected or nil,
      on_long_click_id = "item:" .. path,
    }
  end

  return ui.paged_list {
    id = M.list_id(state),
    total = page.total,
    offset = page.offset,
    items = rows,
  }
end

return M
