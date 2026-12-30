-- Agent runs: `t:agent(seed)` sets the game up from a run's seed the way `chaperone agent` does and returns the game
-- an agent plays, by action name, on the virtual keyboard, with timed frames.
local chaperone = require("chaperone")

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("plays a fresh game by action name", function(t)
		local game = t:agent({ purpose = "fresh" })
		local before = game.see().x
		game.pressed("right")
		game.frames(30)
		game.released("right")
		t:expect(game.see().x):to_be_greater_than(before)
		t:expect(game.knows("jump")):to_be(false)
		t:expect(game.perf().frames):to_be(30)
	end)

	s:test("starts from a seeded state, saved and reopened", function(t)
		local game = t:agent({ purpose = "seeded", x = 100, y = 100, score = 7 })
		t:expect(game.see().score):to_be(7)
		t:expect(t:read_save("save.txt")):to_be("7")
	end)

	s:test("clicks and taps through the virtual mouse and touchscreen", function(t)
		local game = t:agent({ purpose = "fresh" })
		game.point("click", true, 30, 40, 2)
		t:expect({ love.mouse.getPosition() }):to_equal({ 30, 40 })
		t:expect(love.mouse.isDown(2)):to_be(true)
		game.point("click", false, 30, 40, 2)
		t:expect(love.mouse.isDown(2)):to_be(false)
		game.point("tap", true, 5, 6, 1)
		t:expect(#love.touch.getTouches()):to_be(1)
		game.point("tap", false, 5, 6, 1)
		t:expect(#love.touch.getTouches()):to_be(0)
	end)
end)
