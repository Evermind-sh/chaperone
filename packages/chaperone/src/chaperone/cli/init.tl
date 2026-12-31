-- The chaperone runner, `chaperone run`: runs each spec file of a LÖVE game in its own `love` process (several at once,
-- longest first, each worker with its own save folder), prints each file's output as it finishes, merges the reports
-- into <out>/report.json and fails when anything failed. Also `chaperone replay` (a recording of real play as one
-- test) and `chaperone agent` (an outside process plays the game over stdin and stdout, or with --agent an ACP agent
-- chaperone hosts: chaperone.cli.agent_host).
--
-- Each process is `love <game> --e2e <spec module> …` (chaperone.args reads the rest). The game finds chaperone, its
-- specs and its config through LUA_PATH, which the runner sets: LÖVE's own loader looks in the game folder first and
-- then on package.path, so nothing of chaperone needs to be inside the game. A game whose build leaves chaperone out
-- (`pcall(require, "chaperone")` in main.lua finds nothing) runs as it always does.
local agent_host = require("chaperone.cli.agent_host")
local config_file = require("chaperone.cli.config_file")
local json = require("chaperone.json")
local merge = require("chaperone.cli.merge")
local options = require("chaperone.cli.options")
local plan = require("chaperone.cli.plan")
local posix = require("chaperone.cli.posix")
local process = require("chaperone.cli.process")
local report = require("chaperone.report")
local system = require("chaperone.cli.system")
local type windows_api = require("chaperone.cli.windows")

local record cli
	-- The rock's version, written in when it is packed.
	VERSION: string
	-- What the runner asks of the machine (chaperone.cli.system), so a spec can stand in for it.
	type System = system.System
	-- The real machine: Windows (through kernel32) when `windows` says so, as this Lua's package.config does by
	-- default, else macOS or Linux (through `sh`).
	system: function(windows?: boolean): System
	-- The first file `path` (package.path's form) has for module `name`, or nil: package.searchpath, which Lua 5.1
	-- lacks.
	search: function(name: string, path: string): string
	-- Loads lua-acp-client for an --agent run (agent_host.load), so a spec can stand in for a machine without it.
	load_acp: function(): agent_host.Acp, string
end

cli.VERSION = "scm"

function cli.load_acp(): agent_host.Acp, string
	return agent_host.load()
end

-- How often a running process is looked at, in seconds.
local POLL = 0.1

function cli.search(name: string, path: string): string
	local file = name:gsub("%.", "/")
	for template in path:gmatch("[^;]+") do
		local candidate = template:gsub("%?", file)
		local f = io.open(candidate, "r")
		if f then
			f:close()
			return candidate
		end
	end
	return nil
end

function cli.system(windows?: boolean): cli.System
	local home = cli.search("chaperone", package.path)
	if windows == nil then
		windows = package.config:sub(1, 1) == "\\"
	end
	if windows then
		local kernel32 = require("chaperone.cli.kernel32") as {string: function(): any}
		return (require("chaperone.cli.windows").system(kernel32.api() as windows_api.Api, home))
	end
	return posix.system(home)
end

-- `path` from the folder the runner started in, with "/" between its parts (Windows takes them too).
local function absolute(sys: cli.System, path: string): string
	if sys.windows then
		path = path:gsub("\\", "/")
	end
	if sys.is_absolute(path) then
		return path
	end
	local cwd = sys.cwd()
	local p = path:gsub("^%./", "")
	if p == "." then
		return cwd
	end
	return cwd .. "/" .. p
end

local function read(path: string): string
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local text = f:read("*a")
	f:close()
	return text
end

local function write(path: string, text: string)
	local f = assert(io.open(path, "wb"))
	f:write(text)
	f:close()
end

-- A timing file's measures, or nil when it is missing or not JSON (another run may be halfway through writing a
-- shared one).
local function read_timing(path: string): plan.Timing
	local text = read(path)
	if not text then
		return nil
	end
	local ok, t = pcall(json.decode, text)
	if ok and type(t) == "table" then
		return t as plan.Timing
	end
	return nil
end

