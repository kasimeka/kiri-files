local ui = kiri.ui
local path_mod = require("src.path")
local t = require("src.strings")

local M = {}

M.ROWS_MAX = 200

local FORMAT_NAMES = { zip = "ZIP", apks = "APKS", xapk = "XAPK", tar = "TAR", tar_gz = "TAR.GZ" }

function M.format_for_ext(name)
  local lower = (name or ""):lower()
  if lower:sub(-7) == ".tar.gz" or lower:sub(-4) == ".tgz" then
    return "tar_gz"
  elseif lower:sub(-4) == ".tar" then
    return "tar"
  end
  return "zip"
end

-- Kirizuku 2.3 does not say the format.
local function with_format(format, count)
  return format and FORMAT_NAMES[format] .. " · " .. count or count
end

function M.render_sheet(archive)
  local rows = {
    ui.list_item({ headline = t("archive"), supporting = archive.path }),
    ui.list_item({
      headline = t("archive_format"),
      supporting = with_format(archive.format, t("archive_entries", archive.total)),
    }),
    ui.button({ id = "archive_extract", label = t("archive_extract") }),
    ui.section_header({ text = t("archive_contents") }),
  }

  for _, e in ipairs(archive.entries) do
    rows[#rows + 1] = ui.list_item({
      headline = e.path,
      supporting = e.directory and t("folder") or t("bytes", e.size),
      icon = e.directory and "outlined.folder" or "outlined.insert_drive_file",
    })
  end
  if archive.total > #archive.entries then
    rows[#rows + 1] = ui.note({ text = t("archive_showing", #archive.entries, archive.total) })
  end

  return ui.bottom_sheet({
    id = "archive_sheet",
    title = path_mod.basename(archive.path),
    content = ui.list({ items = rows, spacing_dp = 6 }),
  })
end

return M
