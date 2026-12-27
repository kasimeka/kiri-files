local ui = kiri.ui
local t = require("src.strings")

local M = {}

M.JobState = kiri.union("FileJobState", {
  Idle = {},
  Running = { "op", "done_count", "total_count", "bytes_done", "current_name" },
  Conflict = { "op", "source", "target", "kind", "can_merge" },
  Done = { "op", "changed_count", "skipped_count" },
  Cancelled = { "op", "changed_count", "skipped_count" },
  Failed = { "op", "message" },
})

local VARIANTS = {
  running = M.JobState.Running,
  conflict = M.JobState.Conflict,
  done = M.JobState.Done,
  cancelled = M.JobState.Cancelled,
  failed = M.JobState.Failed,
}

function M.idle()
  return M.JobState.Idle()
end

-- What `kiri.files.job` answered. A job that the host no longer knows is over.
function M.from_result(result)
  if not result.ok then return M.idle() end
  return VARIANTS[result.value.state](result.value)
end

local OP_TITLES = {
  copy = "op_copy",
  move = "op_move",
  delete = "op_delete",
  archive = "op_archive",
  extract = "op_extract",
  save = "op_save",
}

function M.render_progress(job_state)
  return kiri.match(job_state, {
    Idle = function()
      return nil
    end,
    Running = function(s)
      local frac = nil
      local label = s.current_name ~= "" and s.current_name or t("working")
      if s.total_count > 0 then
        frac = s.done_count / s.total_count
        label = label .. " (" .. s.done_count .. "/" .. s.total_count .. ")"
      end
      return ui.progress_dialog {
        id = "job_dlg",
        title = t(OP_TITLES[s.op]),
        caption = label,
        fraction = frac,
        cancellable = true,
      }
    end,
    Conflict = function()
      return nil
    end,
    Done = function()
      return nil
    end,
    Cancelled = function()
      return nil
    end,
    Failed = function(s)
      return ui.done_dialog {
        id = "job_err_dlg",
        title = t("job_failed", t(OP_TITLES[s.op])),
        message = s.message,
      }
    end,
  })
end

return M
