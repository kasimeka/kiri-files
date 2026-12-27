local ui = kiri.ui
local path_mod = require("src.path")
local t = require("src.strings")

local M = {}

function M.render_dialog(conflict, apply_all)
  local buttons = {
    ui.button({ id = "conflict:skip", label = t("conflict_skip"), quiet = true }),
    ui.button({ id = "conflict:replace", label = t("conflict_replace") }),
    ui.button({ id = "conflict:keep_both", label = t("conflict_keep_both"), quiet = true }),
  }
  if conflict.can_merge then
    buttons[#buttons + 1] = ui.button({ id = "conflict:merge", label = t("conflict_merge"), quiet = true })
  end

  return ui.bottom_sheet({
    id = "conflict_sheet",
    title = t("conflict_title", path_mod.basename(conflict.target)),
    content = ui.column({
      children = {
        ui.text({ text = t("conflict_destination", conflict.target) }),
        ui.text({ text = t("conflict_source", conflict.source) }),
        ui.switch({
          id = "conflict_apply_all",
          label = t("conflict_apply_all"),
          checked = apply_all == true,
        }),
        ui.column({ children = buttons }),
      },
    }),
  })
end

return M
