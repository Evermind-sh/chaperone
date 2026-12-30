-- The run's merged report: each spec process's JSON report (chaperone.report) put together, a sharded file's shards
-- back into one entry with its tests in the order the file registers them, and a process that wrote no report counted
-- as crashed. Also the timing the next run schedules by (chaperone.cli.plan).
local plan = require("chaperone.cli.plan")

local record merge
	-- One finished process: its spec, shard, exit code, wall-clock seconds and decoded report (nil when it wrote none).
	record Run
		name: string
		shard: integer
		code: integer
		seconds: number
		report: Report
	end

	record Summary
		passed: integer
		failed: integer
		skipped: integer
		crashed: integer
	end

	record Report
		summary: Summary
		tests: {{string: any}}
	end

	record File
		name: string
		code: integer
		crashed: boolean
		seconds: number
		tests: {{string: any}}
	end

	record Merged
		ok: boolean
		summary: Summary
		files: {File}
	end
end

local function order(t: {string: any}): number
	return (t.order as number) or 0
end

-- Puts `runs` together into one report.
function merge.runs(runs: {merge.Run}): merge.Merged
	local summary: merge.Summary = { passed = 0, failed = 0, skipped = 0, crashed = 0 }
	local by_name: {string: merge.File} = {}
	local names: {string} = {}
	for _, r in ipairs(runs) do
		local entry = by_name[r.name]
		if not entry then
			entry = { name = r.name, code = 0, crashed = false, seconds = 0, tests = {} }
			by_name[r.name] = entry
			names[#names + 1] = r.name
		end
		entry.seconds = entry.seconds + r.seconds
		if not r.report then
			summary.crashed = summary.crashed + 1
			entry.crashed = true
			entry.code = r.code
		else
			local s = r.report.summary or {}
			summary.passed = summary.passed + (s.passed or 0)
			summary.failed = summary.failed + (s.failed or 0)
			summary.skipped = summary.skipped + (s.skipped or 0)
			entry.code = math.max(entry.code, r.code)
			for _, t in ipairs(r.report.tests or {}) do
				entry.tests[#entry.tests + 1] = t
			end
		end
	end
	table.sort(names)
	local files: {merge.File} = {}
	for _, name in ipairs(names) do
		local entry = by_name[name]
		-- table.sort is not stable: break ties by the position the tests arrived in
		local pos: {{string: any}: integer} = {}
		for i, t in ipairs(entry.tests) do
			pos[t] = i
		end
		table.sort(entry.tests, function(a: {string: any}, b: {string: any}): boolean
			if order(a) ~= order(b) then
				return order(a) < order(b)
			end
			return pos[a] < pos[b]
		end)
		files[#files + 1] = entry
	end
	return { ok = summary.failed == 0 and summary.crashed == 0, summary = summary, files = files }
end

-- What this run measured, for the next one's scheduling: each file's seconds (its shards' summed) and test count. A
-- crashed file keeps what `previous` knew, so one bad run doesn't schedule it as instant.
function merge.timing(m: merge.Merged, previous: plan.Timing): plan.Timing
	local out: plan.Timing = {}
	for name, measure in pairs(previous) do
		out[name] = measure
	end
	for _, f in ipairs(m.files) do
		if not f.crashed then
			out[f.name] = { seconds = math.floor(f.seconds * 10 + 0.5) / 10, tests = #f.tests }
		end
	end
	return out
end

-- The closing line: "4 passed, 1 failed, 0 skipped" plus the crashed files, if any.
function merge.line(s: merge.Summary): string
	local line = ("%d passed, %d failed, %d skipped"):format(s.passed, s.failed, s.skipped)
	if s.crashed > 0 then
		line = line .. (", %d crashed"):format(s.crashed)
	end
	return line
end

return merge
