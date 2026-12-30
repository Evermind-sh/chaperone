local assert = require("luassert")
local measure = require("chaperone.measure")

-- A frame of `ms` milliseconds split as given, with no allocation and one draw call unless told otherwise.
local function frame(ms: number, parts?: {string: number}): measure.Sample
	local p = parts or {}
	return {
		frame = ms / 1000,
		update = (p.update or 0) / 1000,
		draw = (p.draw or 0) / 1000,
		present = (p.present or 0) / 1000,
		kb = p.kb or 0,
		kb_update = p.kb_update or 0,
		kb_draw = p.kb_draw or 0,
		drawcalls = math.floor(p.calls or 1),
		batched = 0,
		canvas_switches = 2,
		shader_switches = math.floor(p.shaders or 0),
	}
end

describe("e2e measure", function()
	it("spreads a run's values as nearest-rank percentiles in milliseconds", function()
		local values: {number} = {}
		-- 1 ms to 100 ms, shuffled: the p95 of 100 values is the 95th, the p50 the 50th
		for i = 100, 1, -1 do
			values[#values + 1] = i / 1000
		end
		local s = measure.spread(values)
		assert.are.near(50.5, s.mean, 1e-9)
		assert.are.near(50, s.p50, 1e-9)
		assert.are.near(95, s.p95, 1e-9)
		assert.are.near(99, s.p99, 1e-9)
		assert.are.near(100, s.max, 1e-9)
		assert.are.same({ mean = 0, p50 = 0, p95 = 0, p99 = 0, max = 0 }, measure.spread({}))
		-- one value is every percentile
		assert.are.near(7, measure.spread({ 0.007 }).p95, 1e-9)
	end)

	it("splits each frame into update, draw, present and the rest", function()
		local run = measure.new()
		measure.add(run, frame(20, { update = 5, draw = 8, present = 4 }))
		measure.add(run, frame(10, { update = 2, draw = 3, present = 6 }))
		local r = measure.result(run, "level", false)
		assert.are.equal("level", r.label)
		assert.is_false(r.vsync)
		assert.are.equal(2, r.frames)
		assert.are.near(15, r.frame.mean, 1e-9)
		assert.are.near(1000 / 15, r.fps, 1e-9)
		assert.are.near(5, r.update.max, 1e-9)
		assert.are.near(8, r.draw.max, 1e-9)
		-- 20 - 5 - 8 - 4 = 3 ms elsewhere; a frame whose parts overrun it counts none
		assert.are.near(3, r.other.max, 1e-9)
		assert.are.near(0, r.other.p50, 1e-9)
	end)

	it("counts a frame over one and a half refreshes as dropped", function()
		local run = measure.new()
		for _, ms in ipairs({ 16.7, 17.5, 24.9, 25.1, 33.4 }) do
			measure.add(run, frame(ms))
		end
		assert.are.equal(2, measure.result(run, "town", true).dropped)
	end)

	it("averages allocation over the frames that did not collect, and counts the ones that did", function()
		local run = measure.new()
		measure.add(run, frame(16, { kb = 10 }))
		measure.add(run, frame(16, { kb = 30 }))
		measure.add(run, frame(16, { kb = -900 }))
		local r = measure.result(run, "boss", true)
		assert.are.near(20, r.kb_per_frame, 1e-9)
		assert.are.equal(1, r.collections)
	end)

	it("averages update's and draw's allocation apart, each over the frames it didn't collect in", function()
		local run = measure.new()
		measure.add(run, frame(16, { kb_update = 4, kb_draw = 1 }))
		measure.add(run, frame(16, { kb_update = -300, kb_draw = 3 }))
		measure.add(run, frame(16, { kb_update = 8, kb_draw = -50 }))
		local r = measure.result(run, "boss", false)
		assert.are.near(6, r.kb_update, 1e-9)
		assert.are.near(2, r.kb_draw, 1e-9)
		assert.are.equal(0, measure.result(measure.new(), "x", false).kb_draw)
	end)

	it("keeps the slowest frames, slowest first, with where they fell and their parts", function()
		local run = measure.new()
		for i = 1, 8 do
			measure.add(run, frame(10 + i, { draw = i, kb_draw = i }))
		end
		measure.add(run, frame(55, { update = 2, draw = 50, present = 1, kb_update = 3, kb_draw = -40 }))
		measure.add(run, frame(18, { draw = 9 }))
		local r = measure.result(run, "title", true)
		assert.are.equal(5, #r.worst)
		local w = r.worst[1]
		assert.are.equal(9, w.at)
		assert.are.near(55, w.frame, 1e-9)
		assert.are.near(2, w.update, 1e-9)
		assert.are.near(50, w.draw, 1e-9)
		assert.are.near(1, w.present, 1e-9)
		assert.are.equal(3, w.kb_update)
		assert.are.equal(-40, w.kb_draw)
		-- ties keep run order: frame 8 (18 ms) before frame 10 (18 ms)
		assert.are.same(
			{ 9, 8, 10, 7, 6 },
			{ r.worst[1].at, r.worst[2].at, r.worst[3].at, r.worst[4].at, r.worst[5].at }
		)
		assert.are.equal(0, #measure.result(measure.new(), "x", false).worst)
	end)

	it("keeps the most and the mean of the draw counts", function()
		local run = measure.new()
		measure.add(run, frame(16, { calls = 40, shaders = 3 }))
		measure.add(run, frame(16, { calls = 60, shaders = 1 }))
		local r = measure.result(run, "menu", true)
		assert.are.same({ mean = 50, max = 60 }, r.drawcalls)
		assert.are.same({ mean = 2, max = 3 }, r.shader_switches)
		assert.are.same({ mean = 2, max = 2 }, r.canvas_switches)
		assert.are.same({ mean = 0, max = 0 }, r.batched)
	end)

	it("gives an empty run zeros rather than dividing by nothing", function()
		local r = measure.result(measure.new(), "title", false)
		assert.are.equal(0, r.frames)
		assert.are.equal(0, r.fps)
		assert.are.equal(0, r.kb_per_frame)
		assert.are.same({ mean = 0, max = 0 }, r.drawcalls)
	end)

	it("writes one line a spec's output can be read by", function()
		local run = measure.new()
		measure.add(run, frame(20, { update = 5, draw = 8, present = 4, calls = 42, shaders = 3, kb = 12 }))
		assert.are.equal(
			"perf level vsync=on frames=1 fps=50.0 p95=20.0ms (update 5.0 draw 8.0 present 4.0 other 3.0) dropped=0 "
				.. "drawcalls=42 shaders=3 kb/frame=12.0 (update 0.0 draw 0.0)",
			measure.line(measure.result(run, "level", true))
		)
	end)
	describe("a load", function()
		-- a title frame, A pressed (card drawn), two frames of work under the card, the reveal, a slow frame after it
		local steps: {measure.Step} = {
			{ ms = 15, update = 2 },
			{ ms = 20, update = 5, shown = "loading" },
			{ ms = 900, update = 850, shown = "loading" },
			{ ms = 400, update = 10, shown = "loading" },
			{ ms = 300, update = 200 },
			{ ms = 120, update = 30 },
		}

		it("counts a frame as covered when the frame before it drew the card", function()
			local m = measure.moment("new", steps)
			-- the two of work and the reveal, which worked while the card was still on screen
			assert.are.same({ 6, 3, 900 + 400 + 300, 900 }, { m.frames, m.covered_frames, m.covered_ms, m.covered })
		end)

		it("keeps the slowest frame the card didn't cover as the hitch, with its update and place", function()
			local m = measure.moment("new", steps)
			assert.are.same({ 120, 30, 6 }, { m.max, m.max_update, m.at })
		end)

		it("covers a first frame that works under a card already up", function()
			local m = measure.moment("open", { { ms = 500, update = 480 }, { ms = 16, update = 1 } }, "loading")
			assert.are.same({ 16, 2, 1, 500 }, { m.max, m.at, m.covered_frames, m.covered })
		end)

		it("reports no hitch when every frame was covered, and no heap when none was taken", function()
			local m = measure.moment("open", { { ms = 500, update = 480, shown = "loading" } }, "loading")
			assert.are.same({ 0, 0, 0 }, { m.max, m.at, m.heap_kb })
		end)

		it("writes one line naming the hitch and the card", function()
			assert.are.equal(
				"load new frames=6 max=120.0ms (update 30.0, frame 6) card=3 frames 1600.0ms (slowest 900.0) heap=51234KB",
				measure.moment_line(measure.moment("new", steps, nil, 51234))
			)
		end)
	end)
end)
