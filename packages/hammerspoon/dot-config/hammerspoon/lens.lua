-- lens.lua — refresh the Lens keymap overlay when the Defy's keymap changes.
--
-- Bazecor writes a new backup file after every save to the keyboard. Lens draws
-- layers.json, which its refresh.sh builds from the newest backup, so a backup
-- newer than layers.json means the overlay is out of date: run refresh.sh, which
-- rebuilds the file and restarts Lens. Also checked when Hammerspoon loads, for
-- saves made while it was not running.

local M = {}

local HOME = os.getenv("HOME")
local SETTLE = 1 -- seconds to wait after a change, so the backup is fully written

M.lensDir = HOME .. "/dev/lens"
M.backupDir = HOME .. "/Dygma/Backups/Defy" -- <neuron id>/<timestamp>-<name>.json

local function mtime(path) return hs.fs.attributes(path, "modification") or 0 end

local function newestBackup()
  local newest = 0
  for neuron in hs.fs.dir(M.backupDir) do
    local dir = M.backupDir .. "/" .. neuron
    if neuron:sub(1, 1) ~= "." and hs.fs.attributes(dir, "mode") == "directory" then
      for file in hs.fs.dir(dir) do
        if file:match("%.json$") then newest = math.max(newest, mtime(dir .. "/" .. file)) end
      end
    end
  end
  return newest
end

local function check()
  if M.task and M.task:isRunning() then return M.timer:start() end -- look again when it is done
  -- mtimes are whole seconds: on a tie refresh again rather than miss a save
  if newestBackup() < mtime(M.lensDir .. "/layers.json") then return end
  if not hs.fs.attributes(M.lensDir .. "/refresh.sh") then
    hs.alert.show("Lens keymap not refreshed: no refresh.sh in " .. M.lensDir)
    return
  end
  M.task = hs.task.new(M.lensDir .. "/refresh.sh", function(code, out, err)
    if code ~= 0 then
      hs.alert.show("Lens keymap refresh failed (see the Hammerspoon console)")
      print("lens: refresh.sh exited " .. code .. "\n" .. out .. err)
    end
  end)
  M.task:start()
end

function M.start()
  if not hs.fs.attributes(M.backupDir) then return M end -- no Bazecor backups on this machine
  M.timer = hs.timer.delayed.new(SETTLE, check)
  M.watcher = hs.pathwatcher.new(M.backupDir, function() M.timer:start() end):start()
  M.timer:start()
  return M
end

return M
