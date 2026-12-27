local ui = kiri.ui
local path_mod = require("src.path")
local t = require("src.strings")

local M = {}

local BIT_DEFS = {
  { key = "or", label = "perm_ow_r", bit = 256 },
  { key = "ow", label = "perm_ow_w", bit = 128 },
  { key = "ox", label = "perm_ow_x", bit = 64 },
  { key = "gr", label = "perm_gr_r", bit = 32 },
  { key = "gw", label = "perm_gr_w", bit = 16 },
  { key = "gx", label = "perm_gr_x", bit = 8 },
  { key = "tr", label = "perm_ot_r", bit = 4 },
  { key = "tw", label = "perm_ot_w", bit = 2 },
  { key = "tx", label = "perm_ot_x", bit = 1 },
}

local function has_bit(mode, bit)
  return (math.floor((mode or 0) / bit) % 2) == 1
end

function M.toggle_bit(mode, key)
  local current = mode or 0
  for _, def in ipairs(BIT_DEFS) do
    if def.key == key then
      if has_bit(current, def.bit) then
        return current - def.bit
      else
        return current + def.bit
      end
    end
  end
  return current
end

function M.octal_of(mode)
  return string.format("%04o", (mode or 0) % 4096)
end

function M.render_sheet(prop)
  local entry = prop.entry
  local mode_bits = prop.mode_bits or ((entry.mode or 0) % 4096)
  local rows = {
    ui.list_item { headline = t("prop_path"), supporting = prop.path },
    ui.list_item {
      headline = t("prop_type"),
      supporting = t("type_" .. (entry.entry_kind or "unknown")),
    },
    ui.list_item { headline = t("prop_size"), supporting = t("bytes", entry.size or 0) },
    ui.list_item {
      headline = t("prop_owner"),
      supporting = tostring(entry.uid or 0) .. ":" .. tostring(entry.gid or 0),
    },
    ui.list_item {
      headline = t("prop_mode"),
      supporting = (entry.mode_symbolic or "") .. " (" .. M.octal_of(mode_bits) .. ")",
    },
  }
  if entry.symlink_target then
    rows[#rows + 1] =
      ui.list_item { headline = t("prop_symlink"), supporting = entry.symlink_target }
  end
  if entry.selinux and entry.selinux ~= "" then
    rows[#rows + 1] = ui.list_item { headline = t("prop_selinux"), supporting = entry.selinux }
  end

  rows[#rows + 1] = ui.section_header { text = t("permissions") }
  for _, def in ipairs(BIT_DEFS) do
    rows[#rows + 1] = ui.list_item {
      headline = t(def.label),
      switch_id = "prop_bit:" .. def.key,
      switch_checked = has_bit(mode_bits, def.bit),
    }
  end

  rows[#rows + 1] = ui.button {
    id = "prop_apply_mode",
    label = t("apply_permissions", M.octal_of(mode_bits)),
  }

  return ui.bottom_sheet {
    id = "prop_sheet",
    title = path_mod.basename(prop.path),
    content = ui.list { items = rows, spacing_dp = 6 },
  }
end

return M
