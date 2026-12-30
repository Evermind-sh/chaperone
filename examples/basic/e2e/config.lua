-- The project config: project-wide hooks, fixtures and defaults for every spec file (chaperone.config).
local chaperone = require("chaperone")

return chaperone.config({
	-- 2026-03-14 09:00 UTC, so the greeting and screenshots don't depend on when the specs run
	clock = { year = 2026, month = 3, day = 14, hour = 9, min = 0, sec = 0 },
	seed = 42,
	marks = require("marks"),
	fixtures = {
		-- A game with three points saved, opened as a player would find it.
		saved_game = function(t)
			t:write_save("save.txt", "3")
			t:reload()
			return t:get("game"), function() end
		end,
	},
})
