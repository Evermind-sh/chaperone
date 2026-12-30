-- What a `chaperone run` runs and in what order: the spec files, split into shards when a file is long and has many
-- independent tests, longest first so the long files start at once instead of mid-queue, on as many workers as the
-- machine has free cores. Pure: the files, the clock and the load come in as arguments.
local snapshot = require("chaperone.snapshot")

local record plan
	MIN_WORKERS: integer

	-- What the last run measured for each spec file (timing.json): its wall-clock seconds and test count.
	type Timing = {string: Measure}

	record Measure
		seconds: number
		tests: integer
	end

	record Shard
		index: integer
		total: integer
	end

	-- One process's work: a spec file, or one shard of one, and what it is expected to cost in seconds.
	record Work
		name: string
		shard: Shard
		cost: number
	end
end

-- A file is split only once it has enough tests and takes long enough for the split to pay for the extra game loads.
local SHARD_MIN_TESTS = 4
local SHARD_MIN_SECONDS = 30
local SHARD_MAX = 4
local SHARD_TARGET_SECONDS = 30

-- The fewest workers a run starts when the machine has the cores, however busy it is.
plan.MIN_WORKERS = 2

-- The spec names (file names without `.lua`) among `entries`, the names in a spec folder, sorted.
function plan.discover(entries: {string}): {string}
	local out: {string} = {}
	for _, f in ipairs(entries) do
		local name = f:match("^(.+_e2e)%.lua$")
		if name then
			out[#out + 1] = name
		end
	end
	table.sort(out)
	return out
end

-- `requested` resolved against the spec names in `all` (a name may leave off `_e2e` and `.lua` or `.tl`), or nil and
-- the names that match nothing. Nothing requested means every spec.
function plan.select(all: {string}, requested: {string}): {string}, {string}
	if #requested == 0 then
		return all, nil
	end
	local known: {string: boolean} = {}
	for _, n in ipairs(all) do
		known[n] = true
	end
	local out, unknown: {string}, {string} = {}, {}
	for _, r in ipairs(requested) do
		local n = r:gsub("%.tl$", ""):gsub("%.lua$", "")
		if not n:find("_e2e$") then
			n = n .. "_e2e"
		end
		if known[n] then
			out[#out + 1] = n
		else
			unknown[#unknown + 1] = r
		end
	end
	if #unknown > 0 then
		return nil, unknown
	end
	return out, nil
end

-- The processes to run for `names`, given the last run's `timing`. With `sharding` off (recording, where each process
-- would number its own videos), every file is one process.
function plan.work(names: {string}, timing: plan.Timing, sharding: boolean): {plan.Work}
	local out: {plan.Work} = {}
	for _, name in ipairs(names) do
		local m = timing[name] or { seconds = 0, tests = 0 }
		local seconds, tests = m.seconds or 0, m.tests or 0
		local shards = 1
		if sharding and seconds >= SHARD_MIN_SECONDS and tests >= SHARD_MIN_TESTS then
			shards = math.min(SHARD_MAX, tests, math.ceil(seconds / SHARD_TARGET_SECONDS))
		end
		if shards <= 1 then
			out[#out + 1] = { name = name, cost = seconds }
		else
			for i = 1, shards do
				out[#out + 1] = { name = name, shard = { index = i, total = shards }, cost = seconds / shards }
			end
		end
	end
	table.sort(out, function(a: plan.Work, b: plan.Work): boolean
		if a.cost ~= b.cost then
			return a.cost > b.cost
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return (a.shard and a.shard.index or 0) < (b.shard and b.shard.index or 0)
	end)
	return out
end

-- How many processes to run at once on `cores` cores with a one-minute load average of `avg`: the free cores, at
-- least two (or every core, on a machine with fewer).
function plan.workers(cores: integer, avg: number): integer
	local free = cores - math.floor(avg + 0.5)
	return math.max(math.min(plan.MIN_WORKERS, cores), math.min(cores, free))
end

-- The core count and one-minute load average from `sysctl -n hw.ncpu` and `sysctl -n vm.loadavg` (macOS, "{ 1.20
-- 1.10 0.90 }") or `nproc` and /proc/loadavg (Linux, "1.20 1.10 0.90 1/234 5678"); 1 and 0 when unreadable.
function plan.machine(cores: string, avg: string): integer, number
	local n = math.floor(tonumber(cores and cores:match("%d+")) or 1)
	local l = tonumber(avg and avg:match("(%d+%.?%d*)")) or 0
	return math.max(1, n), l
end

-- The name of the report the driver writes for spec module `module` (shard `index`, if any).
function plan.report_name(module: string, index?: integer): string
	return snapshot.slug(module) .. (index and (".s" .. index) or "") .. ".json"
end

return plan
