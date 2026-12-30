-- Records real play for replaying (chaperone.replay): wraps the game's love
-- callbacks so love.load writes the header (seeding both random generators with a seed it records, and taking the
-- save folder as it is before the game opens it) and every input event and love.update writes its line. A normal run
-- records with CHAPERONE_RECORD=1 (`e2e.attach` calls `install`); a spec records its own session with `start`.
-- Covered by the example game's e2e specs (examples/basic/e2e/).
local files = require("chaperone.files")
local replay = require("chaperone.replay")
local takeover = require("chaperone.takeover")

local record capture
	record Options
		-- The seed to record and load with (default: os.time() at love.load).
		seed: integer
		-- Files outside LÖVE's save folder the game also opens (a database kept elsewhere): each recorded under its
		-- base name and written back into the save folder on replay.
		extra: {string}
	end
end

local type Callbacks = {string: function(...: any): any...}

local NAMES = {
	"load",
	"update",
	"keypressed",
	"keyreleased",
	"textinput",
	"gamepadpressed",
	"gamepadreleased",
	"gamepadaxis",
	"focus",
	"mousemoved",
	"mousepressed",
	"mousereleased",
	"wheelmoved",
	"touchpressed",
	"touchmoved",
	"touchreleased",
}

local function encode(contents: string): string
	return love.data.encode("string", "base64", contents, 0) as string
end

