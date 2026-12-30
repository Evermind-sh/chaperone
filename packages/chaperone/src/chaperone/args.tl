-- The driver's command line: `love <app> --e2e <spec module> [options]`. Everything after `--e2e` belongs to the
-- driver; the chaperone runner (`chaperone run`) builds it.
local record args
	-- The `--agent` run, as its file gives it: the host writes it once it knows the
	-- seed, so the game's first frame is the one the agent asked for.
	record AgentRun
		-- Why the run was started ("finish the first level"), for the agent's opening message.
		purpose: string
		-- The state to start from. `{ purpose = "fresh" }` starts a new game; `{ purpose = "seeded", … }` is the
		-- agent's own seed, which the game sets up before it opens.
		seed: {string: any}
		-- Absolute folder screenshots go in.
		shots: string
		-- Most frames one act may step, and most acts a run may take.
		max_frames: integer
		max_acts: integer
	end

	record Options
		-- The spec module to run, e.g. "e2e.boot_e2e".
		spec: string
		-- Only tests whose full title contains this.
		-- @optional
		grep: string
		-- Write screenshots as the new goldens instead of comparing.
		update_snapshots: boolean
		-- Save each screenshot beside the report for a person to look at, and compare none: a different GPU samples
		-- pixels differently from the one the goldens were recorded on.
		-- @optional
		save_screenshots: boolean
		-- Absolute folder of this spec file's goldens.
		-- @optional
		snapshots: string
		-- Absolute folder for the JSON report and failed screenshots.
		-- @optional
		out: string
		-- Which parallel worker this process is (1..n); picks the save identity, so workers never share a save.
		worker: integer
		-- Keep the window visible instead of moving it offscreen.
		headed: boolean
		-- The project config module (default: "e2e.config" when it exists).
		-- @optional
		config: string
		-- Seed for love.math and math.random (overrides the config).
		-- @optional
		seed: integer
		-- The wall clock at the start, in seconds since the epoch (overrides the config).
		-- @optional
		clock: number
		-- Default timeout for `t:poll`, in game seconds (overrides the config).
		-- @optional
		timeout: number
		-- Absolute folder to record each test's video and timeline into (chaperone.recorder).
		-- @optional
		record: string
		-- With `record`, write a PNG frame sequence per test instead of the MP4 (lossless takes, a take per test
		-- so a video editor cuts on frames: chaperone.recorder).
		-- @optional
		record_frames: boolean
		-- A compiled spec outside the app (a one-off scenario): loaded from this absolute path instead of
		-- required, named after `spec` (`args.chunk`) so its frames are recorded like the app's own specs'.
		-- @optional
		file: string
		-- This process's share of the spec file's tests, "<i>/<k>": the chaperone runner splits a file's
		-- independent tests across processes so they run at once. Round robin, in registration order.
		-- @optional
		shard: Shard
		-- Draw only the frames a test inspects (its screenshots), stepping the rest. Saves the GPU on frames nothing
		-- looks at; a screenshot draws first, so what it captures is what it always captured.
		-- @optional
		skip_draw: boolean
		-- Replay this recording of real play (absolute path; chaperone.replay) as the run's one test instead of a
		-- spec module's.
		-- @optional
		replay: string
		-- Let an agent play, over stdin and stdout (--agent), instead of running a spec: the
		-- file with the run's purpose, seed and limits, and where its screenshots go.
		-- @optional
		agent: AgentRun
		-- Seconds each `t:measure` runs for, with vsync on and then off (`--perf`), for a run that measures real frame
		-- times. Without it a measure is a short run with vsync off, enough for the draw-call budgets.
		-- @optional
		perf: number
	end

	-- The 1-based `index` of `total` shards this process runs (chaperone.runner has the same record, for taking one).
	record Shard
		index: integer
		total: integer
	end
end

local FLAGS: {string: string} = {
	["--grep"] = "string",
	["--snapshots"] = "string",
	["--out"] = "string",
	["--config"] = "string",
	["--record"] = "string",
	["--file"] = "string",
	["--replay"] = "string",
	["--agent"] = "agent",
	["--worker"] = "integer",
	["--seed"] = "integer",
	["--clock"] = "number",
	["--timeout"] = "number",
	["--perf"] = "number",
	["--shard"] = "string",
	["--update-snapshots"] = "boolean",
	["--save-screenshots"] = "boolean",
	["--headed"] = "boolean",
	["--skip-draw"] = "boolean",
	["--record-frames"] = "boolean",
}

