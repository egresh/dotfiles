-- bazecor.lua — make a single cmd-q actually quit Bazecor.
--
-- Bazecor 1.12.0 and 1.13.0 ignore the first quit while Layer Lens is off: the
-- window closes but the process stays until it is asked again. Fix pending in
-- https://github.com/Dygmalab/Bazecor/pull/1175 -- delete this module (and its
-- line in init.lua) once a release includes it.
--
-- While Bazecor is frontmost, cmd-q asks it to quit and asks once more if that
-- same process is still running a second later. Never force-kills.

local M = {}

local BUNDLE_ID = "com.dygmalab.bazecor"
local RETRY_DELAY = 1

local function quit()
  local app = hs.application.get(BUNDLE_ID)
  if not app then return end
  app:kill()
  M.timer = hs.timer.doAfter(RETRY_DELAY, function()
    if app:isRunning() then app:kill() end
  end)
end

M.hotkey = hs.hotkey.new({ "cmd" }, "q", quit)

-- Only hold the hotkey while Bazecor is frontmost, so cmd-q is untouched elsewhere.
M.watcher = hs.application.watcher.new(function(_, event, app)
  if not app or app:bundleID() ~= BUNDLE_ID then return end
  if event == hs.application.watcher.activated then
    M.hotkey:enable()
  elseif event == hs.application.watcher.deactivated
      or event == hs.application.watcher.terminated then
    M.hotkey:disable()
  end
end):start()

-- Config reloaded while Bazecor was already frontmost: no activated event comes.
local front = hs.application.frontmostApplication()
if front and front:bundleID() == BUNDLE_ID then M.hotkey:enable() end

return M