-- The save folder's files (not the game's own source files), base64 encoded, into `out`.
local function save_files(dir: string, out: {replay.Save})
	local save = love.filesystem.getSaveDirectory()
	for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
		local path = dir == "" and name or dir .. "/" .. name
		local info = love.filesystem.getInfo(path)
		if love.filesystem.getRealDirectory(path) == save and replay.keeps(path) and info then
			if info.type == "directory" then
				save_files(path, out)
			elseif info.type == "file" then
				out[#out + 1] = { path = path, data = encode((love.filesystem.read(path))) }
			end
		end
	end
end

-- What the game will open: the save folder, and the extra files that exist.
local function snapshot(extra: {string}): {replay.Save}
	local out: {replay.Save} = {}
	save_files("", out)
	for _, file in ipairs(extra or {}) do
		local contents = files.read(file)
		if contents then
			out[#out + 1] = { path = file:match("([^/]+)$"), data = encode(contents) }
		end
	end
	return out
end

-- The extra files a recording keeps: CHAPERONE_SAVE_FILES (names separated by commas) in the folder CHAPERONE_SAVES
-- names, or none.
function capture.extra(dir: string, names: string): {string}
	local out: {string} = {}
	if not dir or dir == "" or not names then
		return out
	end
	dir = dir:gsub("/+$", "")
	for name in names:gmatch("[^,]+") do
		out[#out + 1] = dir .. "/" .. name
	end
	return out
end

-- Starts recording into `write` (one line at a time, without newlines) from the next love.load. Returns the function
-- that stops it, putting the game's callbacks back.
function capture.start(write: function(line: string), opts?: capture.Options): function()
	local o: capture.Options = opts or {}
	local cb = love as Callbacks
	local real: Callbacks = {}
	for _, name in ipairs(NAMES) do
		real[name] = cb[name]
	end
	local w = replay.writer(write)
	local loaded = false
	local function call(name: string, ...: any)
		local f = real[name]
		if f then
			f(...)
		end
	end
	cb.load = function(a: {string}, unfiltered: {string})
		local saves = snapshot(o.extra)
		local seed = o.seed or os.time()
		love.math.setRandomSeed(seed)
		math.randomseed(seed)
		local list: {string} = {}
		for i, v in ipairs(a or {}) do
			list[i] = v
		end
		w:header({ seed = seed, clock = os.time(), mono = love.timer.getTime(), args = list, saves = saves })
		loaded = true
		call("load", a, unfiltered)
	end
	-- events before love.load (none in LÖVE's own loop) have no header to follow
	cb.update = function(dt: number)
		if loaded then
			w:frame(dt, os.time())
		end
		call("update", dt)
	end
	cb.keypressed = function(key: string, scancode: string, isrepeat: boolean)
		if loaded then
			w:key(key, isrepeat)
		end
		call("keypressed", key, scancode, isrepeat)
	end
	cb.keyreleased = function(key: string, scancode: string)
		if loaded then
			w:key_up(key)
		end
		call("keyreleased", key, scancode)
	end
	cb.textinput = function(text: string)
		if loaded then
			w:text(text)
		end
		call("textinput", text)
	end
	cb.gamepadpressed = function(joystick: any, button: string)
		if loaded then
			w:button(button)
		end
		call("gamepadpressed", joystick, button)
	end
	cb.gamepadreleased = function(joystick: any, button: string)
		if loaded then
			w:button_up(button)
		end
		call("gamepadreleased", joystick, button)
	end
	cb.gamepadaxis = function(joystick: any, axis: string, value: number)
		if loaded then
			w:axis(axis, value)
		end
		call("gamepadaxis", joystick, axis, value)
	end
	cb.focus = function(focused: boolean)
		if loaded then
			w:focus(focused)
		end
		call("focus", focused)
	end
	-- A mouse event SDL made from a touch (`istouch`) is not recorded: the replayed touch makes it again.
	cb.mousemoved = function(x: number, y: number, dx: number, dy: number, istouch: boolean)
		if loaded and not istouch then
			w:mouse_move(x, y, dx, dy)
		end
		call("mousemoved", x, y, dx, dy, istouch)
	end
	cb.mousepressed = function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
		if loaded and not istouch then
			w:mouse_down(button, x, y, presses)
		end
		call("mousepressed", x, y, button, istouch, presses)
	end
	cb.mousereleased = function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
		if loaded and not istouch then
			w:mouse_up(button, x, y, presses)
		end
		call("mousereleased", x, y, button, istouch, presses)
	end
	cb.wheelmoved = function(x: number, y: number)
		if loaded then
			w:wheel(x, y)
		end
		call("wheelmoved", x, y)
	end
	-- A touch's id is LÖVE's light userdata, different every run: the recording numbers fingers from 1 instead.
	local fingers: {any: integer} = {}
	local next_finger = 0
	local function finger(id: any): integer
		if not fingers[id] then
			next_finger = next_finger + 1
			fingers[id] = next_finger
		end
		return fingers[id]
	end
	cb.touchpressed = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
		if loaded then
			w:touch_down(finger(id), x, y, pressure)
		end
		call("touchpressed", id, x, y, dx, dy, pressure)
	end
	cb.touchmoved = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
		if loaded then
			w:touch_move(finger(id), x, y, pressure)
		end
		call("touchmoved", id, x, y, dx, dy, pressure)
	end
	cb.touchreleased = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
		if loaded then
			w:touch_up(finger(id), x, y, pressure)
			fingers[id] = nil
		end
		call("touchreleased", id, x, y, dx, dy, pressure)
	end
	return function()
		for _, name in ipairs(NAMES) do
			cb[name] = real[name]
		end
	end
end

-- Records this run into the save folder's `recordings/<date>-<time>.replay`. Wraps love.run, so the game's callbacks
-- (main.lua defines them after `e2e.attach` runs) are the ones recorded. Lines are written once a second of wall
-- clock, on quitting and before the error screen, so a crash keeps everything up to it.
function capture.install()
	local default_run = love.run
	-- a love.run main.lua sets after this one is kept, and run in this one's place, so it is still recorded
	local theirs: function(): any
	local function run(): function(): number | string | nil
		local game_run = (theirs() or default_run) as function(): function(): number | string | nil
		return game_run()
	end
	theirs = takeover.field(love as table, "run", function(): function(): number | string | nil
		love.filesystem.createDirectory("recordings")
		local path = "recordings/" .. (os.date("%Y%m%d-%H%M%S") as string) .. ".replay"
		local buffer: {string} = {}
		local last = os.time()
		local function flush()
			if #buffer > 0 then
				love.filesystem.append(path, table.concat(buffer))
				buffer = {}
			end
		end
		capture.start(function(line: string)
			buffer[#buffer + 1] = line .. "\n"
			local now = os.time()
			if now ~= last then
				last = now
				flush()
			end
		end, { extra = capture.extra(os.getenv("CHAPERONE_SAVES"), os.getenv("CHAPERONE_SAVE_FILES")) })
		local quit = love.quit
		love.quit = function(): boolean
			local abort = quit and quit()
			flush()
			return abort
		end
		local errorhandler = love.errorhandler
		love.errorhandler = function(msg: string): function(): number | string | nil
			flush()
			return errorhandler(msg)
		end
		return run()
	end)
end

return capture
