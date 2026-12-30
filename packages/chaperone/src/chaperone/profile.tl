-- Where a slow frame's update went: `t:measure` under `CHAPERONE_PROFILE=<ms>` samples with LuaJIT's profiler, holds
-- each update's samples until it ends, and keeps them only when that update took longer than the threshold. A run's
-- report then shows what the slow updates spent their time on, not what the 95% of quick ones did. This is the
-- arithmetic; chaperone.timing takes the samples.
local record profile
	record Run
		-- An update slower than this (seconds) keeps its samples.
		threshold: number
		-- The update in progress: its samples by stack, and the stacks in the order first seen.
		pending: {string: integer}
		pending_order: {string}
		-- The kept updates' samples by stack, how many updates were kept, and their samples in all.
		totals: {string: integer}
		kept: integer
		samples: integer
	end
end

-- A run keeping updates slower than `threshold_ms` milliseconds.
function profile.new(threshold_ms: number): profile.Run
	return {
		threshold = threshold_ms / 1000,
		pending = {},
		pending_order = {},
		totals = {},
		kept = 0,
		samples = 0,
	}
end

-- The threshold `CHAPERONE_PROFILE` asks for, in milliseconds, or nil when it is unset or not a positive number.
function profile.wanted(setting: string): number
	local ms = tonumber(setting)
	if ms and ms > 0 then
		return ms
	end
	return nil
end

-- Whether `CHAPERONE_ALLOC` asks to count allocations ("1" does). An error when the game paces its collector (`step`,
-- the KB of CHAPERONE_GC_STEP, or nil): the loop's step would free inside the counted frame and the counts would read
-- low.
function profile.alloc_wanted(setting: string, step: number): boolean
	if setting ~= "1" then
		return false
	end
	if step then
		error(
			"CHAPERONE_ALLOC=1 with CHAPERONE_GC_STEP: the paced step frees inside the counted frame; run them apart",
			0
		)
	end
	return true
end

-- Counts `n` samples of `stack` against the update in progress.
function profile.sample(r: profile.Run, stack: string, n: integer)
	if not r.pending[stack] then
		r.pending_order[#r.pending_order + 1] = stack
		r.pending[stack] = 0
	end
	r.pending[stack] = r.pending[stack] + n
end

-- Ends the update in progress, which took `seconds`: its samples join the run's when it was slower than the
-- threshold, and are dropped otherwise. Returns whether it was kept.
function profile.finish(r: profile.Run, seconds: number): boolean
	local keep = seconds > r.threshold
	for i, stack in ipairs(r.pending_order) do
		if keep then
			local n = r.pending[stack]
			r.totals[stack] = (r.totals[stack] or 0) + n
			r.samples = r.samples + n
		end
		r.pending[stack], r.pending_order[i] = nil, nil
	end
	if keep then
		r.kept = r.kept + 1
	end
	return keep
end

-- The `top` keys of `counts` with the most samples, most first (ties by key, so a report reads the same each time),
-- as lines with each one's share of `total`.
local function ranked(counts: {string: integer}, total: integer, top: integer, lines: {string})
	local keys: {string} = {}
	for k in pairs(counts) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a: string, b: string): boolean
		if counts[a] ~= counts[b] then
			return counts[a] > counts[b]
		end
		return a < b
	end)
	for i = 1, math.min(top, #keys) do
		local n = counts[keys[i]]
		lines[#lines + 1] = ("%5.1f%% %5d  %s"):format(100 * n / total, n, keys[i])
	end
end

-- The run's report under a line naming the scene, the threshold and how many updates were kept: the `top` places the
-- samples were in (a stack's innermost frame, its "self" time), then the `top` whole stacks, outermost frame first.
function profile.report(r: profile.Run, label: string, top: integer): string
	local leaves: {string: integer} = {}
	for stack, n in pairs(r.totals) do
		local leaf = stack:match("([^;]*);?$")
		leaves[leaf] = (leaves[leaf] or 0) + n
	end
	local lines = {
		("%s: %d updates over %.1f ms, %d samples"):format(label, r.kept, r.threshold * 1000, r.samples),
		"self:",
	}
	ranked(leaves, r.samples, top, lines)
	lines[#lines + 1] = "stacks:"
	ranked(r.totals, r.samples, top, lines)
	return table.concat(lines, "\n") .. "\n"
end

return profile
