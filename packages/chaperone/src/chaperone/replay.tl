-- Recordings of real play, and replaying them through the e2e driver. A
-- recording is a text file: a header (the random seed, both clocks, love.load's arguments and every save file as it
-- was when the game loaded), then one line per input event and one per frame, with the frame's dt and, when it
-- changed, the wall clock. Replaying restores the save folder, loads the game with the same seed and arguments, and
-- steps it frame by frame with the recorded dts, input and wall clock, so what happened in real play happens again
-- under the driver. This module only reads and writes the format and plays steps onto a target; chaperone.capture is
-- the LÖVE side that records.
local type context = require("chaperone.context")

local record replay
	-- A file of the save folder when the game loaded, base64 encoded.
	record Save
		path: string
		data: string
	end

	-- What the game started from.
	record Header
		-- love.math's and math.random's seed.
		seed: integer
		-- os.time() at love.load.
		clock: number
		-- love.timer.getTime() at love.load.
		mono: number
		-- love.load's arguments.
		args: {string}
		saves: {Save}
	end

	-- One line after the header. `kind` is the line's first word: key, key_up, text, button, button_up, axis, focus,
	-- wall, frame, and since version 2 mouse_move, mouse_down, mouse_up, wheel, touch_down, touch_move or touch_up.
	record Step
		kind: string
		-- The key, button or axis; the text typed.
		name: string
		-- An axis's position, a frame's dt or the wall clock.
		value: number
		-- A key's auto-repeat; focus gained.
		flag: boolean
		-- A pointer's position, motion and pressure; a wheel's turn is dx, dy.
		x: number
		y: number
		dx: number
		dy: number
		pressure: number
		-- A mouse button and its click count; a finger's number in the recording.
		button: integer
		presses: integer
		id: integer
	end

	record Recording
		header: Header
		steps: {Step}
	end

	-- Receives a recording's events, in order.
	record Writer
		header: function(self: Writer, h: Header)
		key: function(self: Writer, key: string, isrepeat: boolean)
		key_up: function(self: Writer, key: string)
		text: function(self: Writer, text: string)
		button: function(self: Writer, button: string)
		button_up: function(self: Writer, button: string)
		axis: function(self: Writer, axis: string, value: number)
		focus: function(self: Writer, focused: boolean)
		mouse_move: function(self: Writer, x: number, y: number, dx: number, dy: number)
		mouse_down: function(self: Writer, button: integer, x: number, y: number, presses: integer)
		mouse_up: function(self: Writer, button: integer, x: number, y: number, presses: integer)
		wheel: function(self: Writer, dx: number, dy: number)
		-- A finger by its number in the recording, from 1.
		touch_down: function(self: Writer, id: integer, x: number, y: number, pressure: number)
		touch_move: function(self: Writer, id: integer, x: number, y: number, pressure: number)
		touch_up: function(self: Writer, id: integer, x: number, y: number, pressure: number)
		-- One love.update of `dt` seconds with os.time() at `wall`.
		frame: function(self: Writer, dt: number, wall: number)
	end

	-- Where `play` sends a recording's steps: the same calls a Writer takes, after the header.
	record Target
		key: function(self: Target, key: string, isrepeat: boolean)
		key_up: function(self: Target, key: string)
		text: function(self: Target, text: string)
		button: function(self: Target, button: string)
		button_up: function(self: Target, button: string)
		axis: function(self: Target, axis: string, value: number)
		focus: function(self: Target, focused: boolean)
		mouse_move: function(self: Target, x: number, y: number, dx: number, dy: number)
		mouse_down: function(self: Target, button: integer, x: number, y: number, presses: integer)
		mouse_up: function(self: Target, button: integer, x: number, y: number, presses: integer)
		wheel: function(self: Target, dx: number, dy: number)
		-- A finger by its number in the recording, from 1.
		touch_down: function(self: Target, id: integer, x: number, y: number, pressure: number)
		touch_move: function(self: Target, id: integer, x: number, y: number, pressure: number)
		touch_up: function(self: Target, id: integer, x: number, y: number, pressure: number)
		frame: function(self: Target, dt: number, wall: number)
	end

	-- Decodes a Save's data (love.data.decode with base64).
	type Decode = function(data: string): string
