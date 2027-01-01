local UNDER_ROOT = {
  system = function()
    return { writable = false, root = true }
  end,
}

local archives_mod = require("src.archives")
local conflicts_mod = require("src.conflicts")
local editor_mod = require("src.editor")
local ext = require("init")
local files_strings = require("src.strings.en")
local jobs_mod = require("src.jobs")
local path_mod = require("src.path")
local prefs_mod = require("src.prefs")
local properties_mod = require("src.properties")

local RUNNING = {
  state = "running",
  op = "copy",
  done_count = 0,
  total_count = 2,
  bytes_done = 0,
  current_name = "a",
}
local FOLDER_NAMES = { "Docs", "notes.txt" }
local NOTE = { name = "note.txt", folder = "/sdcard", detail = "3 kB", mime = "text/plain" }
local DEEP_NOTES = { name = "notes", folder = "/sdcard/Docs/old", directory = true }

-- One function that keeps the host call it is made in waiting, and one that lets that call go on.
local function hold()
  local waiting ---@type thread?
  return function()
    waiting = coroutine.running()
    coroutine.yield()
  end, function()
    assert(coroutine.resume(assert(waiting)))
  end
end

-- Mounts the extension over a host whose every folder has 9,000 files and hands over `names` of them.
local function with_folders(t, fn, names, overrides)
  local calls = { list = {}, open_with = {} }
  local entries = {}
  for i, name in ipairs(names or FOLDER_NAMES) do
    entries[i] = {
      name = name,
      directory = name == "Docs",
      mime = name:match("png$") and "image/png" or "text/plain",
    }
  end
  t.with_host(function(namespace, name, args)
    if namespace ~= "files" then
      return nil
    elseif overrides and overrides[name] then
      return overrides[name](args)
    elseif name == "status" then
      return { access = "local" }
    elseif name == "list" then
      calls.list[#calls.list + 1] = args
      return { offset = args.offset, total = 9000, items = entries, truncated = false }
    elseif name == "names" then
      return { items = { "Docs", "far.txt", "notes.txt" }, offset = 0, total = 9000 }
    elseif name == "open_with" then
      calls.open_with[#calls.open_with + 1] = args
      return t.fail("unsupported")
    elseif name == "read_text" then
      return "hello"
    end
    calls[name] = args
    return nil
  end, function(host)
    host.mount(ext)
    fn(host, calls)
  end)
end

-- As `with_folders`, after a search of /sdcard that has found two files.
local function with_search(t, fn, overrides)
  local answers = {
    search = function()
      return { search = 7 }
    end,
    found = function(args)
      return {
        state = "done",
        truncated = false,
        offset = args.offset,
        total = 2,
        items = { NOTE, DEEP_NOTES },
      }
    end,
  }
  for name, answer in pairs(overrides) do
    answers[name] = answer
  end
  with_folders(t, function(host, calls)
    host.send(ext, { type = "change", id = host.view(ext).top_bar.search_id, value = "note" })
    fn(host, calls)
  end, nil, answers)
end

-- Mounts the extension as another app opens it with `received`, over jobs that end at once.
local function with_saving(t, received, fn)
  local calls = {}
  t.with_host(function(namespace, name, args)
    local path = namespace .. "." .. name
    if path == "app.opened" then
      return { action = "share", files = received, refused = {} }
    elseif path == "files.list" then
      return { offset = 0, total = 0, items = {}, truncated = false }
    elseif path == "files.status" then
      return { access = "local" }
    elseif path == "files.start" then
      calls.start = args
      return { job = 1 }
    elseif path == "files.job" then
      return { state = "done", op = "save", changed_count = #received, skipped_count = 0 }
    end
    return nil
  end, function(host)
    host.mount(ext)
    fn(host, calls)
  end)
end

-- Taps a package, on a phone whose App manager can or cannot install it.
local function with_package(t, can_install, fn)
  with_folders(
    t,
    function(host, calls)
      host.send(ext, { type = "click", id = "item:/sdcard/app.apk" })
      fn(host, calls)
    end,
    nil,
    {
      can_install = function()
        return can_install
      end,
      list = function(args)
        local package =
          { name = "app.apk", kind = "package", mime = "application/vnd.android.package-archive" }
        return { offset = args.offset, total = 1, items = { package }, truncated = false }
      end,
    }
  )
end

-- The drawer's items by id, whichever section they are in.
local function drawer_items(host)
  local items = {}
  for _, section in ipairs(host.view(ext).drawer.sections) do
    for _, item in ipairs(section.items) do
      items[item.id] = item
    end
  end
  return items
end

return {
  ["a work profile's storage is listed by its name"] = function(t)
    local work = { path = "/storage/emulated/10", kind = "profile", label = "Work", user_id = 10 }
    local resting = {
      path = "/storage/emulated/11",
      kind = "profile",
      label = "Lab",
      user_id = 11,
      paused = true,
    }
    with_folders(
      t,
      function(host, calls)
        local items = drawer_items(host)
        t.eq(items["nav:/storage/emulated/10"].label, "Work")
        t.eq(items["nav:/storage/emulated/11"].label, "Lab (paused)")
        host.send(ext, { type = "click", id = "nav:/storage/emulated/10" })
        t.eq(calls.list[#calls.list].path, "/storage/emulated/10")
      end,
      nil,
      {
        storages = function()
          return { work, resting }
        end,
      }
    )
  end,

  ["a folder that fails is paused only while its profile is"] = function(t)
    local is_paused = true
    with_folders(
      t,
      function(host)
        host.send(ext, { type = "click", id = "nav:/storage/emulated/10" })
        t.eq(host.view(ext).body.message, files_strings.is_paused)
        is_paused = false
        host.send(ext, { type = "resume" })
        t.eq(host.view(ext).body.message, "closed")
        t.eq(drawer_items(host)["nav:/storage/emulated/10"].label, "Work")
      end,
      nil,
      {
        list = function()
          return t.fail("denied", "closed")
        end,
        storages = function()
          local work = { path = "/storage/emulated/10", kind = "profile", label = "Work" }
          work.user_id, work.paused = 10, is_paused
          return { work }
        end,
      }
    )
  end,

  ["root asks once before it changes what is not the user's storage"] = function(t)
    with_folders(t, function(host, calls)
      local function make(name)
        host.send(ext, { type = "click", id = "fab_new_folder" })
        host.send(ext, { type = "change", id = "name_dlg:confirm", value = name })
      end
      make("in_storage")
      t.eq(calls.mkdir.path, "/sdcard/in_storage")
      host.send(ext, { type = "click", id = "crumb:/" })
      make("one")
      t.eq(host.view(ext).dialog.id, "outside_dlg")
      t.eq(calls.mkdir.path, "/sdcard/in_storage")
      host.send(ext, { type = "click", id = "outside_dlg:confirm" })
      t.eq(calls.mkdir.path, "/one")
      make("two")
      t.eq(calls.mkdir.path, "/two")
    end, nil, UNDER_ROOT)
  end,

  ["the system is made writable after two questions"] = function(t)
    with_folders(t, function(host, calls)
      host.send(ext, { type = "click", id = "system_unlock" })
      t.eq(host.view(ext).dialog.id, "unlock_dlg")
      host.send(ext, { type = "click", id = "unlock_dlg:confirm" })
      t.eq(host.view(ext).dialog.id, "unlock_again_dlg")
      t.eq(calls.set_system_writable, nil)
      host.send(ext, { type = "click", id = "unlock_again_dlg:confirm" })
      t.deep_eq(calls.set_system_writable, { writable = true })
      t.eq(host.view(ext).dialog, nil)
    end, nil, UNDER_ROOT)
  end,

  ["the drawer bookmarks the folder shown and removes a bookmark"] = function(t)
    with_folders(t, function(host)
      t.eq(host.view(ext).top_bar.navigation, "drawer")
      host.send(ext, { type = "click", id = "bookmark_here" })
      local items = drawer_items(host)
      t.eq(items.bookmark_here, nil)
      t.eq(items["nav:/sdcard"].action.id, "unbookmark:/sdcard")
      host.send(ext, { type = "click", id = "unbookmark:/sdcard" })
      t.eq(drawer_items(host).bookmark_here.label, "Bookmark sdcard")
    end)
  end,

  ["path helpers handle join, basename, extensions, and breadcrumbs"] = function(t)
    t.eq(path_mod.join("/sdcard", "a.txt"), "/sdcard/a.txt")
    t.eq(path_mod.join("/sdcard/", "a.txt"), "/sdcard/a.txt")
    t.eq(path_mod.basename("/sdcard/Download/"), "Download")
    t.eq(path_mod.basename("/"), "/")
    t.eq(path_mod.extension_of("archive.TAR.GZ"), "tar.gz")
    t.eq(path_mod.extension_of("photo.JPG"), "jpg")
    t.eq(path_mod.extension_of(".hidden"), "")
    t.eq(path_mod.ensure_archive("backup"), "backup.zip")
    t.eq(path_mod.ensure_archive("backup.ZIP"), "backup.ZIP")
    t.eq(path_mod.ensure_archive("backup.tar.gz"), "backup.tar.gz")
    local crumbs = path_mod.breadcrumbs("/sdcard/Download")
    t.eq(#crumbs, 3)
    t.eq(crumbs[1].id, "crumb:/")
    t.eq(crumbs[3].id, "crumb:/sdcard/Download")
    t.eq(crumbs[3].label, "Download")
  end,

  ["prefs bookmarks and recents dedupe and enforce bounds"] = function(t)
    t.with_host(function()
      return nil
    end, function(host)
      local bm = {}
      local added
      bm, added = prefs_mod.toggle_bookmark(bm, "/sdcard/A")
      host.flush()
      t.truthy(added)
      t.truthy(prefs_mod.has_bookmark(bm, "/sdcard/A"))
      bm, added = prefs_mod.toggle_bookmark(bm, "/sdcard/A")
      host.flush()
      t.falsy(added)
      t.eq(#bm, 0)

      local rec = {}
      for i = 1, 25 do
        rec = prefs_mod.push_recent(rec, "/sdcard/d" .. i)
      end
      host.flush()
      t.eq(#rec, prefs_mod.RECENTS_MAX)
      t.eq(rec[1], "/sdcard/d25")
    end)
  end,

  ["jobs state union maps all host states and properties toggle POSIX bits"] = function(t)
    local function tag_of(state)
      return jobs_mod.from_result({ ok = true, value = state }).tag
    end
    local ran = { op = "copy", changed_count = 2, skipped_count = 0 }
    t.eq(
      jobs_mod.from_result({ ok = false, error = { code = "not_found", message = "" } }).tag,
      "Idle"
    )
    t.eq(tag_of(RUNNING), "Running")
    t.eq(
      tag_of {
        state = "conflict",
        op = "move",
        source = "/a",
        target = "/b",
        kind = "file_on_file",
        can_merge = true,
      },
      "Conflict"
    )
    for state, tag in pairs { done = "Done", cancelled = "Cancelled" } do
      ran.state = state
      t.eq(tag_of(ran), tag)
    end
    t.eq(tag_of { state = "failed", op = "copy", message = "denied" }, "Failed")

    local mode = 420 -- 0644
    t.eq(properties_mod.octal_of(mode), "0644")
    mode = properties_mod.toggle_bit(mode, "ox")
    t.eq(properties_mod.octal_of(mode), "0744")
    mode = properties_mod.toggle_bit(mode, "ox")
    t.eq(properties_mod.octal_of(mode), "0644")
  end,

  ["a folder shows its page as plain rows with no card around any"] = function(t)
    with_folders(t, function(host)
      local screen = host.view(ext)
      t.truthy(screen.top_bar.subtitle:find("Local", 1, true) ~= nil)
      t.eq(screen.body.type, "paged_list")
      t.eq(screen.body.total, 9000)
      t.eq(screen.body.offset, 0)
      for _, row in ipairs(screen.body.items) do
        t.eq(row.type, "list_item")
      end
    end)
  end,

  ["scrolling a long folder loads the window asked for and keeps no other row"] = function(t)
    with_folders(t, function(host, calls)
      local id = host.view(ext).body.id
      host.send(ext, { type = "window", id = id, offset = 4000, limit = 256 })
      local body = host.view(ext).body
      t.eq(calls.list[#calls.list].offset, 4000)
      t.falsy(calls.list[#calls.list].refresh)
      t.eq(body.offset, 4000)
      t.eq(#body.items, 2)

      host.send(ext, { type = "window", id = "another folder's list", offset = 10, limit = 256 })
      t.eq(calls.list[#calls.list].offset, 4000)
    end)
  end,

  ["back retraces the folders visited and then leaves"] = function(t)
    with_folders(t, function(host)
      t.eq(host.view(ext).top_bar.back_id, nil)
      host.send(ext, { type = "click", id = "item:/sdcard/Docs" })
      host.send(ext, { type = "click", id = "nav:/system" })
      t.eq(host.get_state().path, "/system")
      host.send(ext, { type = "click", id = host.view(ext).top_bar.back_id })
      t.eq(host.get_state().path, "/sdcard/Docs")
      host.send(ext, { type = "click", id = host.view(ext).top_bar.back_id })
      t.eq(host.get_state().path, "/sdcard")
      t.eq(host.view(ext).top_bar.back_id, nil)
    end)
  end,

  ["order and hidden files are asked of the host"] = function(t)
    with_folders(t, function(host, calls)
      host.send(ext, { type = "change", id = "sort_menu", value = "size" })
      host.send(ext, { type = "change", id = "sort_asc", value = false })
      host.send(ext, { type = "change", id = "show_hidden", value = true })
      local args = calls.list[#calls.list]
      t.eq(args.sort, "size")
      t.eq(args.order, "descending")
      t.eq(args.show_hidden, true)
    end)
  end,

  ["a search shows what it has found until it is over, and where each file lies"] = function(t)
    local asked = {}
    local answers = {
      { state = "running", total = 0, items = {} },
      { state = "running", total = 1, items = { NOTE } },
      { state = "done", truncated = false, total = 2, items = { NOTE, DEEP_NOTES } },
    }
    local overrides = {
      search = function(args)
        asked.search = args
        return { search = 7 }
      end,
      found = function(args)
        asked[#asked + 1] = args
        local answer = answers[math.min(#asked, #answers)]
        answer.offset = args.offset
        return answer.state == "running" and t.more(answer) or answer
      end,
    }
    with_folders(t, function(host)
      host.send(ext, { type = "change", id = host.view(ext).top_bar.search_id, value = "note" })
      t.deep_eq(asked.search, { path = "/sdcard", query = "note", show_hidden = false })
      t.eq(#asked, 3)
      t.eq(asked[1].search, 7)
      local screen = host.view(ext)
      t.eq(screen.top_bar.refreshing, false)
      t.eq(screen.fab_menu, nil)
      t.eq(screen.body.total, 2)
      t.eq(screen.body.items[1].supporting, "3 kB")
      t.eq(screen.body.items[2].supporting, "Docs/old")

      host.send(ext, { type = "window", id = screen.body.id, offset = 1 })
      t.eq(asked[4].offset, 1)
    end, nil, overrides)
  end,

  ["what is found is opened, renamed and shown where it lies"] = function(t)
    local renamed = nil
    with_search(t, function(host)
      host.send(ext, { type = "long_click", id = "item:/sdcard/Docs/old/notes" })
      host.send(ext, { type = "click", id = "sel_rename" })
      host.send(ext, { type = "change", id = "name_dlg:confirm", value = "kept" })
      t.deep_eq(renamed, { from = "/sdcard/Docs/old/notes", to = "/sdcard/Docs/old/kept" })

      host.send(ext, { type = "long_click", id = "item:/sdcard/Docs/old/notes" })
      host.send(ext, { type = "click", id = "sel_show" })
      t.eq(host.get_state().path, "/sdcard/Docs/old")
      t.eq(host.view(ext).top_bar.search_query, "")
    end, {
      rename = function(args)
        renamed = args
      end,
    })
  end,

  ["leaving a search ends it"] = function(t)
    local stopped = {}
    local overrides = {
      stop_search = function(args)
        stopped[#stopped + 1] = args.search
      end,
    }
    with_search(t, function(host, calls)
      host.send(ext, { type = "change", id = host.view(ext).top_bar.search_id, value = "" })
      t.deep_eq(stopped, { 7 })
      t.eq(host.view(ext).body.total, 9000)

      local before = host.view(ext).top_bar.search_id
      host.send(ext, { type = "change", id = before, value = "note" })
      host.send(ext, { type = "click", id = "item:/sdcard/Docs/old/notes" })
      t.deep_eq(stopped, { 7, 7 })
      t.eq(calls.list[#calls.list].path, "/sdcard/Docs/old/notes")
      t.ne(host.view(ext).top_bar.search_id, before)
    end, overrides)
  end,

  ["a search that found more than it may give says so once"] = function(t)
    with_search(t, function(host)
      t.deep_eq(host.toasts, { "First 10000 files" })
      host.send(ext, { type = "window", id = host.view(ext).body.id, offset = 512 })
      t.eq(#host.toasts, 1)
    end, {
      found = function(args)
        return {
          state = "done",
          truncated = true,
          offset = args.offset,
          total = 10000,
          items = { NOTE },
        }
      end,
    })
  end,

  ["trying a failed search again searches again"] = function(t)
    local searches = 0
    with_search(t, function(host, calls)
      t.eq(host.view(ext).body.action_id, "refresh")
      local listings = #calls.list
      host.send(ext, { type = "click", id = "refresh" })
      t.eq(#calls.list, listings)
      t.eq(searches, 2)
      t.eq(host.view(ext).body.total, 2)
    end, {
      search = function()
        searches = searches + 1
        if searches == 1 then return t.fail("unavailable") end
        return { search = searches }
      end,
    })
  end,

  ["a search that breaks off says why"] = function(t)
    with_search(t, function(host)
      t.eq(host.view(ext).body.type, "error_card")
      t.eq(host.view(ext).body.message, "gone")
      t.eq(host.view(ext).top_bar.refreshing, false)
    end, {
      found = function()
        return { state = "failed", message = "gone", offset = 0, total = 0, items = {} }
      end,
    })
  end,

  ["selecting all of a search takes every file found"] = function(t)
    with_search(t, function(host)
      host.send(ext, { type = "long_click", id = "item:/sdcard/note.txt" })
      host.send(ext, { type = "click", id = "sel_all" })
      host.send(ext, { type = "click", id = "sel_copy" })
      t.deep_eq(
        host.get_state().clipboard.paths,
        { "/sdcard/Docs/old/notes", "/sdcard/far/note", "/sdcard/note.txt" }
      )
    end, {
      found_paths = function()
        local paths = { "/sdcard/note.txt", "/sdcard/Docs/old/notes", "/sdcard/far/note" }
        return { state = "done", offset = 0, total = 3, items = paths }
      end,
    })
  end,

  ["selecting all selects rows that are not loaded"] = function(t)
    with_folders(t, function(host)
      host.send(ext, { type = "long_click", id = "item:/sdcard/notes.txt" })
      t.eq(host.view(ext).selection_top_bar.count, 1)
      host.send(ext, { type = "click", id = "sel_all" })
      t.eq(host.view(ext).selection_top_bar.count, 3)
      t.eq(host.toasts[1], "Selected the first 3 of 9000")
      host.send(ext, { type = "click", id = "sel_cut" })
      t.deep_eq(
        host.get_state().clipboard.paths,
        { "/sdcard/Docs", "/sdcard/far.txt", "/sdcard/notes.txt" }
      )
    end)
  end,

  ["files that are not text open in another app and say so when none can"] = function(t)
    with_folders(t, function(host, calls)
      host.send(ext, { type = "click", id = "item:/sdcard/photo.png" })
      t.deep_eq(
        calls.open_with[1],
        { path = "/sdcard/photo.png", name = "photo.png", chooser = false }
      )
      t.eq(host.get_state().editor, nil)
      t.eq(host.toasts[1], "No app can open photo.png")

      host.send(ext, { type = "click", id = "item:/sdcard/notes.txt" })
      t.eq(host.get_state().editor.text, "hello")
      t.eq(#calls.open_with, 1)
    end, { "photo.png", "notes.txt" })
  end,

  ["what is typed while a save runs is still unsaved"] = function(t)
    local wait, go_on = hold()
    local written = {}
    with_folders(
      t,
      function(host)
        host.send(ext, { type = "click", id = "item:/sdcard/notes.txt" })
        host.send(ext, { type = "change", id = "editor_text", value = "one" })
        host.send(ext, { type = "click", id = "editor_save" })
        host.send(ext, { type = "change", id = "editor_text", value = "one two" })
        go_on()
        t.eq(host.toasts[1], "Saved")
        t.eq(host.get_state().editor.dirty, true)

        host.send(ext, { type = "click", id = "editor_save" })
        go_on()
        t.deep_eq(written, { "one", "one two" })
        t.eq(host.get_state().editor.dirty, false)
      end,
      nil,
      {
        write_text = function(args)
          written[#written + 1] = args.text
          wait()
        end,
      }
    )
  end,

  ["closing the editor asks before it throws away what was typed"] = function(t)
    with_folders(t, function(host)
      local function close()
        host.send(ext, { type = "click", id = "editor_sheet:dismiss" })
      end
      host.send(ext, { type = "click", id = "item:/sdcard/notes.txt" })
      close()
      t.eq(host.view(ext).dialog, nil)
      t.eq(host.view(ext).sheet, nil)

      host.send(ext, { type = "click", id = "item:/sdcard/notes.txt" })
      host.send(ext, { type = "change", id = "editor_text", value = "mine" })
      close()
      local screen = host.view(ext)
      t.eq(screen.dialog and screen.dialog.title, "Discard changes?")
      -- The sheet that was swiped away comes back only as a new one.
      t.eq(screen.sheet, nil)
      host.send(ext, { type = "click", id = "discard_dlg:dismiss" })
      t.eq(host.view(ext).dialog, nil)
      t.eq(host.view(ext).sheet.id, "editor_sheet")
      t.eq(host.get_state().editor.text, "mine")

      close()
      host.send(ext, { type = "click", id = "discard_dlg:confirm" })
      t.eq(host.view(ext).dialog, nil)
      t.eq(host.view(ext).sheet, nil)
    end)
  end,

  ["an editor closed while its save runs closes once that is done"] = function(t)
    local wait, go_on = hold()
    with_folders(t, function(host)
      host.send(ext, { type = "click", id = "item:/sdcard/notes.txt" })
      host.send(ext, { type = "change", id = "editor_text", value = "mine" })
      host.send(ext, { type = "click", id = "editor_save" })
      host.send(ext, { type = "click", id = "editor_sheet:dismiss" })
      go_on()
      t.eq(host.view(ext).dialog, nil)
      t.eq(host.view(ext).sheet, nil)
    end, nil, { write_text = wait })
  end,

  ["a text file can be handed to an app the user picks"] = function(t)
    with_folders(t, function(host, calls)
      host.send(ext, { type = "long_click", id = "item:/sdcard/notes.txt" })
      host.send(ext, { type = "click", id = "sel_open_with" })
      t.deep_eq(
        calls.open_with[1],
        { path = "/sdcard/notes.txt", name = "notes.txt", chooser = true }
      )
    end)
  end,

  ["any file opens as the kind the user says it is"] = function(t)
    local function open_as(host, kind)
      host.send(ext, { type = "long_click", id = "item:/sdcard/game.apk" })
      host.send(ext, { type = "click", id = "sel_open_as" })
      t.eq(host.view(ext).sheet.id, "open_as_sheet")
      host.send(ext, { type = "click", id = "open_as:" .. kind })
      t.eq(host.get_state().open_as, nil)
    end
    with_folders(t, function(host, calls)
      open_as(host, "archive")
      t.eq(host.get_state().archive.path, "/sdcard/game.apk")
      t.eq(host.view(ext).sheet.id, "archive_sheet")
      host.send(ext, { type = "click", id = "archive_sheet:dismiss" })

      open_as(host, "text")
      t.eq(host.get_state().dialog.text, "PK")

      open_as(host, "video")
      t.deep_eq(
        calls.open_with[1],
        { path = "/sdcard/game.apk", name = "game.apk", chooser = true, mime_type = "video/*" }
      )
    end, { "game.apk" }, {
      archive_entries = function()
        return {
          format = "zip",
          offset = 0,
          total = 1,
          items = { { path = "a", directory = false, size = 1 } },
        }
      end,
      read_text = function()
        return t.fail("unsupported")
      end,
      preview = function(args)
        return args.as_text and { kind = "text", text = "PK", truncated = false }
          or { kind = "binary" }
      end,
    })
  end,

  ["what is no archive says so"] = function(t)
    with_folders(
      t,
      function(host)
        host.send(ext, { type = "long_click", id = "item:/sdcard/notes.txt" })
        host.send(ext, { type = "click", id = "sel_open_as" })
        host.send(ext, { type = "click", id = "open_as:archive" })
        t.eq(host.toasts[1], "notes.txt is not an archive")
        t.eq(host.get_state().archive, nil)
      end,
      nil,
      {
        archive_entries = function()
          return t.fail("unsupported")
        end,
      }
    )
  end,

  ["a folder that cannot be read says why and offers another try"] = function(t)
    t.with_host(function(_, method)
      if method == "list" then return t.fail("denied", "permission denied") end
      return method == "status" and { access = "local", state = "installed" } or nil
    end, function(host)
      host.mount(ext)
      local body = host.view(ext).body
      t.eq(body.type, "error_card")
      t.eq(body.message, "permission denied")
      t.eq(body.action_id, "refresh")
    end)
  end,

  ["dialogs say what they are about"] = function(t)
    with_folders(t, function(host)
      host.send(ext, { type = "long_click", id = "item:/sdcard/notes.txt" })
      host.send(ext, { type = "click", id = "sel_delete" })
      t.eq(host.view(ext).dialog.message, "This cannot be undone.")
    end)
    local running = jobs_mod.render_progress(jobs_mod.from_result { ok = true, value = RUNNING })
    t.eq(running.caption, "a (0/2)")
    t.eq(running.cancellable, true)
    local failed = jobs_mod.render_progress(jobs_mod.from_result {
      ok = true,
      value = { state = "failed", op = "delete", message = "cannot remove /a/b: busy" },
    })
    t.eq(failed.message, "cannot remove /a/b: busy")
  end,

  ["a selection is compressed as a job that says when it is done"] = function(t)
    local started = nil
    local overrides = {
      start = function(args)
        started = args
        return { job = 4 }
      end,
      job = function()
        return { state = "done", op = "archive", changed_count = 1, skipped_count = 2 }
      end,
    }
    with_folders(t, function(host)
      host.send(ext, { type = "long_click", id = "item:/sdcard/notes.txt" })
      host.send(ext, { type = "click", id = "sel_archive" })
      host.send(ext, { type = "change", id = "name_dlg:confirm", value = "notes.tar.gz" })
      t.deep_eq(started, {
        op = "archive",
        paths = { "/sdcard/notes.txt" },
        target = "/sdcard/notes.tar.gz",
        format = "tar_gz",
      })
      t.eq(host.toasts[1], "Archive created, 2 skipped")
      t.eq(host.get_state().job_id, nil)
    end, nil, overrides)
  end,

  ["a cancelled job ends without a word"] = function(t)
    local overrides = {
      start = function()
        return { job = 4 }
      end,
      job = function()
        return { state = "cancelled", op = "delete", changed_count = 1, skipped_count = 0 }
      end,
    }
    with_folders(t, function(host)
      host.send(ext, { type = "long_click", id = "item:/sdcard/notes.txt" })
      host.send(ext, { type = "click", id = "sel_delete" })
      host.send(ext, { type = "click", id = "del_dlg:confirm" })
      t.eq(host.get_state().job_state.tag, "Idle")
      t.eq(#host.toasts, 0)
    end, nil, overrides)
  end,

  ["a second tap on an answer does not answer the next conflict"] = function(t)
    local wait, go_on = hold()
    local shown, answered = 0, {}
    local overrides = {
      start = function()
        return { job = 4 }
      end,
      job = function()
        shown = shown + 1
        if shown > 1 then wait() end
        return t.more {
          state = "conflict",
          op = "copy",
          source = "/a/" .. shown,
          target = "/b/" .. shown,
          kind = "file_on_file",
          can_merge = false,
        }
      end,
      resolve = function(args)
        answered[#answered + 1] = args.action
      end,
    }
    with_folders(t, function(host)
      host.send(ext, { type = "long_click", id = "item:/sdcard/notes.txt" })
      host.send(ext, { type = "click", id = "sel_copy" })
      host.send(ext, { type = "click", id = "fab_paste" })
      t.eq(host.view(ext).sheet.title, "Already exists: 1")
      host.send(ext, { type = "click", id = "conflict:replace" })
      host.send(ext, { type = "click", id = "conflict:replace" })
      host.send(ext, { type = "click", id = "conflict_sheet:dismiss" })
      t.deep_eq(answered, { "replace" })
      t.eq(host.view(ext).sheet, nil)

      go_on()
      t.eq(host.view(ext).sheet.title, "Already exists: 2")
      host.send(ext, { type = "click", id = "conflict_sheet:dismiss" })
      t.deep_eq(answered, { "replace", "skip" })
    end, nil, overrides)
  end,

  ["an image opens in the viewer, among the others of its folder"] = function(t)
    local entries = {
      { name = "a.png", kind = "image", thumbnail = "image:1:1:/sdcard/a.png" },
      { name = "notes.txt", kind = "document", mime = "text/plain" },
      { name = "b.png", kind = "image", thumbnail = "image:1:1:/sdcard/b.png" },
    }
    with_folders(
      t,
      function(host, calls)
        host.send(ext, { type = "click", id = "item:/sdcard/b.png" })
        local viewer = host.view(ext).viewer
        t.eq(#viewer.pictures, 2)
        t.eq(viewer.index, 2)
        host.send(ext, { type = "change", id = "viewer", value = 1 })
        host.send(ext, { type = "click", id = "viewer_share" })
        t.eq(calls.share.paths[1], "/sdcard/a.png")
        host.send(ext, { type = "click", id = "viewer:close" })
        t.eq(host.view(ext).viewer, nil)
      end,
      nil,
      {
        list = function(args)
          return { offset = args.offset, total = 3, items = entries, truncated = false }
        end,
      }
    )
  end,

  ["a package opens in App manager's installer"] = function(t)
    with_package(t, true, function(host, calls)
      t.eq(calls.install.paths[1], "/sdcard/app.apk")
      t.eq(host.opened[1], "app-manager")
    end)
  end,

  ["a package opens as any other file does without App manager"] = function(t)
    with_package(t, false, function(host, calls)
      t.eq(calls.install, nil)
      t.eq(#host.opened, 0)
      t.eq(calls.open_with[1].path, "/sdcard/app.apk")
    end)
  end,

  ["a file from another app is saved in the folder shown, under the name typed"] = function(t)
    local received = { { uri = "content://mail/1", name = "report/final.pdf" } }
    with_saving(t, received, function(host, calls)
      t.eq(host.get_state().path, "/sdcard/Download")
      t.eq(host.view(ext).bottom_bar.child.value, "report_final.pdf")
      host.send(ext, { type = "change", id = "save_name", value = "a/b" })
      host.send(ext, { type = "click", id = "save_here" })
      t.eq(calls.start, nil)
      host.send(ext, { type = "change", id = "save_name", value = " mine.pdf " })
      host.send(ext, { type = "click", id = "save_here" })
      t.eq(calls.start.op, "save")
      t.eq(calls.start.target, "/sdcard/Download")
      t.eq(calls.start.files[1].uri, "content://mail/1")
      t.eq(calls.start.files[1].name, "mine.pdf")
      t.eq(host.view(ext).bottom_bar, nil)
    end)
  end,

  ["a file from another app leaves the recent folders and bookmarks that were kept"] = function(t)
    local wait = hold()
    local kept = { recents = "/sdcard/A\n/sdcard/B", bookmarks = "/sdcard/C", sort_key = "size" }
    local listed = {}
    t.with_host(function(namespace, name, args)
      if namespace == "prefs" then
        if name == "set" then kept[args.key] = args.value end
        return kept[args.key]
      elseif name == "opened" then
        return { action = "share", files = { { uri = "u:1", name = "a" } }, refused = {} }
      elseif name == "storages" then
        return wait()
      elseif name == "list" then
        listed = args
        return { offset = 0, total = 0, items = {}, truncated = false }
      end
      return name == "status" and { access = "local" } or nil
    end, function(host)
      host.mount(ext)
      t.eq(listed.path, "/sdcard/Download")
      t.eq(kept.recents, "/sdcard/Download\n/sdcard/A\n/sdcard/B")
      t.eq(listed.sort, "size")
      t.deep_eq(host.get_state().bookmarks, { "/sdcard/C" })
    end)
  end,

  ["several files keep their names, and saving can be left"] = function(t)
    local received = { { uri = "u:1", name = "a" }, { uri = "u:2", name = "b" } }
    with_saving(t, received, function(host, calls)
      t.eq(host.view(ext).bottom_bar.child.type, "note")
      host.send(ext, { type = "click", id = "save_cancel" })
      t.eq(host.view(ext).bottom_bar, nil)
      t.eq(calls.start, nil)
    end)
  end,

  ["all bottom sheets render using valid ui.bottom_sheet nodes"] = function(t)
    local ed = editor_mod.render_sheet { path = "/sdcard/a.txt", text = "hi\nworld", dirty = true }
    t.eq(ed.type, "bottom_sheet")
    t.eq(ed.id, "editor_sheet")

    local cf =
      conflicts_mod.render_dialog({ source = "/a", target = "/b", can_merge = true }, false)
    t.eq(cf.type, "bottom_sheet")
    t.eq(cf.id, "conflict_sheet")

    local pr = properties_mod.render_sheet {
      path = "/sdcard/a.txt",
      mode_bits = 420,
      entry = {
        entry_kind = "regular_file",
        size = 10,
        uid = 0,
        gid = 0,
        mode = 33188,
        mode_symbolic = "-rw-r--r--",
      },
    }
    t.eq(pr.type, "bottom_sheet")
    t.eq(pr.id, "prop_sheet")

    local ar = archives_mod.render_sheet {
      path = "/sdcard/a.zip",
      format = "zip",
      total = 1,
      entries = { { path = "hello.txt", directory = false, size = 5 } },
    }
    t.eq(ar.type, "bottom_sheet")
    t.eq(ar.id, "archive_sheet")
  end,
}
