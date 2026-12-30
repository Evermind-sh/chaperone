local chaperone = require("chaperone")

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset() -- an empty save folder, then love.load: a fresh install
	end)

	s:test("starts in the middle with no score", function(t)
		local game = t:get("game")
		t:expect(game.x):to_be(320)
		t:expect(game.score):to_be(0)
		t:screenshot("start")
	end)

	s:test("moves with the arrow keys", function(t)
		local game = t:get("game")
		t.keyboard:down("right")
		t:advance(0.5)
		t.keyboard:up("right")
		t:expect(game.x):to_be(380)
	end)

	s:test("moves with the d-pad", function(t)
		local game = t:get("game")
		t.gamepad:down("dpup")
		t:poll(function()
			return game.y <= 200
		end):to_be(true)
		t.gamepad:up("dpup")
	end)

	s:test("picks up the coin", function(t)
		local game = t:get("game")
		game.coin = { x = 340, y = 240 }
		t.keyboard:down("right")
		t:wait_for(function()
			return game.score == 1
		end, 2, "the coin picked up")
		t.keyboard:up("right")
		t:mark("picked up")
	end)

	s:test("greets by the hour of the wall clock", function(t)
		local game = t:get("game")
		t:expect(game.greeting()):to_be("Good morning")
		t.clock:advance(10 * 3600)
		t:frames(1)
		t:expect(game.greeting()):to_be("Good evening")
		t:screenshot("evening")
	end)

	s:test("keeps the score when it closes and opens again", function(t)
		local game = t:use("saved_game")
		t:expect(game.score):to_be(3)
		game.score = 5
		love.quit()
		t:expect(t:read_save("save.txt")):to_be("5")
		t:reload()
		t:expect(t:get("game").score):to_be(5)
	end)

	s:test("space resets the score", function(t)
		local game = t:get("game")
		game.score = 9
		t.keyboard:press("space")
		t:frames(1)
		t:expect(game.score):to_be(0)
	end)
end)
