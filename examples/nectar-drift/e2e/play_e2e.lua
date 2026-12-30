-- A round: steering the moth, drinking nectar, the seed's garden, pausing and the end of the round.
local chaperone = require("chaperone")

local function play(t)
	t.keyboard:press("return")
	local game = t:get("game")
	t:expect(game.screen):to_be("play")
	return game
end

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("the moth drifts right at 140 pixels a second", function(t)
		local game = play(t)
		t.keyboard:hold("right", 0.5)
		t:expect(game.round.moth.x):to_be_close_to(310, 0.01)
		t:screenshot("drifted")
	end)

	s:test("the left stick steers too", function(t)
		local game = play(t)
		t.gamepad:axis("lefty", -1)
		t:advance(0.25)
		t.gamepad:axis("lefty", 0)
		t:expect(game.round.moth.y):to_be_close_to(145, 0.01)
	end)

	s:test("the same seed grows the same garden", function(t)
		local first = play(t).round.flowers
		t:reload()
		local again = play(t).round.flowers
		t:expect(again):to_equal(first)
		t:reload(8)
		t:expect(play(t).round.flowers).never:to_equal(first)
	end)

	s:test("drinking nectar scores and chimes", function(t)
		local game = play(t)
		local flower = game.round.flowers[1]
		game.round.moth.x, game.round.moth.y = flower.x, flower.y
		t:frames(1)
		t:expect(game.round.score):to_be(1)
		t:expect(flower.nectar):to_be(2)
		t:expect(t:get("sound").log):to_contain("chime")
		-- a flower rests half a second between sips
		t:advance(0.4)
		t:expect(game.round.score):to_be(1)
		t:advance(0.2)
		t:expect(game.round.score):to_be(2)
	end)

	s:test("escape pauses, and losing focus pauses too", function(t)
		local game = play(t)
		t.keyboard:press("escape")
		t:expect(game.paused):to_be(true)
		local left = game.round.time_left
		t:advance(1)
		t:expect(game.round.time_left):to_be(left)
		t.keyboard:press("return")
		t:expect(game.paused):to_be(false)
		t:focus(false)
		t:expect(game.paused):to_be(true)
		t.keyboard:press("escape")
		t:expect(game.screen):to_be("menu")
	end)

	s:test("the round ends after 30 seconds", function(t)
		local game = play(t)
		t:advance(29.9)
		t:expect(game.screen):to_be("play")
		t:poll(function()
			return game.screen
		end, 1):to_be("results")
		t:screenshot("results")
	end)
end)