-- LUA_PATH for the game's processes: where chaperone is installed, the specs' parent folder, then Lua's default (";;").
function cli.lua_path(home: string, specs_parent: string): string
	local parts: {string} = {}
	if home then
		-- ".../share/lua/5.1/chaperone/init.lua" → ".../share/lua/5.1/"
		local root = home:match("^(.*/)chaperone/init%.lua$") or home:match("^(.*/)chaperone%.lua$")
		if root then
			parts[#parts + 1] = root .. "?.lua;" .. root .. "?/init.lua"
		end
	end
	parts[#parts + 1] = specs_parent .. "/?.lua;" .. specs_parent .. "/?/init.lua"
	return table.concat(parts, ";") .. ";;"
end

-- `love` and its arguments, pinned to the arm64 slice when this shell runs translated under Rosetta on Apple Silicon:
-- Rosetta's preference is inherited, so `love` (a universal binary) would otherwise start as x86_64 and slowly.
local function love_argv(sys: cli.System, o: options.Options, args: {string}): {string}
	local argv: {string} = {}
	if sys.translated() then
		argv = { "/usr/bin/arch", "-arm64" }
	end
	argv[#argv + 1] = sys.find_love(o.love)
	for _, a in ipairs(args) do
		argv[#argv + 1] = a
	end
	return argv
end

-- The driver's options every process of the run shares.
local function common_args(o: options.Options): {string}
	local a: {string} = {}
	local function add(...: string)
		for _, v in ipairs({ ... }) do
			a[#a + 1] = v
		end
	end
	if o.grep then
		add("--grep", o.grep)
	end
	if o.update_snapshots then
		add("--update-snapshots")
	end
	if o.save_screenshots then
		add("--save-screenshots")
	end
	if o.headed then
		add("--headed")
	end
	if o.config then
		add("--config", o.config)
	end
	if o.seed then
		add("--seed", tostring(o.seed))
	end
	if o.clock then
		add("--clock", ("%.17g"):format(o.clock))
	end
	if o.timeout then
		add("--timeout", ("%.17g"):format(o.timeout))
	end
	return a
end

-- The environment each process gets: heartbeats on, LUA_PATH, and on macOS no Dock icon or focus unless headed.
local function env_for(o: options.Options, lua_path: string, background: boolean): {string: string}
	local env: {string: string} = { LUA_PATH = lua_path }
	if background then
		env.CHAPERONE_HEARTBEAT = "1"
	end
	if not o.headed then
		env.SDL_MAC_BACKGROUND_APP = "1"
	end
	return env
end

-- Folders and names one run works with, resolved from the options.
local record Setup
	game: string
	specs: string
	parent: string
	package: string
	out: string
	lua_path: string
end

local function setup(sys: cli.System, o: options.Options): Setup, string
	local game = absolute(sys, o.game)
	if not sys.exists(game .. "/main.lua") then
		return nil, game .. " has no main.lua: --game names the folder love runs"
	end
	local specs = absolute(sys, o.specs)
	local parent, pkg = specs:match("^(.*)/([%a_][%w_]*)$")
	if not parent then
		return nil, ("the specs folder's name must be a Lua module name (like e2e), not %q"):format(specs)
	end
	-- the project config in the specs folder, for every command (run, replay, agent), unless --config names another
	if not o.config and sys.exists(specs .. "/config.lua") then
		o.config = pkg .. ".config"
	end
	return {
		game = game,
		specs = specs,
		parent = parent,
		package = pkg,
		out = absolute(sys, o.out),
		lua_path = cli.lua_path(sys.home, parent),
	}, nil
end

-- What to run: the spec names and the module each runs as, from the specs folder or one `--file`; nil and why not.
local function specs_to_run(sys: cli.System, o: options.Options, s: Setup): {string}, {string: string}, string
	local modules: {string: string} = {}
	if o.file then
		local file = absolute(sys, o.file)
		if not sys.exists(file) then
			return nil, nil, "no spec file at " .. file
		end
		local module = o.module or (s.package .. "." .. file:match("([^/]+)$"):gsub("%.lua$", ""))
		-- named in the output, the goldens and the timing as the specs folder's own specs are, without its package
		local name = module:sub(1, #s.package + 1) == s.package .. "." and module:sub(#s.package + 2) or module
		o.file = file
		modules[name] = module
		return { name }, modules, nil
	end
	local all = plan.discover(sys.list(s.specs))
	local names, unknown = plan.select(all, o.files)
	if not names then
		return nil, nil, ("no spec named %s in %s"):format(table.concat(unknown, ", "), s.specs)
	elseif #names == 0 then
		return nil, nil, s.specs .. " has no *_e2e.lua specs"
	end
	for _, n in ipairs(names) do
		modules[n] = s.package .. "." .. n
	end
	return names, modules, nil
end

-- Writes this run's timing into the shared timing file, merged with what is there now (other checkouts' runs). A
-- file that can't be written is said, not fatal: the run itself is done.
local function share_timing(sys: cli.System, path: string, m: merge.Merged)
	local dir = path:match("^(.+)/[^/]*$")
	if dir then
		sys.mkdir(dir)
	end
	local text = report.json(merge.timing(m, read_timing(path) or {})) .. "\n"
	local f = io.open(path, "wb")
	if not f then
		sys.print("chaperone: cannot write the timing file " .. path)
		return
	end
	f:write(text)
	f:close()
end

-- `chaperone run`: every selected spec file, returns the exit code.
local function run_specs(sys: cli.System, o: options.Options): integer
	local s, err = setup(sys, o)
	if not s then
		sys.print("chaperone: " .. err)
		return 2
	end
	local names, modules, why = specs_to_run(sys, o, s)
	if not names then
		sys.print("chaperone: " .. why)
		return 2
	end
	-- the last run's timing in this output folder, else the shared file's (a fresh checkout has no output yet)
	local shared = o.timing and absolute(sys, o.timing)
	local timing = read_timing(s.out .. "/timing.json") or (shared and read_timing(shared)) or {}
	-- an unrecorded run keeps the last recordings, which someone may still be watching
	local keep = not o.record and "record" or nil
	sys.empty(s.out, keep)
	local record_dir = o.record and (s.out .. "/record") or nil
	if record_dir then
		sys.mkdir(record_dir)
	end
	local work = plan.work(names, timing, o.shard and not o.record)
	local workers = o.workers or plan.workers(sys.machine())
	workers = math.min(workers, #work)
	local skip_draw = o.skip_draw and not o.headed and not o.record
	local env = env_for(o, s.lua_path, true)
	local common = common_args(o)

	local runs: {merge.Run} = {}
	local running: {integer: {process.Proc, plan.Work}} = {}
	local next_work = 1
	local function start(worker: integer)
		local w = work[next_work]
		next_work = next_work + 1
		local module = modules[w.name]
		local snapshots = o.snapshots and absolute(sys, o.snapshots) .. "/" .. w.name
		if o.update_snapshots then
			sys.mkdir(snapshots)
		end
		local args = { s.game, "--e2e", module, "--worker", tostring(worker), "--out", s.out, "--snapshots", snapshots }
		for _, a in ipairs(common) do
			args[#args + 1] = a
		end
		if o.file then
			args[#args + 1] = "--file"
			args[#args + 1] = o.file
		end
		if record_dir then
			args[#args + 1] = "--record"
			args[#args + 1] = record_dir
			if o.record_frames then
				args[#args + 1] = "--record-frames"
			end
		end
		if skip_draw then
			args[#args + 1] = "--skip-draw"
		end
		if w.shard then
			args[#args + 1] = "--shard"
			args[#args + 1] = w.shard.index .. "/" .. w.shard.total
		end
		local base = ("%s/.%s%s"):format(s.out, w.name, w.shard and (".s" .. w.shard.index) or "")
		running[worker] = { sys.start(base, env, love_argv(sys, o, args), sys.now()), w }
	end
	for worker = 1, workers do
		start(worker)
	end
	while next(running) do
		sys.sleep(POLL)
		for worker = 1, workers do
			local r = running[worker]
			if r then
				local p, w = r[1], r[2]
				local now = sys.now()
				local code = sys.poll(p, now, o.stall, o.wall)
				if code then
					local module = modules[w.name]
					local text = read(s.out .. "/" .. plan.report_name(module, w.shard and w.shard.index))
					runs[#runs + 1] = {
						name = w.name,
						shard = w.shard and w.shard.index,
						code = code,
						seconds = now - p.started,
						report = text and json.decode(text) as merge.Report,
					}
					local title = w.name .. (w.shard and (" (shard %d/%d)"):format(w.shard.index, w.shard.total) or "")
					sys.print(("── %s (%.1f s)\n%s"):format(title, now - p.started, process.output(p)))
					running[worker] = nil
					if next_work <= #work then
						start(worker)
					end
				end
			end
		end
	end

	local m = merge.runs(runs)
	write(s.out .. "/report.json", report.json(m) .. "\n")
	write(s.out .. "/timing.json", report.json(merge.timing(m, timing)) .. "\n")
	if shared then
		share_timing(sys, shared, m)
	end
	sys.print(("chaperone: %s (%s/report.json)"):format(merge.line(m.summary), o.out))
	return m.ok and 0 or 1
end

-- `chaperone agent <run.json> --agent <agent>`: resolves the agent before the game starts, says what will run (or how
-- to install it, when it isn't installed) and plays the run with it.
local function host_agent(sys: cli.System, o: options.Options, s: Setup, env: {string: string}, argv: {string}): integer
	if sys.windows then
		sys.print("chaperone: --agent runs need macOS or Linux; lua-acp-client doesn't run on Windows")
		return 2
	end
	local a, why = cli.load_acp()
	if not a then
		sys.print("chaperone: " .. why)
		return 2
	end
	local run: agent_host.Run = {
		agent = o.agent,
		agents = o.agents,
		agents_file = o.agents_file and absolute(sys, o.agents_file),
		argv = argv,
		env = env,
		game = s.game,
		cwd = sys.cwd(),
		stall = o.stall,
		wall = o.wall,
		version = cli.VERSION,
		print = sys.print,
	}
	local launch, err = agent_host.resolve(a, run)
	if not launch then
		sys.print(("chaperone: cannot start the agent %s.\n%s\nchaperone never installs agents."):format(o.agent, err))
		return 2
	end
	sys.print("chaperone: the agent is " .. agent_host.describe(launch))
	return agent_host.play(a, launch, run)
end

-- `chaperone replay <file>` and `chaperone agent <run.json>`: one process in the foreground.
local function run_one(sys: cli.System, o: options.Options): integer
	local s, err = setup(sys, o)
	if not s then
		sys.print("chaperone: " .. err)
		return 2
	end
	local file = absolute(sys, o.files[1])
	if not sys.exists(file) then
		sys.print("chaperone: no file at " .. file)
		return 2
	end
	local name = file:match("([^/]+)$"):gsub("%.[^.]*$", "")
	local out = s.out .. "/" .. o.command .. "/" .. name
	sys.remove(out)
	sys.mkdir(out)
	local args = { s.game, "--e2e", s.package .. "." .. o.command, "--worker", "1", "--out", out }
	for _, a in ipairs(common_args(o)) do
		args[#args + 1] = a
	end
	args[#args + 1] = "--" .. o.command
	args[#args + 1] = file
	if o.record then
		args[#args + 1] = "--record"
		args[#args + 1] = out .. "/record"
	end
	local env = env_for(o, s.lua_path, false)
	if o.command == "agent" and o.agent then
		return host_agent(sys, o, s, env, love_argv(sys, o, args))
	end
	return sys.run(env, love_argv(sys, o, args))
end

-- Runs the command line `argv`; returns the exit code (0 passed, 1 failed, 2 a usage or setup error).
function cli.main(argv: {string}, sys?: cli.System): integer
	sys = sys or cli.system()
	local o, err = options.parse(argv, sys.getenv, function(path: string): {string: any}, string, string
		local file = path and absolute(sys, path) or config_file.find(absolute(sys, "."), sys.exists)
		if not file then
			return nil, nil, nil
		end
		local values, why = config_file.read(file)
		return values, file, why
	end)
	if not o then
		sys.print("chaperone: " .. err .. "\n`chaperone help` lists the options.")
		return 2
	elseif o.command == "help" then
		sys.print(options.USAGE)
		return 0
	elseif o.command == "version" then
		sys.print("chaperone " .. cli.VERSION)
		return 0
	elseif o.command == "run" then
		return run_specs(sys, o)
	end
	return run_one(sys, o)
end

return cli
