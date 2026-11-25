-- jumplist.lua — a Vim-style jump list (Ctrl-O / Ctrl-I) for window focus.
--
-- Every window that holds focus for DWELL seconds becomes an entry; in Zen,
-- every tab you settle on does too. A cursor walks the list back and forward,
-- and moving somewhere new from the middle drops the forward entries (like
-- browser history). History is in memory only.
--
-- Windows: `omniwmctl subscribe focus` feeds focus changes; a jump re-focuses
-- the window by its OmniWM id.
--
-- Zen tabs: a tab switch changes the window title (not OmniWM focus), so title
-- changes on the focused Zen window are recorded as tab entries. `~/bin/zen-tabs`
-- reads Zen's session store (rewritten every ~15s) on each save, which gives
-- every tab a stable id: entries are matched to tabs by title, consecutive
-- entries that turn out to be one tab (a page navigation) are merged, and
-- entries for closed tabs are dropped. A tab jump presses the tab's button in
-- the sidebar when it is in the Accessibility tree (not in compact mode), and
-- otherwise searches open tabs from the URL bar (Cmd-L, "% <title>", Return),
-- which it only does for a tab the session store confirms is open.
--
-- tmux: hooks in tmux.conf call `jumplist.poke()` when the active pane, window
-- or session changes. A terminal entry carries the focused tmux client's
-- session / window / pane, and a jump switches that client back to it.
--
-- Driven from Karabiner's space-mode / defy-bs-mode via shell_command:
--   space+w -> /opt/homebrew/bin/hs -c 'jumplist.back()'
--   space+e -> /opt/homebrew/bin/hs -c 'jumplist.forward()'
--   space+a -> /opt/homebrew/bin/hs -c 'jumplist.pick()'
-- `hs -c 'jumplist.dump()'` prints the list.

local M = {}

local OMNIWMCTL = "/opt/homebrew/bin/omniwmctl"
local ZEN_TABS = os.getenv("HOME") .. "/bin/zen-tabs"
local ZEN_PROFILES = os.getenv("HOME") .. "/Library/Application Support/zen/Profiles"
local TMUX = "/opt/homebrew/bin/tmux"
local ZEN = "app.zen-browser.zen"
local TERMINALS = { ["net.kovidgoyal.kitty"] = true, ["com.github.wez.wezterm"] = true }
local DWELL = 0.4     -- seconds a location must hold focus to be recorded
local SUPPRESS = 1.2  -- seconds after a jump during which nothing is recorded
local CAP = 100

local ax = require("hs.axuielement")
-- Load every extension now: one loading later prints "-- Loading extension",
-- and a print during an `hs -c` request re-enters hs.ipc and overflows the stack.
for _, ext in ipairs({ "alert", "chooser", "eventtap", "image", "json", "pathwatcher",
                       "task", "timer", "window", "window.filter" }) do
  require("hs." .. ext)
end

local entries = {}
local pos = 0
local current        -- last OmniWM focus payload (the focused window)
local dwellTimer
local suppressUntil = 0
local session = { saved = 0, byId = {}, byTitle = {}, tabs = {} }

local function now() return hs.timer.secondsSinceEpoch() end

-- Titles with an unread counter ("(569) Foo - YouTube") match without it.
local function norm(s)
  return ((s or ""):gsub("^%(%d+%)%s*", ""))
end

local function drop(i)
  table.remove(entries, i)
  if pos >= i then pos = pos - 1 end
end

-- ── Zen tabs: Accessibility (sidebar visible) ──────────────────────────────