end

local MAGIC = "game-replay"
-- Version 2 added the mouse and touch lines; a version 1 file reads as before.
local VERSION = 2
local READS: {string: boolean} = { ["1"] = true, ["2"] = true }

-- Every byte that would split a line into words, or end it, and the escape character itself.
local function escape(s: string): string
	return (s:gsub("[%%%s%c]", function(ch: string): string
		return ("%%%02X"):format(ch:byte())
	end))
end

local function unescape(s: string): string
	return (s:gsub("%%(%x%x)", function(hex: string): string
		return string.char(tonumber(hex, 16) as integer)
	end))
end

-- Numbers round-trip exactly: a frame's dt is replayed to the last bit.
local function number(n: number): string
	return ("%.17g"):format(n)
end

-- A writer sending each line (without its newline) to `write`.
function replay.writer(write: function(line: string)): replay.Writer
	local w: replay.Writer = {}
	local wall: number
	local function line(kind: string, ...: string)
		write(table.concat({ kind, ... }, " "))
	end
	function w:header(h: replay.Header)
		line(MAGIC, tostring(VERSION))
		line("seed", tostring(h.seed))
		line("clock", number(h.clock))
		line("mono", number(h.mono))
		for _, a in ipairs(h.args) do
			line("arg", escape(a))
		end
		for _, s in ipairs(h.saves) do
			-- "-" (never base64) stands for an empty file, so the line keeps its word
			line("save", escape(s.path), s.data == "" and "-" or s.data)
		end
		line("---")
		wall = h.clock
	end
	function w:key(key: string, isrepeat: boolean)
		if isrepeat then
			line("key", escape(key), "repeat")
		else
			line("key", escape(key))
		end
	end
	function w:key_up(key: string)
		line("key_up", escape(key))
	end
	function w:text(text: string)
		line("text", escape(text))
	end
	function w:button(button: string)
		line("button", escape(button))
	end
	function w:button_up(button: string)
		line("button_up", escape(button))
	end
	function w:axis(axis: string, value: number)
		line("axis", escape(axis), number(value))
	end
	function w:focus(focused: boolean)
		line("focus", focused and "1" or "0")
	end
	function w:mouse_move(x: number, y: number, dx: number, dy: number)
		line("mouse_move", number(x), number(y), number(dx), number(dy))
	end
	function w:mouse_down(button: integer, x: number, y: number, presses: integer)
		line("mouse_down", tostring(button), number(x), number(y), tostring(presses))
	end
	function w:mouse_up(button: integer, x: number, y: number, presses: integer)
		line("mouse_up", tostring(button), number(x), number(y), tostring(presses))
	end
	function w:wheel(dx: number, dy: number)
		line("wheel", number(dx), number(dy))
	end
	function w:touch_down(id: integer, x: number, y: number, pressure: number)
		line("touch_down", tostring(id), number(x), number(y), number(pressure))
	end
	function w:touch_move(id: integer, x: number, y: number, pressure: number)
		line("touch_move", tostring(id), number(x), number(y), number(pressure))
	end
	function w:touch_up(id: integer, x: number, y: number, pressure: number)
		line("touch_up", tostring(id), number(x), number(y), number(pressure))
	end
	function w:frame(dt: number, now: number)
		assert(wall, "a recording's header comes before its frames")
		if now ~= wall then
			wall = now
			line("wall", number(now))
		end
		line("frame", number(dt))
	end
	return w
end

-- How many words each step line has after its kind (key also takes an optional "repeat").
local ARITY: {string: integer} = {
	key = 1,
	key_up = 1,
	text = 1,
	button = 1,
	button_up = 1,
	axis = 2,
	focus = 1,
	wall = 1,
	frame = 1,
	mouse_move = 4,
	mouse_down = 4,
	mouse_up = 4,
	wheel = 2,
	touch_down = 4,
	touch_move = 4,
	touch_up = 4,
}

