local ui = kiri.ui
local archives_mod = require("src.archives")
local browser_mod = require("src.browser")
local conflicts_mod = require("src.conflicts")
local editor_mod = require("src.editor")
local jobs_mod = require("src.jobs")
local open_as_mod = require("src.open_as")
local path_mod = require("src.path")
local prefs_mod = require("src.prefs")
local properties_mod = require("src.properties")
local saving_mod = require("src.saving")
local storage_mod = require("src.storage")
local t = require("src.strings")
local viewer_mod = require("src.viewer")

-- Folders that Back returns to, newest last.
local TRAIL_MAX = 64

-- What the screen shows is asked for under this name, so that a newer request ends the older one.
local SHOWN = "shown"

local function count_sel(sel)
  local n = 0
  for _, v in pairs(sel or {}) do
    if v then n = n + 1 end
  end
  return n
end

local function selected_paths(state)
  local out = {}
  for path, v in pairs(state.selected) do
    if v then out[#out + 1] = path end
  end
  table.sort(out)
  return out
end

-- Shows what search `id` finds until it is over or something else is to be shown.
local function follow_search(id)
  local function shown_page()
    return { search = id, offset = kiri.state().search_offset, limit = browser_mod.PAGE_ROWS }
  end
  for result in kiri.follow(kiri.files.found, shown_page) do
    local st = kiri.state()
    local running = result.ok and result.value.state == "running"
    st.refreshing = running
    st.failure = not result.ok and result.error.message
      or result.value.state == "failed" and result.value.message
      or nil
    -- What an earlier search found stays until this one has something to show.
    if result.ok and (result.value.total > 0 or not running) then
      local page = result.value
      st.page = { offset = page.offset, total = page.total, entries = page.items }
      -- The search field lies over the subtitle, where a folder says this.
      if page.truncated and not st.truncated then kiri.toast(t("first_files", page.total)) end
      st.truncated = page.truncated == true
    end
    kiri.commit(st)
  end
end

---@param state table
local function start_search(state)
  state.refreshing = true
  kiri.latest(SHOWN, function()
    local st = kiri.state()
    local result = kiri.files.search {
      path = st.path,
      query = st.search_query,
      show_hidden = st.hidden == "show",
    }
    st = kiri.state()
    if not result.ok then
      st.refreshing = false
      st.page = nil
      st.failure = result.error.message
      kiri.commit(st)
      return
    end
    st.search_id = result.value.search
    st.search_offset = 0
    st.truncated = false
    kiri.commit(st)
    follow_search(st.search_id)
  end)
end

local function stop_search(state)
  local id = state.search_id
  state.search_id = nil
  if not id then return end
  kiri.spawn(function()
    kiri.files.stop_search { search = id }
  end)
end

-- A profile may have been paused, made or deleted since.
local function load_storages()
  kiri.latest("storages", function()
    local storages = kiri.value(kiri.files.storages())
    if not storages then return end
    local st = kiri.state()
    st.storages = storages
    kiri.commit(st)
  end)
end

---@param state table
---@param opts { offset?: integer, refresh?: boolean, push_recent?: boolean }
local function load_page(state, opts)
  -- This ends the request before it, so a reading of the folder that it overtakes becomes its own.
  local refresh = opts.refresh == true or state.refreshing == true
  state.refreshing = refresh
  if refresh then load_storages() end
  local args =
    browser_mod.page_args(state, opts.offset or (state.page and state.page.offset) or 0, refresh)
  kiri.latest(SHOWN, function()
    local status = refresh and kiri.value(kiri.files.status()) or nil
    local system = refresh and kiri.value(kiri.files.system()) or nil
    local result = kiri.files.list(args)
    local st = kiri.state()
    st.refreshing = false
    if status then st.privileged = status.access == "privileged" end
    if system then
      st.root, st.system_writable = system.root == true, system.writable == true
    end
    if result.ok then
      local page = result.value
      st.page = { offset = page.offset, total = page.total, entries = page.items }
      st.truncated = page.truncated
      st.failure = nil
      if opts.push_recent then st.recents = prefs_mod.push_recent(st.recents, st.path) end
    else
      st.page = nil
      st.failure = result.error.message
    end
    kiri.commit(st)
  end)
end

-- After a change to the files: what is shown, as it is on the storage by then.
local function reload()
  local state = kiri.state()
  if browser_mod.searching(state) then
    start_search(state)
  else
    load_page(state, { refresh = true })
  end
end

local function change_search(state, query)
  if query == state.search_query then return end
  if query:match("%S") then
    if not browser_mod.searching(state) then state.page = nil end
    state.search_query = query
    start_search(state)
  else
    stop_search(state)
    state.search_query = ""
    state.page = nil
    load_page(state, { offset = 0 })
  end
end

local function show_folder(state, path)
  state.path = path
  state.page = nil
  state.failure = nil
  state.selected = {}
  stop_search(state)
  state.search_query = ""
  state.drawer_open = false
  state.fab_expanded = false
  load_page(state, { offset = 0, refresh = true, push_recent = true })
end

local function navigate_to(state, target_path)
  if not target_path or target_path == "" or target_path == state.path then
    state.drawer_open = false
    return
  end
  if #state.trail == TRAIL_MAX then table.remove(state.trail, 1) end
  state.trail[#state.trail + 1] = state.path
  show_folder(state, target_path)
end

-- What waits for a yes to the first change outside the user's own storage.
local waiting

-- Calls `go`, after a question when root is about to change one of `paths` where a mistake can break an app or Android.
local function guarded(state, paths, go)
  if state.root and not state.may_change_outside then
    for _, path in ipairs(paths) do
      if storage_mod.is_outside(path) then
        waiting = go
        state.dialog = { kind = "outside", path = path }
        return
      end
    end
  end
  go()
end

-- Runs one change to the folder shown, then reads it again; `done` is what to say when it worked.
local function change(state, run, args, done)
  guarded(state, { args.to or args.path }, function()
    kiri.spawn(function()
      local result = run(args)
      if not result.ok then
        kiri.toast(result.error.message)
      elseif done then
        kiri.toast(done)
      end
      reload()
    end)
  end)
end

local function set_system_writable(writable)
  kiri.spawn(function()
    local result = kiri.files.set_system_writable { writable = writable }
    if result.ok then
      kiri.toast(t(writable and "system_unlocked" or "system_locked"))
    else
      kiri.toast(result.error.message)
    end
    reload()
  end)
end

local function open_elsewhere(path, name, chooser, mime_type)
  local result =
    kiri.files.open_with { path = path, name = name, chooser = chooser, mime_type = mime_type }
  if not result.ok then
    kiri.toast(result.error.code == "unsupported" and t("no_app", name) or result.error.message)
  end
end

-- The rest of these open a file here and answer whether they could.

local function open_archive(path)
  local result = kiri.files.archive_entries { path = path, limit = archives_mod.ROWS_MAX }
  if result.ok then
    local st = kiri.state()
    st.archive = {
      path = path,
      format = result.value.format,
      entries = result.value.items,
      total = result.value.total,
    }
    kiri.commit(st)
  end
  return result.ok
end

local function open_editor(path)
  local text = kiri.value(kiri.files.read_text { path = path })
  if text then
    local st = kiri.state()
    st.editor = { path = path, text = text, dirty = false }
    kiri.commit(st)
  end
  return text ~= nil
end

local function save_text(path, text)
  kiri.spawn(function()
    local result = kiri.files.write_text { path = path, text = text }
    local st = kiri.state()
    if not result.ok then
      kiri.toast(result.error.message)
      return
    end
    if st.editor and st.editor.path == path then
      st.editor.dirty = st.editor.text ~= text
      if not st.editor.dirty and st.dialog and st.dialog.kind == "discard" then
        st.dialog = nil
        st.editor = nil
      end
    end
    kiri.toast(t("editor_saved"))
    kiri.commit(st)
    reload()
  end)
end

local function open_preview(path, as_text)
  local preview = kiri.value(kiri.files.preview { path = path, as_text = as_text })
  if not preview or preview.kind ~= "text" then return false end
  local st = kiri.state()
  st.dialog = {
    kind = "preview",
    title = path_mod.basename(path),
    path = path,
    text = preview.text,
    truncated = preview.truncated,
  }
  kiri.commit(st)
  return true
end

local function open_as(path, kind)
  if kind == "archive" then
    if not open_archive(path) then kiri.toast(t("not_archive", path_mod.basename(path))) end
  elseif kind == "text" then
    if not open_editor(path) and not open_preview(path, true) then
      kiri.toast(t("cannot_read", path_mod.basename(path)))
    end
  else
    open_elsewhere(path, path_mod.basename(path), true, open_as_mod.MIME_TYPES[kind])
  end
end

local function open_viewer(path)
  local st = kiri.state()
  local viewer = viewer_mod.open(st, path)
  if not viewer then return false end
  st.viewer = viewer
  kiri.commit(st)
  return true
end

local function open_file(entry, full)
  local name = entry.name
  if open_viewer(full) then return end
  if kiri.value(kiri.files.can_install { name = name }) then
    if kiri.files.install({ paths = { full } }).ok then
      kiri.open_extension("app-manager")
      return
    end
  end
  if entry.is_archive and open_archive(full) then return end
  if browser_mod.may_be_text(entry) and (open_editor(full) or open_preview(full)) then return end
  open_elsewhere(full, name, false)
end

local function follow_job(job_id, done)
  kiri.spawn(function()
    for result in kiri.follow(kiri.files.job, { job = job_id }) do
      local js = jobs_mod.from_result(result)
      local st = kiri.state()
      st.job_id = job_id
      st.job_state = js
      local tag = js.tag
      if tag == "Done" or tag == "Cancelled" or tag == "Idle" then
        st.job_id = nil
        st.job_state = jobs_mod.idle()
        st.conflict_apply_all = false
        if st.clipboard and st.clipboard.mode == "cut" and js.op == "move" then
          st.clipboard = nil
        end
        if tag == "Done" and js.op == "save" and js.changed_count > 0 then st.saving = nil end
        if tag == "Done" and done then
          kiri.toast(js.skipped_count > 0 and (t("done_skipped", done, js.skipped_count)) or done)
        end
      elseif tag == "Failed" then
        st.job_id = nil
        st.conflict_apply_all = false
      end
      kiri.commit(st)
    end
    reload()
  end)
end

local function start_job(state, request, done)
  local changed = { request.target }
  if request.op == "move" or request.op == "delete" then
    for _, path in ipairs(request.paths) do
      changed[#changed + 1] = path
    end
  end
  guarded(state, changed, function()
    kiri.spawn(function()
      local result = kiri.files.start(request)
      if result.ok then
        follow_job(result.value.job, done)
      else
        kiri.toast(result.error.message)
      end
    end)
  end)
end

-- An answer goes to whichever conflict the job waits at, so the one shown takes a single answer and is gone.
local function answer_conflict(state, action, scope)
  if state.job_state.tag ~= "Conflict" then return end
  local job_id = state.job_id
  state.job_state = jobs_mod.idle()
  kiri.spawn(function()
    kiri.files.resolve { job = job_id, action = action, scope = scope }
  end)
end

-- Shows the folder to save in, with what another app sent below it.
local function receive_files()
  kiri.spawn(function()
    local files = saving_mod.received()
    if not files then return end
    if #files == 0 then
      kiri.toast(t("nothing_to_save"))
      return
    end
    local st = kiri.state()
    st.saving = files
    st.viewer = nil
    navigate_to(st, saving_mod.FOLDER)
    kiri.commit(st)
  end)
end

local function init_async()
  kiri.spawn(function()
    local st = kiri.state()
    load_page(st, { refresh = true })
    kiri.commit(st)
  end)
end

local function build_dialog(state)
  local d = state.dialog
  if not d then return nil end
  if d.kind == "new_folder" then
    return ui.name_dialog {
      id = "name_dlg",
      title = t("new_folder"),
      label = t("new_folder_name"),
      confirm_label = t("create"),
    }
  elseif d.kind == "new_file" then
    return ui.name_dialog {
      id = "name_dlg",
      title = t("new_file"),
      label = t("new_file_name"),
      confirm_label = t("create"),
    }
  elseif d.kind == "rename" then
    return ui.name_dialog {
      id = "name_dlg",
      title = t("rename"),
      label = t("new_name"),
      initial = d.initial or "",
      confirm_label = t("rename"),
    }
  elseif d.kind == "compress" then
    return ui.name_dialog {
      id = "name_dlg",
      title = t("create_archive"),
      label = t("archive_name"),
      initial = "archive.zip",
      confirm_label = t("create"),
    }
  elseif d.kind == "confirm_delete" then
    return ui.confirm_dialog {
      id = "del_dlg",
      title = t("delete_title", #(d.paths or {})),
      message = t("delete_message"),
      confirm_label = t("delete"),
    }
  elseif d.kind == "outside" then
    return ui.confirm_dialog {
      id = "outside_dlg",
      title = t("outside_title"),
      message = t("outside_message", d.path),
      confirm_label = t("outside_confirm"),
    }
  elseif d.kind == "unlock_system" then
    return ui.confirm_dialog {
      id = "unlock_dlg",
      title = t("unlock_title"),
      message = t("unlock_message"),
      confirm_label = t("unlock_continue"),
    }
  elseif d.kind == "unlock_system_again" then
    return ui.confirm_dialog {
      id = "unlock_again_dlg",
      title = t("unlock_again_title"),
      message = t("unlock_again_message"),
      confirm_label = t("system_unlock"),
    }
  elseif d.kind == "discard" then
    return ui.confirm_dialog {
      id = "discard_dlg",
      title = t("discard_title"),
      message = t("discard_message", d.name),
      confirm_label = t("discard"),
    }
  elseif d.kind == "preview" then
    return ui.alert_dialog {
      id = "preview_dlg",
      title = d.title,
      message = t(d.truncated and "preview_start" or "preview_read_only"),
      confirm_label = t("done"),
      actions = { { id = "preview_open_with", label = t("open_with") } },
      content = ui.text { text = d.text, monospace = true, scrollable = true },
    }
  end
  return nil
end

local function build_top_bar(state, sel_count)
  if sel_count > 0 then
    local actions = {
      { id = "sel_copy", label = t("copy"), icon = "outlined.content_copy" },
      { id = "sel_cut", label = t("cut"), icon = "outlined.content_cut" },
      { id = "sel_delete", label = t("delete"), icon = "outlined.delete_outline" },
    }
    if sel_count == 1 then
      local entry = browser_mod.entry_at(state, selected_paths(state)[1])
      if not (entry and entry.directory) then
        actions[#actions + 1] =
          { id = "sel_open_with", label = t("open_with"), icon = "filled.open_in_new" }
        actions[#actions + 1] =
          { id = "sel_open_as", label = t("open_as"), icon = "outlined.insert_drive_file" }
      end
      if browser_mod.searching(state) then
        actions[#actions + 1] =
          { id = "sel_show", label = t("show_in_folder"), icon = "outlined.folder_open" }
      end
      actions[#actions + 1] =
        { id = "sel_rename", label = t("rename"), icon = "outlined.drive_file_rename_outline" }
      actions[#actions + 1] = { id = "sel_props", label = t("properties"), icon = "outlined.info" }
    end
    actions[#actions + 1] =
      { id = "sel_archive", label = t("compress"), icon = "outlined.folder_zip" }
    return nil,
      ui.selection_top_bar {
        count = sel_count,
        total = state.page and state.page.total or sel_count,
        close_id = "sel_close",
        select_all_id = "sel_all",
        actions = actions,
      }
  end

  local searching = browser_mod.searching(state)
  local hidden_switch =
    { id = "show_hidden", label = t("show_hidden"), checked = state.hidden == "show" }
  -- What is found comes nearest first, as it is found.
  local display_menu = searching and { id = "sort_menu", switches = { hidden_switch } }
    or {
      id = "sort_menu",
      selected_order = state.sort_key,
      orders = {
        { value = "name", label = t("sort_name") },
        { value = "modified", label = t("sort_modified") },
        { value = "size", label = t("sort_size") },
        { value = "extension", label = t("sort_extension") },
      },
      switches = {
        { id = "sort_asc", label = t("ascending"), checked = state.sort_order == "asc" },
        hidden_switch,
      },
    }

  local subtitle = state.path
  if state.truncated and state.page then
    subtitle = subtitle .. " · " .. t("first_files", state.page.total)
  end
  if state.privileged == false then subtitle = subtitle .. " · " .. t("local_access") end
  return ui.top_bar {
    title = path_mod.basename(state.path),
    subtitle = subtitle,
    navigation = "drawer",
    back_id = #state.trail > 0 and "back" or nil,
    refresh = true,
    refreshing = state.refreshing,
    -- One search per folder: going to another closes it.
    search_id = "search:" .. state.path,
    search_query = state.search_query,
    search_hint = t("search_hint"),
    display_menu = display_menu,
  },
    nil
end

local function build_fab_menu(state, sel_count)
  if sel_count > 0 or browser_mod.searching(state) then return nil end
  local items = {
    { id = "fab_new_folder", label = t("new_folder"), icon = "outlined.create_new_folder" },
    { id = "fab_new_file", label = t("new_file"), icon = "outlined.insert_drive_file" },
  }
  if state.clipboard and state.clipboard.paths and #state.clipboard.paths > 0 then
    items[#items + 1] = { id = "fab_paste", label = t("paste"), icon = "outlined.content_paste" }
  end
  return ui.fab_menu {
    id = "fab_menu",
    label = t("create"),
    icon = "filled.add",
    expanded = state.fab_expanded == true,
    items = items,
  }
end

return {
  init = function()
    -- Before anything can add to them, as every change stores the whole list.
    local kept = prefs_mod.load()
    init_async()
    receive_files()
    return {
      path = "/sdcard",
      trail = {},
      privileged = true,
      root = false,
      system_writable = false,
      may_change_outside = false,
      page = nil,
      refreshing = false,
      truncated = false,
      failure = nil,
      storages = storage_mod.default_storages(),
      bookmarks = kept.bookmarks,
      recents = kept.recents,
      drawer_open = false,
      fab_expanded = false,
      sort_key = kept.sort_key,
      sort_order = kept.sort_order,
      hidden = kept.hidden,
      search_query = "",
      search_id = nil,
      search_offset = 0,
      selected = {},
      clipboard = nil,
      dialog = nil,
      properties = nil,
      archive = nil,
      open_as = nil,
      editor = nil,
      viewer = nil,
      saving = nil,
      job_id = nil,
      job_state = jobs_mod.idle(),
      conflict_apply_all = false,
    }
  end,

  update = function(state, ev)
    if ev.type == "resume" then
      receive_files()
      if not browser_mod.searching(state) then load_page(state, { refresh = true }) end
      return state
    end

    if ev.type == "window" then
      if ev.id ~= browser_mod.list_id(state) then return state end
      if not browser_mod.searching(state) then
        load_page(state, { offset = ev.offset })
      elseif state.search_id then
        state.search_offset = ev.offset
        local id = state.search_id
        kiri.latest(SHOWN, function()
          follow_search(id)
        end)
      end
      return state
    end

    if ev.type == "change" then
      if ev.id == "search:" .. state.path then
        change_search(state, ev.value or "")
      elseif ev.id == "nav_drawer" then
        state.drawer_open = ev.value == true
      elseif ev.id == "fab_menu" then
        state.fab_expanded = ev.value == true
      elseif ev.id == "sort_menu" then
        state.sort_key = ev.value or "name"
        load_page(state, { offset = 0 })
        prefs_mod.save_sort(state.sort_key, state.sort_order)
      elseif ev.id == "sort_asc" then
        state.sort_order = (ev.value == true) and "asc" or "desc"
        load_page(state, { offset = 0 })
        prefs_mod.save_sort(state.sort_key, state.sort_order)
      elseif ev.id == "show_hidden" then
        state.hidden = (ev.value == true) and "show" or "hide"
        if browser_mod.searching(state) then
          start_search(state)
        else
          load_page(state, { offset = 0 })
        end
        prefs_mod.save_hidden(state.hidden)
      elseif ev.id == "conflict_apply_all" then
        state.conflict_apply_all = ev.value == true
      elseif ev.id == "save_name" and state.saving then
        state.saving[1].name = ev.value or ""
      elseif ev.id == "viewer" and state.viewer then
        state.viewer.index = math.max(1, math.min(ev.value, #state.viewer.pictures))
      elseif ev.id == "editor_text" and state.editor then
        state.editor.text = ev.value or ""
        state.editor.dirty = true
      elseif ev.id:sub(1, 9) == "prop_bit:" and state.properties then
        local key = ev.id:sub(10)
        state.properties.mode_bits = properties_mod.toggle_bit(state.properties.mode_bits, key)
      elseif ev.id == "name_dlg:confirm" then
        local text = (ev.value or ""):match("^%s*(.-)%s*$")
        local d = state.dialog
        state.dialog = nil
        if text:find("/", 1, true) then
          kiri.toast(t("name_slash"))
        elseif d and text ~= "" then
          local target = path_mod.join(state.path, text)
          if d.kind == "new_folder" then
            change(state, kiri.files.mkdir, { path = target })
          elseif d.kind == "new_file" then
            change(state, kiri.files.create_file, { path = target })
          elseif d.kind == "rename" and text ~= d.initial then
            change(
              state,
              kiri.files.rename,
              { from = d.from, to = path_mod.join(path_mod.parent(d.from), text) }
            )
          elseif d.kind == "compress" then
            local archive = path_mod.join(state.path, path_mod.ensure_archive(text))
            local format = archives_mod.format_for_ext(archive)
            start_job(
              state,
              { op = "archive", paths = d.paths, target = archive, format = format },
              t("archive_created")
            )
          end
        end
      end
      return state
    end

    if ev.type == "long_click" and ev.id:sub(1, 5) == "item:" then
      local path = ev.id:sub(6)
      state.selected[path] = not state.selected[path]
      return state
    end

    if ev.type == "click" then
      local id = ev.id
      if id == "refresh" then
        reload()
      elseif id == "back" then
        local previous = table.remove(state.trail)
        if previous then show_folder(state, previous) end
      elseif id == "bookmark_here" then
        local bookmarks, added = prefs_mod.toggle_bookmark(state.bookmarks, state.path)
        state.bookmarks = bookmarks
        if not added then kiri.toast(t("bookmark_full")) end
      elseif id:sub(1, 11) == "unbookmark:" then
        state.bookmarks = prefs_mod.toggle_bookmark(state.bookmarks, id:sub(12))
      elseif id:sub(1, 6) == "crumb:" then
        navigate_to(state, id:sub(7))
      elseif id:sub(1, 4) == "nav:" then
        navigate_to(state, id:sub(5))
      elseif id == "fab_new_folder" then
        state.dialog = { kind = "new_folder" }
      elseif id == "fab_new_file" then
        state.dialog = { kind = "new_file" }
      elseif id == "fab_paste" and state.clipboard then
        start_job(state, {
          op = state.clipboard.mode == "cut" and "move" or "copy",
          paths = state.clipboard.paths,
          target = state.path,
        })
      elseif id == "sel_close" then
        state.selected = {}
      elseif id == "sel_all" then
        if state.page and count_sel(state.selected) >= state.page.total then
          state.selected = {}
        else
          local path, search = state.path, state.search_id
          local args = browser_mod.view_args(state)
          kiri.spawn(function()
            local page = kiri.value(
              search and kiri.files.found_paths { search = search } or kiri.files.names(args)
            )
            local st = kiri.state()
            if not page or st.path ~= path or st.search_id ~= search then return end
            st.selected = {}
            for _, item in ipairs(page.items) do
              st.selected[search and item or path_mod.join(path, item)] = true
            end
            if #page.items < page.total then
              kiri.toast(t("selected_first", #page.items, page.total))
            end
            kiri.commit(st)
          end)
        end
      elseif id == "sel_copy" then
        local paths = selected_paths(state)
        if #paths > 0 then
          state.clipboard = { mode = "copy", paths = paths }
          state.selected = {}
          kiri.toast(t("copied", #paths))
        end
      elseif id == "sel_cut" then
        local paths = selected_paths(state)
        if #paths > 0 then
          state.clipboard = { mode = "cut", paths = paths }
          state.selected = {}
          kiri.toast(t("cut_done", #paths))
        end
      elseif id == "sel_rename" then
        local path = selected_paths(state)[1]
        if path then
          state.dialog = { kind = "rename", from = path, initial = path_mod.basename(path) }
          state.selected = {}
        end
      elseif id == "sel_show" then
        local path = selected_paths(state)[1]
        if path then
          local folder = path_mod.parent(path)
          if folder == state.path then
            show_folder(state, folder)
          else
            navigate_to(state, folder)
          end
        end
      elseif id == "sel_open_with" then
        local full = selected_paths(state)[1]
        if full then
          state.selected = {}
          kiri.spawn(function()
            open_elsewhere(full, path_mod.basename(full), true)
          end)
        end
      elseif id == "sel_open_as" then
        state.open_as = selected_paths(state)[1]
        state.selected = {}
      elseif id == "open_as_sheet:dismiss" then
        state.open_as = nil
      elseif id:sub(1, 8) == "open_as:" and state.open_as then
        local path, kind = state.open_as, id:sub(9)
        state.open_as = nil
        kiri.spawn(function()
          open_as(path, kind)
        end)
      elseif id == "preview_open_with" and state.dialog then
        local path, name = state.dialog.path, state.dialog.title
        state.dialog = nil
        kiri.spawn(function()
          open_elsewhere(path, name, true)
        end)
      elseif id == "viewer:close" then
        state.viewer = nil
      elseif id == "viewer_share" and state.viewer then
        local path = viewer_mod.path(state.viewer)
        kiri.spawn(function()
          local shared = kiri.files.share { paths = { path } }
          if not shared.ok then kiri.toast(shared.error.message) end
        end)
      elseif id == "viewer_open_with" and state.viewer then
        local path = viewer_mod.path(state.viewer)
        kiri.spawn(function()
          open_elsewhere(path, path_mod.basename(path), true)
        end)
      elseif id == "viewer_delete" and state.viewer then
        state.dialog = { kind = "confirm_delete", paths = { viewer_mod.path(state.viewer) } }
      elseif id == "save_cancel" then
        state.saving = nil
      elseif id == "save_here" and state.saving and saving_mod.can_save(state.saving) then
        start_job(state, saving_mod.request(state.saving, state.path), t("saved"))
      elseif id == "sel_props" then
        local full = selected_paths(state)[1]
        if full then
          state.selected = {}
          kiri.spawn(function()
            local result = kiri.files.stat { path = full }
            if result.ok then
              local st = kiri.state()
              st.properties = {
                path = full,
                entry = result.value,
                mode_bits = result.value.mode % 4096,
              }
              kiri.commit(st)
            else
              kiri.toast(result.error.message)
            end
          end)
        end
      elseif id == "prop_apply_mode" and state.properties then
        local target_path = state.properties.path
        local new_mode = state.properties.mode_bits
        state.properties = nil
        change(
          state,
          kiri.files.chmod,
          { path = target_path, mode = new_mode },
          t("permissions_updated")
        )
      elseif id == "sel_archive" then
        local paths = selected_paths(state)
        if #paths > 0 then
          state.dialog = { kind = "compress", paths = paths }
          state.selected = {}
        end
      elseif id == "archive_extract" and state.archive then
        local archive_path = state.archive.path
        local target_dir = path_mod.parent(archive_path)
        state.archive = nil
        start_job(
          state,
          { op = "extract", path = archive_path, target = target_dir },
          t("archive_extracted")
        )
      elseif id == "archive_sheet:dismiss" then
        state.archive = nil
      elseif id == "editor_save" and state.editor then
        local ed_path = state.editor.path
        local ed_text = state.editor.text or ""
        guarded(state, { ed_path }, function()
          save_text(ed_path, ed_text)
        end)
      elseif id == "editor_sheet:dismiss" and state.editor then
        if state.editor.dirty then
          state.dialog = { kind = "discard", name = path_mod.basename(state.editor.path) }
        else
          state.editor = nil
        end
      elseif id == "discard_dlg:confirm" then
        state.dialog = nil
        state.editor = nil
      elseif id == "prop_sheet:dismiss" then
        state.properties = nil
      elseif id:sub(1, 9) == "conflict:" then
        answer_conflict(state, id:sub(10), state.conflict_apply_all and "apply_all" or "this_item")
      elseif id == "conflict_sheet:dismiss" then
        answer_conflict(state, "skip", "this_item")
      elseif id == "sel_delete" then
        local paths = selected_paths(state)
        if #paths > 0 then state.dialog = { kind = "confirm_delete", paths = paths } end
      elseif id == "del_dlg:confirm" and state.dialog and state.dialog.paths then
        local paths = state.dialog.paths
        state.dialog = nil
        state.viewer = nil
        state.selected = {}
        start_job(state, { op = "delete", paths = paths })
      elseif id == "outside_dlg:confirm" and waiting then
        local go = waiting
        waiting = nil
        state.dialog = nil
        state.may_change_outside = true
        go()
      elseif id == "outside_dlg:dismiss" then
        waiting = nil
        state.dialog = nil
      elseif id == "system_lock" then
        state.drawer_open = false
        set_system_writable(false)
      elseif id == "system_unlock" then
        state.drawer_open = false
        state.dialog = { kind = "unlock_system" }
      elseif id == "unlock_dlg:confirm" then
        state.dialog = { kind = "unlock_system_again" }
      elseif id == "unlock_again_dlg:confirm" then
        state.dialog = nil
        set_system_writable(true)
      elseif id == "job_err_dlg:dismiss" or id == "job_err_dlg:confirm" then
        state.job_state = jobs_mod.idle()
      elseif
        id == "name_dlg:dismiss"
        or id == "del_dlg:dismiss"
        or id == "discard_dlg:dismiss"
        or id == "unlock_dlg:dismiss"
        or id == "unlock_again_dlg:dismiss"
        or id == "preview_dlg:dismiss"
        or id == "preview_dlg:confirm"
      then
        state.dialog = nil
      elseif id == "job_dlg:cancel" and state.job_id then
        local job_id = state.job_id
        kiri.spawn(function()
          kiri.files.cancel { job = job_id }
        end)
      elseif id:sub(1, 5) == "item:" then
        local full = id:sub(6)
        if count_sel(state.selected) > 0 then
          state.selected[full] = not state.selected[full]
        else
          local entry = browser_mod.entry_at(state, full)
          if entry then
            if entry.directory then
              navigate_to(state, full)
            else
              kiri.spawn(function()
                open_file(entry, full)
              end)
            end
          end
        end
      end
    end

    return state
  end,

  view = function(state)
    local sel_count = count_sel(state.selected)
    local top_bar, sel_top_bar = build_top_bar(state, sel_count)
    local dialog = build_dialog(state) or jobs_mod.render_progress(state.job_state)
    local sheet = nil
    local jtag = state.job_state.tag
    if jtag == "Conflict" then
      sheet = conflicts_mod.render_dialog(state.job_state, state.conflict_apply_all)
    elseif state.editor and not (state.dialog and state.dialog.kind == "discard") then
      -- Android has already moved a sheet out of sight when it says that it was dismissed, so it goes for as long as
      -- the question is open and comes back as a new one.
      sheet = editor_mod.render_sheet(state.editor)
    elseif state.archive then
      sheet = archives_mod.render_sheet(state.archive)
    elseif state.open_as then
      sheet = open_as_mod.render_sheet(state.open_as)
    elseif state.properties then
      sheet = properties_mod.render_sheet(state.properties)
    end

    return ui.screen {
      top_bar = top_bar,
      selection_top_bar = sel_top_bar,
      breadcrumbs = ui.breadcrumbs { items = path_mod.breadcrumbs(state.path) },
      body = browser_mod.render_body(state, sel_count),
      fab_menu = build_fab_menu(state, sel_count),
      drawer = storage_mod.build_drawer(state),
      dialog = dialog,
      sheet = sheet,
      viewer = state.viewer and viewer_mod.render(state.viewer) or nil,
      bottom_bar = state.saving and saving_mod.render_bar(state.saving, state.job_id ~= nil) or nil,
    }
  end,
}
