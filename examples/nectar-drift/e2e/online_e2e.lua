-- The daily garden over HTTP, answered by routes on the blocked network: the server's seed, the offline fallback (no
-- route), a server that times out, and the score sent at the end.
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
		t:route(DAILY, { body = "seed=4242\nname=Foxglove Friday\n" })
		local game = daily(t)
		t:expect(game.round.seed):to_be(4242)
		t:expect(game.status):to_be("Foxglove Friday")
		t:expect(t:requests()[1].method):to_be("GET")
		t:expect(t:requests()[1].url):to_be(DAILY)
	end)

	s:test("offline, the daily garden grows from the date", function(t)
		local game = daily(t)
		t:expect(game.round.seed):to_be(20260520)
		t:expect(game.daily.online):to_be(false)
		t:expect(#t:requests()):to_be(1)
	end)

	s:test("a server that times out is the same as none", function(t)
		t:route("http://daily.nectar-drift.invalid/*", { error = "timeout" })
		local game = daily(t)
		t:expect(game.round.seed):to_be(20260520)
	end)

	s:test("a server error is the same as none", function(t)
		t:route("GET " .. DAILY, { status = 503, body = "down" })
		local game = daily(t)
		t:expect(game.round.seed):to_be(20260520)
	end)

	s:test("the daily score is sent when the results close", function(t)
		t:route(DAILY, { body = "seed=4242\n" })
		local sent
		t:route("POST " .. SCORES, function(request)
			sent = request.body
			return { body = "ok" }
		end)
		local game = daily(t)
		game.round.score = 2
		game.round.time_left = 0.01
		t:frames(1)
		t.keyboard:type("amy")
		t.keyboard:press("return")
		t.keyboard:press("return")
		t:expect(game.screen):to_be("menu")
		t:expect(sent):to_be("date=2026-05-20&name=AMY&score=2")
		t:expect(t:requests()[2].url):to_be(SCORES)
		t:expect(game.status):to_be("Score sent")
	end)
end)