local function words(s: string): {string}
	local out: {string} = {}
	for word in s:gmatch("%S+") do
		out[#out + 1] = word
	end
	return out
end

-- The recording in `text`. Raises, naming the line, on anything that isn't one.
function replay.parse(text: string): replay.Recording
	local h: replay.Header = { args = {}, saves = {} }
	local steps: {replay.Step} = {}
	local n = 0
	local in_header = true
	local function fail(what: string)
		error(("replay line %d: %s"):format(n, what), 0)
	end
	local function num(s: string): number
		local v = tonumber(s)
		if not v then
			fail("not a number: " .. tostring(s))
		end
		return v
	end
	for raw in (text .. "\n"):gmatch("([^\n]*)\n") do
		n = n + 1
		local w = words(raw)
		local kind = w[1]
		if n == 1 then
			if kind ~= MAGIC then
				fail("not a chaperone replay")
			end
			if not READS[w[2] or ""] then
				fail(("version %s; this build reads 1 to %d"):format(tostring(w[2]), VERSION))
			end
		elseif not kind then
			-- blank lines (the file's last newline) say nothing
		elseif in_header then
			if kind == "seed" then
				h.seed = math.floor(num(w[2]))
			elseif kind == "clock" then
				h.clock = num(w[2])
			elseif kind == "mono" then
				h.mono = num(w[2])
			elseif kind == "arg" then
				h.args[#h.args + 1] = unescape(w[2] or "")
			elseif kind == "save" then
				if not w[3] then
					fail("a save needs a path and its data")
				end
				h.saves[#h.saves + 1] = { path = unescape(w[2]), data = w[3] == "-" and "" or w[3] }
			elseif kind == "---" then
				if not (h.seed and h.clock and h.mono) then
					fail("the header needs seed, clock and mono")
				end
				in_header = false
			else
				fail("unknown header line " .. kind)
			end
		else
			local arity = ARITY[kind]
			if not arity then
				fail("unknown step " .. kind)
			end
			local extra = kind == "key" and w[3] == "repeat" and 1 or 0
			if #w ~= arity + 1 + extra then
				fail(("%s takes %d values"):format(kind, arity))
			end
			local s: replay.Step = { kind = kind }
			local function whole(word: string): integer
				local v = num(word)
				if v % 1 ~= 0 then
					fail("not a whole number: " .. word)
				end
				return math.floor(v)
			end
			if kind == "mouse_move" then
				s.x, s.y, s.dx, s.dy = num(w[2]), num(w[3]), num(w[4]), num(w[5])
			elseif kind == "mouse_down" or kind == "mouse_up" then
				s.button, s.x, s.y, s.presses = whole(w[2]), num(w[3]), num(w[4]), whole(w[5])
			elseif kind == "wheel" then
				s.dx, s.dy = num(w[2]), num(w[3])
			elseif kind:match("^touch_") then
				s.id, s.x, s.y, s.pressure = whole(w[2]), num(w[3]), num(w[4]), num(w[5])
			elseif kind == "axis" then
				s.name, s.value = unescape(w[2]), num(w[3])
			elseif kind == "wall" or kind == "frame" then
				s.value = num(w[2])
			elseif kind == "focus" then
				s.flag = w[2] == "1"
			else
				s.name, s.flag = unescape(w[2]), extra == 1
			end
			steps[#steps + 1] = s
		end
	end
	if in_header then
		fail("the header never ended (no ---)")
	end
	return { header = h, steps = steps }
end

-- Sends `rec`'s steps to `target` in order; frames carry the wall clock the game saw.
function replay.play(rec: replay.Recording, target: replay.Target)
	local wall = rec.header.clock
	for _, s in ipairs(rec.steps) do
		local kind = s.kind
		if kind == "wall" then
			wall = s.value
		elseif kind == "frame" then
			target:frame(s.value, wall)
		elseif kind == "key" then
			target:key(s.name, s.flag)
		elseif kind == "key_up" then
			target:key_up(s.name)
		elseif kind == "text" then
			target:text(s.name)
		elseif kind == "button" then
			target:button(s.name)
		elseif kind == "button_up" then
			target:button_up(s.name)
		elseif kind == "axis" then
			target:axis(s.name, s.value)
		elseif kind == "mouse_move" then
			target:mouse_move(s.x, s.y, s.dx, s.dy)
		elseif kind == "mouse_down" then
			target:mouse_down(s.button, s.x, s.y, s.presses)
		elseif kind == "mouse_up" then
			target:mouse_up(s.button, s.x, s.y, s.presses)
		elseif kind == "wheel" then
			target:wheel(s.dx, s.dy)
		elseif kind == "touch_down" then
			target:touch_down(s.id, s.x, s.y, s.pressure)
		elseif kind == "touch_move" then
			target:touch_move(s.id, s.x, s.y, s.pressure)
		elseif kind == "touch_up" then
			target:touch_up(s.id, s.x, s.y, s.pressure)
		else
			target:focus(s.flag)
		end
	end
end

-- Whether a save-folder file belongs in a recording: not other recordings, the daily backups or the logs (the game
-- only writes them while playing) or SQLite's shared-memory index (rebuilt from the -wal file when the database opens).
function replay.keeps(path: string): boolean
	return not (path:match("^recordings/") or path:match("^backups/") or path:match("^logs/") or path:match("%-shm$"))
end

-- Replays `rec` in an e2e run: restores its save folder and clocks, loads the game with its seed and arguments, and
-- plays every step through the virtual input. Nothing may have the database open (`--replay` skips the first load;
-- a spec closes the game with love.quit first).
function replay.run(rec: replay.Recording, t: context.T, decode: replay.Decode)
	local h = rec.header
	t:clear()
	for _, s in ipairs(h.saves) do
		t:write_save(s.path, decode(s.data))
	end
	t.clock:set(h.clock)
	t.clock.mono = h.mono
	t:reload(h.seed, h.args)
	local target: replay.Target = {}
	-- the keyboard reports a repeat itself when the key is still held
	function target:key(key: string, _: boolean)
		t.keyboard:down(key)
	end
	function target:key_up(key: string)
		t.keyboard:up(key)
	end
	function target:text(text: string)
		t.keyboard:input(text)
	end
	function target:button(button: string)
		t.gamepad:down(button)
	end
	function target:button_up(button: string)
		t.gamepad:up(button)
	end
	function target:axis(axis: string, value: number)
		t.gamepad:axis(axis, value)
	end
	function target:focus(focused: boolean)
		t:focus(focused)
	end
	-- a press or release happens where it happened: the pointer is put there first, without a motion of its own
	-- (the motion that brought it there has its own line)
	local mouse = t.mouse
	function target:mouse_move(x: number, y: number, dx: number, dy: number)
		mouse:motion(x, y, dx, dy)
	end
	function target:mouse_down(button: integer, x: number, y: number, presses: integer)
		mouse.x, mouse.y = x, y
		mouse:down(button, presses)
	end
	function target:mouse_up(button: integer, x: number, y: number, presses: integer)
		mouse.x, mouse.y = x, y
		mouse:up(button, presses)
	end
	function target:wheel(dx: number, dy: number)
		mouse:wheel(dx, dy)
	end
	function target:touch_down(id: integer, x: number, y: number, pressure: number)
		t.touch:down(id, x, y, pressure)
	end
	function target:touch_move(id: integer, x: number, y: number, pressure: number)
		t.touch:move(id, x, y, pressure)
	end
	function target:touch_up(id: integer, _: number, _: number, _: number)
		t.touch:up(id)
	end
	function target:frame(dt: number, wall: number)
		t:step(dt, wall)
	end
	replay.play(rec, target)
end

return replay
