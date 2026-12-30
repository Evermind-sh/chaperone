-- The project config for Nectar Drift's specs (chaperone.config).
local chaperone = require("chaperone")
local fake_http = require("e2e.fake_http")

return chaperone.config({
	-- 2026-05-20 10:00 UTC: daytime, so the garden is lit unless a spec moves the clock
	clock = { year = 2026, month = 5, day = 20, hour = 10, min = 0, sec = 0 },
	seed = 7,
	marks = require("marks"),
	setup = function()
		-- a spec run makes no noise on the machine running it
		love.audio.setVolume(0)
	end,
	before_each = function(t)
		-- no spec reaches the real network: the game's HTTP client is a fake that answers nothing, unless a spec
		-- gives it routes
		t.store.http = fake_http.install({})
	end,
	after_each = function(t)
		t.store.http.remove()
	end,
})
