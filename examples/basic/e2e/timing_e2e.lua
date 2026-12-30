-- Timed and measured runs: `t:timed` times the frames a body steps on the real clock and sums them up as a load;
-- `t:measure` runs real frames and times them in parts. The numbers depend on the machine, so these check the shape.
local chaperone = require("chaperone")

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("times a load", function(t)
		local moment = t:timed("reload", function()
			return "playing"
		end, function()
			t:reload()
			t:frames(10)
		end)
		t:expect(moment ~= nil):to_be(true)
	end)

	s:test("measures frames in parts", function(t)
		local results = t:measure("playing", {
			warmup = 5,
			counters = function()
				return { score = t:get("game").score }
			end,
		})
		t:expect(#results > 0):to_be(true)
	end)
end)
