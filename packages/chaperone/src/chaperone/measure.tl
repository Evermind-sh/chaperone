-- Frame-time measurement for `t:measure`: a spec stages a scene, then the driver runs real frames
-- against the display and times each one in parts. This module is the arithmetic: it keeps the samples the driver
-- takes and turns them into the numbers the report and the budget read. Pure, so busted covers it; the timing itself
-- is the driver's LÖVE glue.
--
-- A frame's parts, in milliseconds:
--
--   update   love.update (the simulation)
--   draw     love.draw: the CPU issuing the frame's draws (the GPU runs them later)
--   present  love.graphics.present: waiting on the GPU to finish and, with vsync, on the display
--   other    the rest of the frame: events, the loop's own bookkeeping, a collection the frame triggered
--   frame    present to present, the interval a player sees
--
-- With vsync on, `frame` is what is delivered and a frame that takes longer than a refresh shows as a dropped one.
-- With vsync off, `frame` is what the work costs (CPU and GPU together, since present waits for the GPU once its
-- queue is full), so its distance from 1/60 s is the headroom.
local record measure
	REFRESH_MS: number

	-- One frame.
	record Sample
		frame: number
		update: number
		draw: number
		present: number
		-- Kilobytes the Lua heap grew by over the frame; negative when a collection ran in it.
		kb: number
		-- Of which in love.update and in love.draw (negative when a collection ran inside it).
		kb_update: number
		kb_draw: number
		-- love.graphics.getStats for the frame.
		drawcalls: integer
		batched: integer
		canvas_switches: integer
		shader_switches: integer
	end

	-- A part's spread over the run, in milliseconds.
	record Spread
		mean: number
		p50: number
		p95: number
		p99: number
		max: number
	end

	-- Most and mean of a per-frame count.
	record Count
		mean: number
		max: integer
	end

	record Operation
		calls: integer
		ms: Spread
	end

	record Run
		samples: {Sample}
	end

	-- What a run looked like.
	record Result
		label: string
		vsync: boolean
		frames: integer
		fps: number
		frame: Spread
		update: Spread
		draw: Spread
		present: Spread
		other: Spread
		operations: {string: Operation}
		-- Frames longer than 1.5 refreshes: with vsync on, a refresh shown twice.
		dropped: integer
		-- Kilobytes allocated per frame (frames with a collection left out), and how many frames collected.
		kb_per_frame: number
		-- The same for love.update and love.draw alone, each over the frames that part didn't collect in.
		kb_update: number
		kb_draw: number
		collections: integer
		drawcalls: Count
		batched: Count
		canvas_switches: Count
		shader_switches: Count
		-- The slowest frames, slowest first (at most WORST), each with its place in the run (`at`, from 1), so a
		-- spike can be told from a slow run and put down to its part.
		worst: {Worst}
	end

	-- One of a run's slowest frames, its times in milliseconds.
	record Worst
		at: integer
		frame: number
		update: number
		draw: number
		present: number
		kb_update: number
		kb_draw: number
	end

	-- How many of the slowest frames a result keeps.
	WORST: integer

	-- One frame of a load (`t:timed`): its wall time and its update's in milliseconds, and what the game said it
	-- drew (the `probe`'s answer after the frame: "loading" while a loading card is up, else nil).
	record Step
		ms: number
		update: number
		shown: string
	end

	-- A load summed up. A frame is covered when the screen it works under is a loading
	-- card: the frame before it drew one, so the player waits on a card rather than a frozen game. `max` is the
	-- slowest frame that isn't: the hitch a player sees.
	record Moment
		label: string
		frames: integer
		max: number
		-- that frame's update, and where it fell (from 1; 0 when every frame was covered)
		max_update: number
		at: integer
		-- the slowest covered frame, how many there were and how long the card was up in all
		covered: number
		covered_frames: integer
		covered_ms: number
		-- Lua's heap once the load was over, in KB (0 when not taken)
		heap_kb: number
		steps: {Step}
	end
end

measure.WORST = 5

-- The display's refresh, in milliseconds.
measure.REFRESH_MS = 1000 / 60

-- A run with no frames yet.
function measure.new(): measure.Run
	return { samples = {} }
end

-- Records one frame.
function measure.add(run: measure.Run, s: measure.Sample)
	run.samples[#run.samples + 1] = s
end

-- Nearest rank on an ascending list: the ceil(p/100 of n)th value, a value some sample actually took.
function measure.rank(sorted: {number}, p: number): number
	return sorted[math.max(1, math.ceil(p / 100 * #sorted))]
end

-- The spread of `values` (seconds), in milliseconds; all zeros for an empty list.
function measure.spread(values: {number}): measure.Spread
	if #values == 0 then
		return { mean = 0, p50 = 0, p95 = 0, p99 = 0, max = 0 }
	end
	local sorted: {number} = {}
	local sum: number = 0
	for i, v in ipairs(values) do
		sorted[i] = v * 1000
		sum = sum + v * 1000
	end
	table.sort(sorted)
	return {
		mean = sum / #sorted,
		p50 = measure.rank(sorted, 50),
		p95 = measure.rank(sorted, 95),
		p99 = measure.rank(sorted, 99),
		max = sorted[#sorted],
	}
end

local function count(values: {integer}): measure.Count
	local sum, most = 0, 0
	for _, v in ipairs(values) do
		sum = sum + v
		most = math.max(most, v)
	end
	return { mean = #values > 0 and sum / #values or 0, max = most }
end

-- The run's result, labelled `label`, with vsync on or off.
function measure.result(run: measure.Run, label: string, vsync: boolean): measure.Result
	local frame, update, draw, present, other: {number}, {number}, {number}, {number}, {number} = {}, {}, {}, {}, {}
	local calls, batched, canvases, shaders: {integer}, {integer}, {integer}, {integer} = {}, {}, {}, {}
	local dropped, collections = 0, 0
	local kb, kb_frames: number, integer = 0, 0
	local part: {string: {number, integer}} = { update = { 0, 0 }, draw = { 0, 0 } }
	for i, s in ipairs(run.samples) do
		for name, v in pairs({ update = s.kb_update, draw = s.kb_draw }) do
			if v >= 0 then
				part[name][1], part[name][2] = part[name][1] + v, part[name][2] + 1
			end
		end
		frame[i], update[i], draw[i], present[i] = s.frame, s.update, s.draw, s.present
		other[i] = math.max(0, s.frame - s.update - s.draw - s.present)
		calls[i], batched[i], canvases[i], shaders[i] = s.drawcalls, s.batched, s.canvas_switches, s.shader_switches
		if s.frame * 1000 > 1.5 * measure.REFRESH_MS then
			dropped = dropped + 1
		end
		if s.kb < 0 then
			collections = collections + 1
		else
			kb, kb_frames = kb + s.kb, kb_frames + 1
		end
	end
	local order: {integer} = {}
	for i = 1, #run.samples do
		order[i] = i
	end
	table.sort(order, function(a: integer, b: integer): boolean
		local fa, fb = run.samples[a].frame, run.samples[b].frame
		if fa ~= fb then
			return fa > fb
		end
		return a < b
	end)
	local worst: {measure.Worst} = {}
	for k = 1, math.min(measure.WORST, #order) do
		local s = run.samples[order[k]]
		worst[k] = {
			at = order[k],
			frame = s.frame * 1000,
			update = s.update * 1000,
			draw = s.draw * 1000,
			present = s.present * 1000,
			kb_update = s.kb_update,
			kb_draw = s.kb_draw,
		}
	end
	local f = measure.spread(frame)
	return {
		label = label,
		vsync = vsync,
		frames = #run.samples,
		fps = f.mean > 0 and 1000 / f.mean or 0,
		frame = f,
		update = measure.spread(update),
		draw = measure.spread(draw),
		present = measure.spread(present),
		other = measure.spread(other),
		dropped = dropped,
		kb_per_frame = kb_frames > 0 and kb / kb_frames or 0,
		kb_update = part.update[2] > 0 and part.update[1] / part.update[2] or 0,
		kb_draw = part.draw[2] > 0 and part.draw[1] / part.draw[2] or 0,
		collections = collections,
		drawcalls = count(calls),
		batched = count(batched),
		canvas_switches = count(canvases),
		shader_switches = count(shaders),
		worst = worst,
	}
end

-- Load `label`'s frames summed up. `before` is what the screen showed before its first frame (the probe's answer
-- then), so a first frame that works under a card already up counts as covered; `heap_kb` is Lua's heap after it.
function measure.moment(label: string, steps: {measure.Step}, before?: string, heap_kb?: number): measure.Moment
	local m: measure.Moment = {
		label = label,
		frames = #steps,
		max = 0,
		max_update = 0,
		at = 0,
		covered = 0,
		covered_frames = 0,
		covered_ms = 0,
		heap_kb = heap_kb or 0,
		steps = steps,
	}
	local shown = before
	for i, s in ipairs(steps) do
		if shown == "loading" then
			m.covered = math.max(m.covered, s.ms)
			m.covered_frames = m.covered_frames + 1
			m.covered_ms = m.covered_ms + s.ms
		elseif s.ms > m.max then
			m.max, m.max_update, m.at = s.ms, s.update, i
		end
		shown = s.shown
	end
	return m
end

-- One line for a spec's output: the hitch, then the card.
function measure.moment_line(m: measure.Moment): string
	return ("load %s frames=%d max=%.1fms (update %.1f, frame %d) card=%d frames %.1fms (slowest %.1f) heap=%.0fKB"):format(
		m.label,
		m.frames,
		m.max,
		m.max_update,
		m.at,
		m.covered_frames,
		m.covered_ms,
		m.covered,
		m.heap_kb
	)
end

-- One line for a spec's output.
function measure.line(r: measure.Result): string
	return ("perf %s vsync=%s frames=%d fps=%.1f p95=%.1fms (update %.1f draw %.1f present %.1f other %.1f) "
		.. "dropped=%d drawcalls=%d shaders=%d kb/frame=%.1f (update %.1f draw %.1f)"):format(
		r.label,
		r.vsync and "on" or "off",
		r.frames,
		r.fps,
		r.frame.p95,
		r.update.p95,
		r.draw.p95,
		r.present.p95,
		r.other.p95,
		r.dropped,
		r.drawcalls.max,
		r.shader_switches.max,
		r.kb_per_frame,
		r.kb_update,
		r.kb_draw
	)
end

return measure