-- The tab buttons of a Zen window, in strip order. Page content (AXWebArea)
-- is never descended into, which keeps the walk to a few hundred elements.
-- Empty in compact mode: a hidden sidebar is not in the AX tree.
local function zenTabs(hsWin)
  local root = hsWin and ax.windowElement(hsWin)
  if not root then return {} end
  local tabs = {}
  local function walk(el, depth, inStrip)
    local role = el:attributeValue("AXRole")
    if role == "AXWebArea" then return end
    if role == "AXRadioButton" then
      if inStrip then tabs[#tabs + 1] = el end
      return
    end
    if depth > 30 then return end
    inStrip = inStrip or role == "AXTabGroup"
    for _, c in ipairs(el:attributeValue("AXChildren") or {}) do
      walk(c, depth + 1, inStrip)
    end
  end
  walk(root, 0, false)
  return tabs
end

local function selectedTabIndex(hsWin)
  for i, t in ipairs(zenTabs(hsWin)) do
    if t:attributeValue("AXValue") == true then return i end
  end
end

-- The button for a tab: same title, nearest the recorded index.
local function findTabButton(hsWin, title, index)
  local best, bestDist
  local want = norm(title)
  for i, t in ipairs(zenTabs(hsWin)) do
    if norm(t:attributeValue("AXTitle")) == want then
      local d = index and math.abs(i - index) or 0
      if not best or d < bestDist then best, bestDist = t, d end
    end
  end
  return best
end

-- ── Zen tabs: session store ────────────────────────────────────────────────

-- The session tab an entry belongs to: one whose current title, or failing
-- that a title in its back/forward history, matches. When several do (e.g. two
-- "YouTube" tabs), the one last accessed nearest the time the entry was seen.
local function sessionTabFor(title, seen)
  local k = norm(title)
  local function nearest(match)
    local best, bestDist
    for _, s in ipairs(session.tabs) do
      if match(s) then
        local d = math.abs((s.lastAccessed or 0) / 1000 - seen)
        if not best or d < bestDist then best, bestDist = s, d end
      end
    end
    return best
  end
  return nearest(function(s) return norm(s.title) == k end)
    or nearest(function(s)
      for _, h in ipairs(s.titles or {}) do
        if norm(h) == k then return true end
      end
    end)
end

local function reconcile()
  for _, e in ipairs(entries) do
    -- Only once a save postdates the entry: before that a brand-new tab isn't
    -- in the store, and an older tab with the same title would match instead.
    if e.tab and not e.tab.sid and session.saved > e.t then
      local s = sessionTabFor(e.tab.title, e.t)
      if s then e.tab.sid = s.id end
    end
  end
  -- Closed tabs.
  for i = #entries, 1, -1 do
    local t = entries[i].tab
    if t and t.sid and not session.byId[t.sid] then drop(i) end
  end
  -- Consecutive entries for one tab were a navigation inside it: keep the later.
  local i = 2
  while entries[i] do
    local a, b = entries[i - 1].tab, entries[i].tab
    if a and b and a.sid and a.sid == b.sid and entries[i - 1].owId == entries[i].owId then
      table.remove(entries, i - 1)
      if pos >= i then pos = pos - 1 end
    else
      i = i + 1
    end
  end
end

local function loadSession(json)
  local ok, data = pcall(hs.json.decode, json)
  if not ok or type(data) ~= "table" or type(data.tabs) ~= "table" then return end
  local byId, byTitle = {}, {}
  for _, t in ipairs(data.tabs) do
    if t.id then byId[t.id] = t end
    local k = norm(t.title)
    if byTitle[k] == nil then byTitle[k] = t else byTitle[k] = false end
  end
  session = { saved = (data.saved or 0) / 1000, byId = byId, byTitle = byTitle, tabs = data.tabs }
  reconcile()
end

local function readSession()
  if M._sessionTask and M._sessionTask:isRunning() then return end
  M._sessionTask = hs.task.new(ZEN_TABS, function(code, out)
    if code == 0 then loadSession(out) end
  end)
  M._sessionTask:start()
end

M._sessionWatcher = hs.pathwatcher.new(ZEN_PROFILES, function(paths)
  for _, p in ipairs(paths) do
    if p:find("recovery%.jsonlz4$") then
      hs.timer.doAfter(0.5, readSession)
      return
    end
  end
end):start()

-- ── tmux ───────────────────────────────────────────────────────────────────

local function shq(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Where the focused tmux client is: the client whose terminal has focus (tmux
-- knows, with focus-events on), else the one with the latest activity.
local TMUX_FMT = table.concat({ "#{client_tty}", "#{?client_flags,#{client_flags},-}",
  "#{client_activity}", "#{session_name}", "#{window_id}", "#{window_index}",
  "#{window_name}", "#{pane_id}", "#{pane_index}", "#{window_panes}" }, "\t")

local function tmuxLocation()
  local out, ok = hs.execute(TMUX .. " list-clients -F " .. shq(TMUX_FMT) .. " 2>/dev/null")
  if not ok or not out then return nil end
  local best, bestScore
  for line in out:gmatch("[^\n]+") do
    local f = {}
    for v in (line .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = v end
    if #f >= 10 then
      local focused = (f[2] .. ","):find("focused,", 1, true) ~= nil
      local score = (focused and 1e12 or 0) + (tonumber(f[3]) or 0)
      if not best or score > bestScore then
        best, bestScore = {
          tty = f[1], session = f[4], windowId = f[5], windowIndex = f[6],
          windowName = f[7], paneId = f[8], paneIndex = f[9], panes = tonumber(f[10]) or 1,
        }, score
      end
    end
  end
  return best
end

local function tmuxSelect(t)
  local _, ok = hs.execute(string.format(
    "%s switch-client -c %s -t %s \\; select-window -t %s \\; select-pane -t %s",
    TMUX, shq(t.tty), shq(t.session), shq(t.windowId), shq(t.paneId)))
  return ok
end

-- ── recording ──────────────────────────────────────────────────────────────

local function label(e)
  local t = e.tmux
  if t then
    return string.format("%s · %s:%s %s%s", e.app, t.session, t.windowIndex, t.windowName,
      t.panes > 1 and (" ." .. t.paneIndex) or "")
  end
  return e.app .. " · " .. (e.tab and e.tab.title or e.title)
end

-- Sidebar position is no identity: new tabs open at the top and shift the rest.
-- A "New Tab" page is the same tab as whatever it loads next.
local function sameTab(a, b)
  if a.sid and b.sid then return a.sid == b.sid end
  if a.title == "New Tab" then return true end
  return norm(a.title) == norm(b.title)
end

local function sameLocation(a, b)
  if not (a and b) or a.owId ~= b.owId then return false end
  if a.tab and b.tab then return sameTab(a.tab, b.tab) end
  if a.tmux and b.tmux then return a.tmux.paneId == b.tmux.paneId end
  return true
end

local function record(e)
  local cur = entries[pos]
  if sameLocation(cur, e) then
    -- Same place, maybe a new title: refresh in place.
    cur.title, cur.wid, cur.t = e.title, e.wid or cur.wid, e.t
    if e.tab and cur.tab then
      cur.tab.title, cur.tab.index = e.tab.title, e.tab.index or cur.tab.index
      cur.tab.sid = cur.tab.sid or e.tab.sid
    end
    cur.tmux = e.tmux or cur.tmux
    return
  end
  for i = #entries, pos + 1, -1 do table.remove(entries, i) end
  entries[#entries + 1] = e
  if #entries > CAP then table.remove(entries, 1) end
  pos = #entries
end

-- Build an entry from the focused window as it is right now.
local function commit()
  if not current or now() < suppressUntil then return end
  local w = current
  local e = {
    owId = w.id,
    app = (w.app and w.app.name) or "?",
    bundleId = w.app and w.app.bundleId,
    title = w.title or "",
    workspace = w.workspace and w.workspace.displayName,
    t = now(),
  }
  if e.bundleId == ZEN then
    local hsWin = hs.window.focusedWindow()
    if hsWin and hsWin:application() and hsWin:application():bundleID() == ZEN then
      e.wid = hsWin:id()
      e.title = hsWin:title() or e.title
      e.tab = { title = e.title, index = selectedTabIndex(hsWin) }
    end
  elseif TERMINALS[e.bundleId] then
    e.tmux = tmuxLocation()
  end
  record(e)
end

local function schedule()
  if dwellTimer then dwellTimer:stop() end
  dwellTimer = hs.timer.doAfter(DWELL, commit)
end

local function onFocusLine(line)
  local ok, msg = pcall(hs.json.decode, line)
  if not ok or type(msg) ~= "table" or msg.kind ~= "event" then return end
  local w = msg.result and msg.result.payload and msg.result.payload.window
  if type(w) ~= "table" or not w.id then return end
  current = w
  schedule()
end

local buf = ""
local function startFocusStream()
  M._task = hs.task.new(OMNIWMCTL,
    function() -- exited: restart (the --reconnect flag covers OmniWM restarts)
      hs.timer.doAfter(2, startFocusStream)
    end,
    function(_, out)
      buf = buf .. (out or "")
      for line in buf:gmatch("([^\n]*)\n") do onFocusLine(line) end
      buf = buf:match("[^\n]*$") or ""
      return true
    end,
    { "subscribe", "focus", "--reconnect", "--format", "ndjson" })
  M._task:start()
end

-- Tab switches change the Zen window's title but not OmniWM focus.
M._zenFilter = hs.window.filter.new(false):setAppFilter("Zen", {})
M._zenFilter:subscribe(hs.window.filter.windowTitleChanged, function(win)
  local fw = hs.window.focusedWindow()
  if fw and win and fw:id() == win:id() and current and current.app
      and current.app.bundleId == ZEN then
    schedule()
  end
end)

-- ── navigation ─────────────────────────────────────────────────────────────

local function alert(text)
  hs.alert.closeAll(0)
  hs.alert.show(text, 0.8)
end

-- The freshest title known for a tab entry: the session store's, when that was
-- saved after the entry was last seen, else the entry's own.
local function tabTitle(e)
  local s = e.tab.sid and session.byId[e.tab.sid]
  if s and session.saved > (e.t or 0) then return s.title end
  return e.tab.title
end

-- Select a tab in the (already focused) Zen window. Returns false when the tab
-- can't be reached safely.
local function selectTab(e)
  local title = tabTitle(e)
  local hsWin = e.wid and hs.window.get(e.wid)
  if hsWin and norm(hsWin:title()) == norm(title) then return true end
  local btn = hsWin and findTabButton(hsWin, title, e.tab.index)
  if btn then
    btn:performAction("AXPress")
    return true
  end
  -- Compact mode: search open tabs from the URL bar. Return on a title that
  -- matches no open tab would run a web search in the current tab, so only do
  -- it for a tab the session store says is open.
  if not (e.tab.sid and session.byId[e.tab.sid]) and not session.byTitle[norm(title)] then
    return false
  end
  hs.timer.doAfter(0.15, function()
    hs.eventtap.keyStroke({ "cmd" }, "l", 0)
    hs.eventtap.keyStrokes("% " .. norm(title):sub(1, 80))
    hs.timer.doAfter(0.4, function() hs.eventtap.keyStroke({}, "return", 0) end)
  end)
  return true
end

-- Focus entry i. Returns false when its window (or tab) can't be reached.
local function jumpTo(i)
  local e = entries[i]
  suppressUntil = now() + SUPPRESS
  local _, ok = hs.execute(OMNIWMCTL .. " window focus " .. e.owId)
  if not ok then return false end
  if e.tab then return selectTab(e) end
  if e.tmux then return tmuxSelect(e.tmux) end
  return true
end

-- Move the cursor by dir (+1/-1), skipping (and dropping) unreachable entries.
local function step(dir)
  local i = pos + dir
  while entries[i] do
    if jumpTo(i) then
      pos = i
      alert((dir < 0 and "← " or "→ ") .. label(entries[i]))
      return
    end
    drop(i)
    if dir > 0 then i = i - 1 end
    i = i + dir
  end
  alert(dir < 0 and "Start of jump list" or "End of jump list")
end

-- The public entry points return at once and do their work on the next run
-- loop pass, outside the `hs -c` request (see the require loop above).
local function deferred(fn)
  return function() hs.timer.doAfter(0, fn) end
end

local back = function() step(-1) end
local forward = function() step(1) end

local icons = {}
local function icon(bundleId)
  if bundleId and icons[bundleId] == nil then
    icons[bundleId] = hs.image.imageFromAppBundle(bundleId) or false
  end
  return bundleId and icons[bundleId] or nil
end

local function pick()
  local choices = {}
  for i = #entries, 1, -1 do
    local e = entries[i]
    choices[#choices + 1] = {
      text = (i == pos and "● " or "") .. (e.tab and e.tab.title or e.title),
      subText = e.app .. (e.workspace and ("  ·  workspace " .. e.workspace) or ""),
      image = icon(e.bundleId),
      idx = i,
    }
  end
  M._chooser = hs.chooser.new(function(choice)
    if not choice then return end
    local i = choice.idx
    if entries[i] and jumpTo(i) then
      pos = i
    else
      if entries[i] then drop(i) end
      alert("That window or tab is gone")
    end
  end)
  M._chooser:choices(choices)
  M._chooser:show()
end

M.back = deferred(back)
M.forward = deferred(forward)
M.pick = deferred(pick)

-- Called by tmux hooks when the active pane, window or session changes; only a
-- change in the focused terminal is worth recording.
M.poke = deferred(function()
  if current and current.app and TERMINALS[current.app.bundleId] then schedule() end
end)

function M.dump()
  local out = {}
  for i, e in ipairs(entries) do
    local t = e.tab
    out[#out + 1] = string.format("%s%3d  %s%s", i == pos and ">" or " ", i, label(e),
      t and string.format("  [tab%s%s]", t.index and (" #" .. t.index) or "",
        t.sid and (" " .. t.sid:sub(1, 13)) or "") or "")
  end
  out[#out + 1] = string.format("session: %d tabs, saved %.0fs ago",
    #session.tabs, session.saved > 0 and now() - session.saved or -1)
  return table.concat(out, "\n")
end

startFocusStream()
readSession()

-- Global so `hs -c 'jumplist.back()'` works from a Karabiner shell_command.
jumplist = M
return M
