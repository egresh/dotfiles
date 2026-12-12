require("hs.ipc")

mic = require "mic" -- global: Karabiner calls `hs -c 'mic.toggle()'`
jumplist = require "jumplist" -- global: Karabiner calls `hs -c 'jumplist.back()'`
bazecor = require "bazecor" -- global so the hotkey and watcher are not garbage collected
lens = require("lens").start() -- global so the watcher is not garbage collected
