-- The daily garden over HTTP, with the game's client replaced by a fake (config.lua): the server's seed, the offline
-- fallback, and the score sent at the end.
local chaperone = require("chaperone")

local DAILY = "http://daily.nectar-drift.invalid/v1/daily?date=2026-05-20"
local SCORES = "http://daily.nectar-drift.invalid/v1/scores"

local function daily(t)
	t.keyboard:press("down")
	t.keyboard:press("return")
	return t:get("game")
end

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("the daily garden grows from the server's seed", function(t)
		t.store.http.routes[DAILY] = { "seed=4242\nname=Foxglove Friday\n" }
		local game = daily(t)
		t:expect(game.round.seed):to_be(4242)
		t:expect(game.status):to_be("Foxglove Friday")
		t:expect(t.store.http.requests[1].url):to_be(DAILY)
	end)

	s:test("offline, the daily garden grows from the date", function(t)
		local game = daily(t)
		t:expect(game.round.seed):to_be(20260520)
		t:expect(game.daily.online):to_be(false)
	end)

	s:test("the daily score is sent when the results close", function(t)
		local http = t.store.http
		http.routes[DAILY] = { "seed=4242\n" }
		http.routes[SCORES] = { "ok" }
		local game = daily(t)
		game.round.score = 2
		game.round.time_left = 0.01
		t:frames(1)
		t.keyboard:type("amy")
		t.keyboard:press("return")
		t.keyboard:press("return")
		t:expect(game.screen):to_be("menu")
		t:expect(http.requests[2]):to_equal({
			url = SCORES,
			method = "POST",
			body = "date=2026-05-20&name=AMY&score=2",
		})
		t:expect(game.status):to_be("Score sent")
	end)
end)
