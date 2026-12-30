local assert = require("luassert")
local operations = require("chaperone.operations")

describe("timed operations", function()
	it("skips warmup, records only actual calls and restores inherited methods", function()
		local t = 0.0
		local record Actor
			sum: number
			move: function(Actor, number)
		end
		local methods = {
			move = function(a: Actor, pixels: number)
				a.sum = a.sum + pixels
				t = t + pixels / 1000
			end,
		}
		local actor = setmetatable({ sum = 0 } as Actor, { __index = methods })
		local other = { move = methods.move }
		local w = operations.watch({
			move = { object = actor, method = "move" },
			unused = { object = other, method = "move" },
		}, function(): number
			return t
		end)
		actor:move(30)
		w.active = true
		actor:move(2)
		actor:move(4)
		local report = operations.finish(w)
		assert.equal(36, actor.sum)
		assert.is_nil(rawget(actor, "move"))
		assert.equal(other.move, methods.move)
		assert.equal(0, report.unused.calls)
		assert.equal(2, report.move.calls)
		assert.near(3, report.move.ms.mean, 1e-9)
		assert.near(4, report.move.ms.p95, 1e-9)
	end)
end)
