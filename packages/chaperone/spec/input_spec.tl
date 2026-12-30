local assert = require("luassert")
local input = require("chaperone.input")

-- A sink recording every event as a string, and a stepper recording frames between them as "frame".
local function recorder(): input.Sink, {string}, input.Step
	local log: {string} = {}
	local function add(s: string)
		log[#log + 1] = s
	end
	local sink: input.Sink = {
		keypressed = function(key: string, _: string, isrepeat: boolean)
			add("press " .. key .. (isrepeat and " repeat" or ""))
		end,
		keyreleased = function(key: string)
			add("release " .. key)
		end,
		textinput = function(text: string)
			add("text " .. text)
		end,
		gamepadpressed = function(button: string)
			add("pad " .. button)
		end,
		gamepadreleased = function(button: string)
			add("unpad " .. button)
		end,
		gamepadaxis = function(axis: string, value: number)
			add(("axis %s %g"):format(axis, value))
		end,
	}
	local function step(n: integer)
		for _ = 1, n do
			add("frame")
		end
	end
	return sink, log, step
end

describe("e2e input", function()
	it("presses a key for one frame and holds one for its game time", function()
		local sink, log, step = recorder()
		local k = input.keyboard(sink, step, 0.25)
		k:press("a")
		k:hold("left", 0.6)
		assert.are.same({
			"press a",
			"frame",
			"release a",
			"press left",
			"frame",
			"frame",
			"release left",
		}, log)
	end)

	it("tracks held keys, repeats and releasing everything", function()
		local sink, log, step = recorder()
		local k = input.keyboard(sink, step, 1 / 60)
		k:down("x")
		k:down("x")
		k:down("a")
		assert.is_true(k:is_down("z", "x"))
		assert.is_false(k:is_down("z"))
		k:up("q")
		k:release_all()
		assert.is_false(k:is_down("a", "x"))
		assert.are.same({ "press x", "press x repeat", "press a", "release a", "release x" }, log)
	end)

	it("types text one character a frame, keeping multibyte characters whole", function()
		local sink, log, step = recorder()
		input.keyboard(sink, step, 1 / 60):type("hé!")
		assert.are.same({ "text h", "frame", "text é", "frame", "text !", "frame" }, log)
	end)

	it("sends replayed text as one event without stepping", function()
		local sink, log, step = recorder()
		input.keyboard(sink, step, 1 / 60):input("hé!")
		assert.are.same({ "text hé!" }, log)
	end)

	it("drives gamepad buttons and clamped axes, and resets them", function()
		local sink, log, step = recorder()
		local g = input.gamepad(sink, step, 1 / 60)
		g:press("a")
		g:down("b")
		g:down("b")
		g:axis("leftx", 2)
		g:axis("leftx", 1)
		assert.are.equal(1, g:get_axis("leftx"))
		assert.are.equal(0, g:get_axis("lefty"))
		assert.is_true(g:is_down("b"))
		g:hold("x", 3 / 60)
		assert.is_false(g:is_down("x"))
		g:release_all()
		assert.are.equal(0, g:get_axis("leftx"))
		assert.are.same({
			"pad a",
			"frame",
			"unpad a",
			"pad b",
			"axis leftx 1",
			"pad x",
			"frame",
			"frame",
			"frame",
			"unpad x",
			"unpad b",
			"axis leftx 0",
		}, log)
	end)
end)
