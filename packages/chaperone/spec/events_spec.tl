-- chaperone.events: the game's own event queue, and love.event over it.
local assert = require("luassert")
local events = require("chaperone.events")

describe("events", function()
	it("hands events back in order, with their arguments, nil ones included", function()
		local q = events.new()
		q:push("a", 1, nil, 3)
		q:push("b")
		local seen: {{any}} = {}
		for name, x, y, z in q:poll() do
			seen[#seen + 1] = { name, x, y, z }
		end
		assert.same({ { "a", 1, nil, 3 }, { "b" } }, seen)
		assert.is_nil(q:take())
	end)

	it("puts love.event's functions over the queue", function()
		local q = events.new()
		local f = events.functions(q)
		local push = f.push as function(string, ...: any)
		local quit = f.quit as function(?any)
		local wait = f.wait as function(): any...
		push("custom", "x")
		quit()
		quit("restart")
		(f.pump as function())()
		assert.same({ "custom", "x" }, { wait() })
		local names: {any} = {}
		for name, status in (f.poll as function(): function(): any...)() do
			names[#names + 1] = name
			names[#names + 1] = status
		end
		assert.same({ "quit", 0, "quit", "restart" }, names)
		assert.is_nil((wait()))
		push("left over")
		(f.clear as function())()
		assert.is_nil(q:take())
	end)
end)
