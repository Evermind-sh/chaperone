-- The menu: moving the selection with keys, the d-pad and the wheel, and the greeting that follows the wall clock.
local chaperone = require("chaperone")

-- The title's large text: Mesa on Linux blends three of its edge pixels to colours a Mac's GPU draws nowhere near them
local TEXT = { max_diff_pixels = 4 }

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("opens on the menu with Play selected", function(t)
		local game = t:get("game")
		t:frames(1)
		t:expect(game.screen):to_be("menu")
		t:expect(game.selected):to_be(1)
		t:screenshot("menu", TEXT)
	end)

	s:test("the arrow keys move the selection and wrap around", function(t)
		local game = t:get("game")
		t.keyboard:press("down")
		t:expect(game.selected):to_be(2)
		t.keyboard:press("up")
		t.keyboard:press("up")
		t:expect(game.selected):to_be(3)
	end)

	s:test("the d-pad and A start a round", function(t)
		local game = t:get("game")
		t.gamepad:press("dpdown")
		t:expect(game.selected):to_be(2)
		t.gamepad:press("dpup")
		t.gamepad:press("a")
		t:expect(game.screen):to_be("play")
		t:expect(game.daily):to_be_nil()
		t:expect(game.data.plays):to_be(1)
	end)

	s:test("the greeting follows the wall clock", function(t)
		local game = t:get("game")
		t:frames(1)
		t.clock:set({ year = 2026, month = 5, day = 20, hour = 18 })
		t:frames(1)
		t:screenshot("dusk", TEXT)
		t.clock:set({ year = 2026, month = 5, day = 20, hour = 23 })
		t:frames(1)
		-- the menu is drawn at night without the lantern, which only the garden uses
		t:screenshot("night", TEXT)
		t:expect(game.screen):to_be("menu")
	end)

	s:test("menu sounds are played", function(t)
		local sound = t:get("sound")
		t.keyboard:press("down")
		t:expect(sound.log):to_equal({ "click" })
	end)
end)