-- "<i>/<k>" as a Shard, asserting 1 <= i <= k.
function args.shard(v: string): args.Shard
	local index, total = v:match("^(%d+)/(%d+)$")
	assert(index and total, "--shard takes <i>/<k>, got " .. v)
	local i = math.floor(tonumber(index) as number)
	local k = math.floor(tonumber(total) as number)
	assert(k >= 1 and i >= 1 and i <= k, ("--shard takes <i>/<k> with 1 <= i <= k, got %s"):format(v))
	return { index = i, total = k }
end

-- `--agent <file.json>`: the run described by a JSON file (`args.Options.agent`). A malformed file is the host's
-- mistake, so it raises rather than playing on with defaults.
function args.runfile(path: string): args.AgentRun
	local f = io.open(path, "r")
	if not f then
		error("--agent needs a readable file, not " .. path)
	end
	local text = f:read("*a")
	f:close()
	-- jsons loads here rather than at the top: a release keeps `chaperone.args` for every start, and only an e2e run
	-- ever reads a run file.
	local json = require("chaperone.json")
	local ok, value = pcall(json.decode, text)
	if not ok or type(value) ~= "table" then
		error("--agent read " .. path .. ", which is not JSON")
	end
	local v = value as {string: any}
	assert(type(v.purpose) == "string" and v.purpose ~= "", path .. ": purpose is a sentence saying why the run is on")
	assert(type(v.seed) == "table", path .. ': seed is an object ("fresh", or the state to start from)')
	assert(type(v.shots) == "string" and v.shots ~= "", path .. ": shots is the folder screenshots go in")
	local function whole(key: string, fallback: integer): integer
		local n = v[key]
		return type(n) == "number" and math.floor(n as number) or fallback
	end
	return {
		purpose = v.purpose as string,
		seed = v.seed as {string: any},
		shots = v.shots as string,
		-- the same defaults `agent.session` uses, so a hand-written run file behaves like a spec's session
		max_frames = whole("max_frames", 60 * 60),
		max_acts = whole("max_acts", 20000),
	}
end

-- The options in `argv`, or nil when there is no `--e2e` (a normal run). Raises on a malformed command line.
function args.parse(argv: {string}): args.Options
	local start: integer
	for i, a in ipairs(argv) do
		if a == "--e2e" then
			start = i
			break
		end
	end
	if not start then
		return nil
	end
	-- A spec module. `--e2e --agent <file>` names a run file instead, and plays the game without loading a module.
	local spec = argv[start + 1]
	local flags = start + 2
	if spec == "--agent" then
		spec, flags = "", start + 1
	else
		assert(spec and spec:sub(1, 2) ~= "--", "--e2e needs a spec module")
	end
	-- Typed loosely while it is built (a flag may come before or after `--agent`), and made an `args.Options` at the
	-- end, so Teal checks the record once its fields are all in place.
	local raw = {} as {string: any}
	raw.spec = spec
	raw.update_snapshots = false
	raw.worker = 1
	raw.headed = false
	local i = flags
	while i <= #argv do
		local flag = argv[i]
		local kind = FLAGS[flag]
		assert(kind, "unknown e2e option " .. flag)
		local key = flag:sub(3):gsub("-", "_")
		if kind == "boolean" then
			raw[key] = true
		else
			local v = argv[i + 1]
			assert(v, flag .. " needs a value")
			if flag == "--shard" then
				raw.shard = args.shard(v)
			elseif flag == "--agent" then
				raw.agent = args.runfile(v)
			elseif kind == "string" then
				raw[key] = v
			else
				local n = tonumber(v)
				assert(n and (kind ~= "integer" or n % 1 == 0), ("%s needs a %s, got %s"):format(flag, kind, v))
				raw[key] = n
			end
			i = i + 1
		end
		i = i + 1
	end
	-- Only the fields that were given: a record is compared by what it holds, not by what it could.
	local o: {string: any} = {
		spec = raw.spec as string,
		update_snapshots = raw.update_snapshots == true,
		worker = raw.worker as integer,
		headed = raw.headed == true,
	}
	for _, key in ipairs({
		"grep",
		"snapshots",
		"out",
		"config",
		"seed",
		"clock",
		"timeout",
		"record",
		"file",
		"replay",
		"shard",
		"agent",
		"perf",
	}) do
		if raw[key] ~= nil then
			o[key] = raw[key]
		end
	end
	if raw.skip_draw then
		o.skip_draw = true
	end
	if raw.save_screenshots then
		o.save_screenshots = true
	end
	if raw.record_frames then
		o.record_frames = true
	end
	assert((o.worker as integer) >= 1, "--worker counts from 1")
	return o as args.Options
end

-- The chunk name a spec module loaded with `--file` gets: the one `require` would give it from the app's folder
-- (`e2e.scenarios.night` is "@e2e/scenarios/night.lua"), so the recorder keeps its stack frames.
function args.chunk(spec: string): string
	return "@" .. spec:gsub("%.", "/") .. ".lua"
end

return args
