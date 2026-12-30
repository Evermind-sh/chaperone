-- Record and replay: a session recorded with chaperone.capture, the way CHAPERONE_RECORD=1 records real play, replays
-- through the driver's virtual input to the same game state. The spec's own input stands in for the player's:
-- capture records what reaches the game's callbacks, wherever it came from.
local capture = require("chaperone.capture")
local chaperone = require("chaperone")
local replay = require("chaperone.replay")

local function state(t)
	local game = t:get("game")
	return { x = game.x, y = game.y, score = game.score, coin = game.coin, random = love.math.getRandomState() }
end

local function decode(data)
	return love.data.decode("string", "base64", data)
end

return chaperone.file(function(s)
	s:test("a recorded session replays to the same state", function(t)
		t:reset()
		t:write_save("save.txt", "4")
		local lines = {}
		local stop = capture.start(function(line)
			lines[#lines + 1] = line
		end, { seed = 7 })
		t:reload()
		t:frames(2)
		local start = state(t)
		t.keyboard:hold("right", 0.5)
		t.gamepad:down("dpdown")
		t:advance(0.5)
		t.gamepad:up("dpdown")
		-- a wall clock jump, as a machine put to sleep sees
		t.clock:advance(90)
		t:frames(30)
		t.keyboard:press("space")
		t:frames(10)
		stop()
		local recorded = state(t)
		t:expect(recorded.x ~= start.x or recorded.y ~= start.y):to_be(true)

		love.quit()
		local rec = replay.parse(table.concat(lines, "\n"))
		t:expect(#rec.header.saves > 0):to_be(true)
		replay.run(rec, t, decode)
		t:expect(state(t)):to_equal(recorded)
	end)

	s:test("a replay with a frame dropped ends somewhere else", function(t)
		t:reset()
		local lines = {}
		local stop = capture.start(function(line)
			lines[#lines + 1] = line
		end, { seed = 3 })
		t:reload()
		t.keyboard:hold("left", 0.5)
		t:frames(5)
		stop()
		local recorded = state(t)
		-- the first frame after the key went down: the dot moves on it, so without it the dot stops short
		local held = false
		for i, line in ipairs(lines) do
			held = held or line:match("^key left") ~= nil
			if held and line:match("^frame ") then
				table.remove(lines, i)
				break
			end
		end
		love.quit()
		replay.run(replay.parse(table.concat(lines, "\n")), t, decode)
		t:expect(state(t).x ~= recorded.x):to_be(true)
	end)
end)
