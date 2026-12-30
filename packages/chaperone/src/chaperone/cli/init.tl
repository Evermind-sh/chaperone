-- The chaperone runner, `chaperone run`: runs each spec file of a LÖVE game in its own `love` process (several at once,
-- longest first, each worker with its own save folder), prints each file's output as it finishes, merges the reports
-- into <out>/report.json and fails when anything failed. Also `chaperone replay` (a recording of real play as one
-- test) and `chaperone agent` (an outside process plays the game over stdin and stdout).
--
-- Each process is `love <game> --e2e <spec module> …` (chaperone.args reads the rest). The game finds chaperone, its
-- specs and its config through LUA_PATH, which the runner sets: LÖVE's own loader looks in the game folder first and
-- then on package.path, so nothing of chaperone needs to be inside the game. A game whose build leaves chaperone out
-- (`pcall(require, "chaperone")` in main.lua finds nothing) runs as it always does.
local json = require("chaperone.json")
local merge = require("chaperone.cli.merge")
local options = require("chaperone.cli.options")
local plan = require("chaperone.cli.plan")
local process = require("chaperone.cli.process")
local report = require("chaperone.report")
local shell = require("chaperone.shell")

local record cli
	-- The rock's version, written in when it is packed.
	VERSION: string
	-- The real machine.
	system: function(): System
	-- The first file `path` (package.path's form) has for module `name`, or nil: package.searchpath, which Lua 5.1
	-- lacks.
	search: function(name: string, path: string): string

	-- What the runner asks of the machine, so a spec can stand in for it.
	record System
		-- Seconds on a monotonic-enough clock, and a pause of that many.
		now: function(): number
		sleep: function(seconds: number)
		-- A command's whole output (`sh -c`), or "" when it fails.
		capture: function(command: string): string
		-- Runs a shell command, true when it succeeded.
		execute: function(command: string): boolean
		print: function(text: string)
		getenv: function(name: string): string
		-- Where this module was loaded from (package.searchpath's answer for "chaperone"), to put on LUA_PATH.
		home: string
	end
end

cli.VERSION = "scm"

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

function cli.system(): cli.System
	local home = cli.search("chaperone", package.path)
	return {
		now = function(): number
			-- os.time has whole seconds only; `date +%s.%N` has more on Linux, and GNU-less macOS gives "%N" back
			local p = io.popen("date +%s.%N 2>/dev/null")
			local text = p and p:read("*a") or ""
			if p then
				p:close()
			end
			return tonumber(text:match("^(%d+%.%d+)")) or tonumber(text:match("^(%d+)")) or os.time()
		end,
		sleep = function(seconds: number)
			os.execute(("sleep %.2f"):format(seconds))
		end,
		capture = function(command: string): string
			local p = assert(io.popen(command .. " 2>/dev/null"))
			local text = p:read("*a")
			p:close()
			return text
		end,
		execute = function(command: string): boolean
			local ok = os.execute(command) as any
			return ok == true or ok == 0
		end,
		print = print,
		getenv = os.getenv,
		home = home,
	}
end

local function lines(text: string): {string}
	local out: {string} = {}
	for line in text:gmatch("[^\n]+") do
		out[#out + 1] = line
	end
	return out
end

local function absolute(sys: cli.System, path: string): string
	if path:sub(1, 1) == "/" then
		return path
	end
	local cwd = sys.getenv("PWD") or sys.capture("pwd"):gsub("%s+$", "")
	local p = path:gsub("^%./", "")
	if p == "." then
		return cwd
	end
	return cwd .. "/" .. p
end

local function exists(sys: cli.System, path: string): boolean
	return sys.execute("test -e " .. shell.quote(path))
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
	if sys.capture("sysctl -n sysctl.proc_translated"):match("^1") then
		argv = { "/usr/bin/arch", "-arm64" }
	end
	argv[#argv + 1] = o.love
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
	if not exists(sys, game .. "/main.lua") then
		return nil, game .. " has no main.lua: --game names the folder love runs"
	end
	local specs = absolute(sys, o.specs)
	local parent, pkg = specs:match("^(.*)/([%a_][%w_]*)$")
	if not parent then
		return nil, ("the specs folder's name must be a Lua module name (like e2e), not %q"):format(specs)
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

-- `chaperone run`: every selected spec file, returns the exit code.
local function run_specs(sys: cli.System, o: options.Options): integer
	local s, err = setup(sys, o)
	if not s then
		sys.print("chaperone: " .. err)
		return 2
	end
	local all = plan.discover(lines(sys.capture("ls " .. shell.quote(s.specs))))
	local names, unknown = plan.select(all, o.files)
	if not names then
		sys.print(("chaperone: no spec named %s in %s"):format(table.concat(unknown, ", "), s.specs))
		return 2
	elseif #names == 0 then
		sys.print("chaperone: " .. s.specs .. " has no *_e2e.lua specs")
		return 2
	end
	if not o.config and exists(sys, s.specs .. "/config.lua") then
		o.config = s.package .. ".config"
	end
	local timing = (json.decode(read(s.out .. "/timing.json") or "{}") or {}) as plan.Timing
	-- an unrecorded run keeps the last recordings, which someone may still be watching
	local keep = o.record and "" or " ! -name record"
	sys.execute(
		("mkdir -p %s && find %s -mindepth 1 -maxdepth 1%s -exec rm -rf {} +"):format(
			shell.quote(s.out),
			shell.quote(s.out),
			keep
		)
	)
	local record_dir = o.record and (s.out .. "/record") or nil
	if record_dir then
		sys.execute("mkdir -p " .. shell.quote(record_dir))
	end
	local work = plan.work(names, timing, not o.record)
	local workers = o.workers
		or plan.workers(
			plan.machine(
				sys.capture("sysctl -n hw.ncpu || nproc"),
				sys.capture("sysctl -n vm.loadavg || cat /proc/loadavg")
			)
		)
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
		local module = s.package .. "." .. w.name
		local snapshots = o.snapshots and absolute(sys, o.snapshots) .. "/" .. w.name
		if o.update_snapshots then
			sys.execute("mkdir -p " .. shell.quote(snapshots))
		end
		local args = { s.game, "--e2e", module, "--worker", tostring(worker), "--out", s.out, "--snapshots", snapshots }
		for _, a in ipairs(common) do
			args[#args + 1] = a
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
		running[worker] = { process.start(base, process.command(env, love_argv(sys, o, args)), sys.now()), w }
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
				local code = process.poll(p, now, o.stall, o.wall)
				if code then
					local module = s.package .. "." .. w.name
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
	sys.print(("chaperone: %s (%s/report.json)"):format(merge.line(m.summary), o.out))
	return m.ok and 0 or 1
end

-- `chaperone replay <file>` and `chaperone agent <run.json>`: one process in the foreground.
local function run_one(sys: cli.System, o: options.Options): integer
	local s, err = setup(sys, o)
	if not s then
		sys.print("chaperone: " .. err)
		return 2
	end
	local file = absolute(sys, o.files[1])
	if not exists(sys, file) then
		sys.print("chaperone: no file at " .. file)
		return 2
	end
	local name = file:match("([^/]+)$"):gsub("%.[^.]*$", "")
	local out = s.out .. "/" .. o.command .. "/" .. name
	sys.execute(("rm -rf %s && mkdir -p %s"):format(shell.quote(out), shell.quote(out)))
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
	return process.run(process.command(env_for(o, s.lua_path, false), love_argv(sys, o, args)))
end

-- Runs the command line `argv`; returns the exit code (0 passed, 1 failed, 2 a usage or setup error).
function cli.main(argv: {string}, sys?: cli.System): integer
	sys = sys or cli.system()
	local o, err = options.parse(argv, sys.getenv)
	if not o then
		sys.print("chaperone: " .. err .. "\n\n" .. options.USAGE)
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
