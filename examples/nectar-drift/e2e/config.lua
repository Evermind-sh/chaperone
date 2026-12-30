-- The project config for Nectar Drift's specs (chaperone.config). Sound is virtual and the network blocked, as in
-- every e2e run: a spec makes no noise and reaches no server, and the daily garden's server answers only where a spec
-- gives it a route (t:route).
local chaperone = require("chaperone")

return chaperone.config({
	-- 2026-05-20 10:00 UTC: daytime, so the garden is lit unless a spec moves the clock
	clock = { year = 2026, month = 5, day = 20, hour = 10, min = 0, sec = 0 },
	seed = 7,
	marks = require("marks"),
})
