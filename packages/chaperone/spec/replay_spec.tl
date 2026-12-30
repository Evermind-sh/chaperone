local assert = require("luassert")
local clock = require("chaperone.clock")
local context = require("chaperone.context")
local input = require("chaperone.input")
local replay = require("chaperone.replay")

local HEADER: replay.Header = {
	seed = 42,
	clock = 1767866400,
	mono = 2.5,
	args = { "--debug", "a b" },
	saves = {
		{ path = "game.db", data = "U1FM" },
		{ path = "dir/odd name.txt", data = "eA==" },
		{ path = "empty", data = "" },
	},
}

-- The lines a writer sends, collected.
local function lines(): {string}, replay.Writer
	local out: {string} = {}
	return out, replay.writer(function(line: string)
		out[#out + 1] = line
	end)
end

-- A short session through every kind of event.
local function session(w: replay.Writer)
	w:header(HEADER)
	w:key("right", false)
	w:frame(1 / 60, 1767866400)
	w:key("right", true)
	w:frame(1 / 60, 1767866400)
	w:key_up("right")
	w:text("a b%\n")
	w:button("a")
	w:button_up("a")
	w:axis("leftx", -0.25)
	w:focus(false)
	w:focus(true)
	w:frame(0.5, 1767866401)
end

local SESSION_LINES = {
	"game-replay 1",
	"seed 42",
	"clock 1767866400",
	"mono 2.5",
	"arg --debug",
	"arg a%20b",
	"save game.db U1FM",
	"save dir/odd%20name.txt eA==",
	"save empty -",
	"---",
	"key right",
	"frame 0.016666666666666666",
	"key right repeat",
	"frame 0.016666666666666666",
	"key_up right",
	"text a%20b%25%0A",
	"button a",
	"button_up a",
	"axis leftx -0.25",
	"focus 0",
	"focus 1",
	"wall 1767866401",
	"frame 0.5",
}

local function parse_error(text: string): string
	local ok, err = pcall(replay.parse, text)
	assert.is_false(ok)
	return tostring(err)
end

describe("e2e replay", function()
	it("writes the header, each event and each frame as a line, the wall clock only when it moves", function()
		local out, w = lines()
		session(w)
		assert.are.same(SESSION_LINES, out)
	end)

	it("wants the header before any frame", function()
		local _, w = lines()
		assert.has_error(function()
			w:frame(1 / 60, 0)
		end, "a recording's header comes before its frames")
	end)

	it("reads back what it wrote, to the last bit of every number", function()
		local rec = replay.parse(table.concat(SESSION_LINES, "\n") .. "\n")
		assert.are.same(HEADER, rec.header)
		assert.are.same({
			{ kind = "key", name = "right", flag = false },
			{ kind = "frame", value = 1 / 60 },
			{ kind = "key", name = "right", flag = true },
			{ kind = "frame", value = 1 / 60 },
			{ kind = "key_up", name = "right", flag = false },
			{ kind = "text", name = "a b%\n", flag = false },
			{ kind = "button", name = "a", flag = false },
			{ kind = "button_up", name = "a", flag = false },
			{ kind = "axis", name = "leftx", value = -0.25 },
			{ kind = "focus", flag = false },
			{ kind = "focus", flag = true },
			{ kind = "wall", value = 1767866401 },
			{ kind = "frame", value = 0.5 },
		}, rec.steps)
	end)

	it("reads a recording with no arguments, saves or steps", function()
		local rec = replay.parse("game-replay 1\nseed 1\nclock 10\nmono 0\n---")
		assert.are.same({ seed = 1, clock = 10, mono = 0, args = {}, saves = {} }, rec.header)
		assert.are.same({}, rec.steps)
	end)

	it("names the line of anything that isn't a recording", function()
		local head = "game-replay 1\nseed 1\nclock 10\nmono 0\n"
		assert.are.equal("replay line 1: not a chaperone replay", parse_error("PK\3\4"))
		assert.are.equal("replay line 1: version 2; this build reads 1", parse_error("game-replay 2\n"))
		assert.are.equal("replay line 1: version nil; this build reads 1", parse_error("game-replay"))
		assert.are.equal("replay line 2: unknown header line keys", parse_error("game-replay 1\nkeys a\n"))
		assert.are.equal("replay line 2: not a number: soon", parse_error("game-replay 1\nclock soon\n"))
		assert.are.equal("replay line 2: not a number: nil", parse_error("game-replay 1\nseed\n"))
		assert.are.equal("replay line 2: a save needs a path and its data", parse_error("game-replay 1\nsave a\n"))
		assert.are.equal(
			"replay line 3: the header needs seed, clock and mono",
			parse_error("game-replay 1\nseed 1\n---\n")
		)
		assert.are.equal("replay line 5: the header never ended (no ---)", parse_error(head))
		assert.are.equal("replay line 6: unknown step jump", parse_error(head .. "---\njump 1\n"))
		assert.are.equal("replay line 6: axis takes 2 values", parse_error(head .. "---\naxis leftx\n"))
		assert.are.equal("replay line 6: key takes 1 values", parse_error(head .. "---\nkey a again\n"))
		assert.are.equal("replay line 6: frame takes 1 values", parse_error(head .. "---\nframe\n"))
		assert.are.equal("replay line 6: not a number: fast", parse_error(head .. "---\nframe fast\n"))
	end)

	it("plays the steps onto a target, each frame with the wall clock the game saw", function()
		local out, w = lines()
		session(w)
		local log: {string} = {}
		local function add(s: string)
			log[#log + 1] = s
		end
		local target: replay.Target = {
			key = function(_: replay.Target, key: string, isrepeat: boolean)
				add("key " .. key .. (isrepeat and " repeat" or ""))
			end,
			key_up = function(_: replay.Target, key: string)
				add("key_up " .. key)
			end,
			text = function(_: replay.Target, text: string)
				add("text " .. text)
			end,
			button = function(_: replay.Target, button: string)
				add("button " .. button)
			end,
			button_up = function(_: replay.Target, button: string)
				add("button_up " .. button)
			end,
			axis = function(_: replay.Target, axis: string, value: number)
				add(("axis %s %g"):format(axis, value))
			end,
			focus = function(_: replay.Target, focused: boolean)
				add("focus " .. tostring(focused))
			end,
			frame = function(_: replay.Target, dt: number, wall: number)
				add(("frame %g %.0f"):format(dt, wall))
			end,
		}
		replay.play(replay.parse(table.concat(out, "\n")), target)
		assert.are.same({
			"key right",
			"frame 0.0166667 1767866400",
			"key right repeat",
			"frame 0.0166667 1767866400",
			"key_up right",
			"text a b%\n",
			"button a",
			"button_up a",
			"axis leftx -0.25",
			"focus false",
			"focus true",
			"frame 0.5 1767866401",
		}, log)
	end)

	it("keeps the save folder's files but recordings, backups, logs and SQLite's shared memory", function()
		assert.is_true(replay.keeps("game.db"))
		assert.is_true(replay.keeps("game.db-wal"))
		assert.is_true(replay.keeps("settings/prefs.txt"))
		assert.is_false(replay.keeps("game.db-shm"))
		assert.is_false(replay.keeps("recordings/20261121-101500.replay"))
		assert.is_false(replay.keeps("backups/2026-11-20.db"))
		assert.is_false(replay.keeps("logs/game.log"))
	end)

	it("restores the saves and clocks, loads with the seed and arguments, then drives the game", function()
		local out, w = lines()
		session(w)
		local log: {string} = {}
		local function add(s: string)
			log[#log + 1] = s
		end
		local sink: input.Sink = {
			keypressed = function(key: string, _: string, isrepeat: boolean)
				add("keypressed " .. key .. (isrepeat and " repeat" or ""))
			end,
			keyreleased = function(key: string)
				add("keyreleased " .. key)
			end,
			textinput = function(text: string)
				add("textinput " .. text)
			end,
			gamepadpressed = function(button: string)
				add("gamepadpressed " .. button)
			end,
			gamepadreleased = function(button: string)
				add("gamepadreleased " .. button)
			end,
			gamepadaxis = function(axis: string, value: number)
				add(("gamepadaxis %s %g"):format(axis, value))
			end,
		}
		local function no_frames(_: integer)
			error("a replay steps only its recorded frames")
		end
		local c = clock.new(0)
		c.mono = 99
		local t: context.T = {
			clock = c,
			keyboard = input.keyboard(sink, no_frames, 1 / 60),
			gamepad = input.gamepad(sink, no_frames, 1 / 60),
		}
		function t:clear()
			add("clear")
		end
		function t:write_save(path: string, contents: string)
			add("save " .. path .. " " .. contents)
		end
		function t:reload(seed?: integer, args?: {string})
			add(("reload %d %s at %.0f %g"):format(seed, table.concat(args, ","), self.clock.wall, self.clock.mono))
		end
		function t:focus(focused: boolean)
			add("focus " .. tostring(focused))
		end
		function t:step(dt: number, wall?: number)
			add(("step %g %.0f"):format(dt, wall))
		end
		replay.run(replay.parse(table.concat(out, "\n")), t, function(data: string): string
			return "<" .. data .. ">"
		end)
		assert.are.same({
			"clear",
			"save game.db <U1FM>",
			"save dir/odd name.txt <eA==>",
			"save empty <>",
			"reload 42 --debug,a b at 1767866400 2.5",
			"keypressed right",
			"step 0.0166667 1767866400",
			"keypressed right repeat",
			"step 0.0166667 1767866400",
			"keyreleased right",
			"textinput a b%\n",
			"gamepadpressed a",
			"gamepadreleased a",
			"gamepadaxis leftx -0.25",
			"focus false",
			"focus true",
			"step 0.5 1767866401",
		}, log)
	end)
end)
