-- The game's own love.run (loop.lua): chaperone steps it a frame at a time, on the virtual clock, rather than calling
-- love.update and love.draw itself.
local chaperone = require("chaperone")

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("each frame is a frame of the game's loop: two of its 1/120 s steps at 60 frames a second", function(t)
		local loop = t:get("loop")
		local steps, frames = loop.steps, loop.frames
		t:frames(30)
		t:expect(loop.frames - frames):to_be(30)
		t:expect(loop.steps - steps):to_be(60)
	end)

	s:test("its loop reads the frame's own dt from love.timer.step", function(t)
		local loop = t:get("loop")
		local steps = loop.steps
		t:step(0.1)
		t:expect(loop.steps - steps):to_be(12)
	end)

	s:test("a reload starts its loop again, which loads the game", function(t)
		local game = t:get("game")
		t.keyboard:press("return")
		t:expect(game.screen):to_be("play")
		t:reload()
		t:expect(game.screen):to_be("menu")
		local loop = t:get("loop")
		local frames = loop.frames
		t:frames(1)
		t:expect(loop.frames):to_be(frames + 1)
	end)

end)
