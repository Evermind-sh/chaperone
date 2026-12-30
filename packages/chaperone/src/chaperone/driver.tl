-- The LÖVE side of e2e runs: replaces love.run so the spec file, not the event loop, decides when frames happen. Each
-- frame runs the game's own love.update(dt) and love.draw() with a fixed dt, virtual clocks (love.timer, os.time,
-- os.date) and virtual input (the game's key and gamepad callbacks, love.keyboard.isDown and a virtual joystick).
-- Real input is dropped. The game draws into an offscreen screen canvas (love.graphics.setCanvas() with no canvas
-- means that canvas), so screenshots work with the window minimised.
--
-- With `--record <dir>`, every test is recorded (chaperone.recorder): each frame is drawn at the virtual screen's size
-- (half the window, when the game draws its screen scaled 2x, so nothing is lost) and piped to ffmpeg.
--
-- With `--replay <file>`, the run is that recording of real play (chaperone.replay) instead of a spec module's tests.
--
-- Each worker process gets its own save identity (`<identity>-e2e-<place>-<worker>`, the place a hash of the output
-- folder), emptied at start, so parallel spec files, and runs from different checkouts, never share a save folder or
-- database.
--
-- The run's state and frame loop are chaperone.host; the rest is split by what it does: chaperone.virtual (the
-- virtual world over LÖVE), chaperone.tester (the `t` object), chaperone.shots, chaperone.timing and
-- chaperone.agent_run. This file puts them together and runs the file's tests. Covered by the example game's e2e
-- specs (examples/basic/e2e/).
local agent_run = require("chaperone.agent_run")
local args = require("chaperone.args")
local clock = require("chaperone.clock")
local config = require("chaperone.config")
local context = require("chaperone.context")
local files = require("chaperone.files")
local host = require("chaperone.host")
local recorder = require("chaperone.recorder")
local replay = require("chaperone.replay")
local report = require("chaperone.report")
local runner = require("chaperone.runner")
local snapshot = require("chaperone.snapshot")
local takeover = require("chaperone.takeover")
local tester = require("chaperone.tester")
local virtual = require("chaperone.virtual")

local record driver
end

-- The folder with the app's compiled e2e specs when its build leaves them out, or nil: a release build may do
-- that and compile the specs into dist/tl/<app>, beside the build in dist.
local function outside_specs(): string
	local dist, app = love.filesystem.getSource():match("^(.-)/?([^/]+)/?$")
	if not app then
		return nil
	end
	return (dist == "" and "tl/" or dist .. "/tl/") .. app .. "/"
end

local function exists(path: string): boolean
	local f = io.open(path)
	if f then
		f:close()
	end
	return f ~= nil
end

-- The project config: `--config`, else `e2e.config` if the app has one (in its build or `specs`), else none.
local function load_config(name: string, specs: string): config.Config
	if not name
		and not love.filesystem.getInfo("e2e/config.lua")
		and not (specs and exists(specs .. "e2e/config.lua")) then
		return {}
	end
	return require(name or "e2e.config") as config.Config
end

-- Starts recording: the canvas the screen's frames are scaled onto, and the recorder that pipes them to ffmpeg.
local function start_recorder(h: host.Host)
	local o = h.o
	local width, height = math.floor(h.screen:getWidth() / 2), math.floor(h.screen:getHeight() / 2)
	h.record_canvas = love.graphics.newCanvas(width, height)
	local rec = recorder.new({
		dir = o.record,
		spec = o.spec,
		width = width,
		height = height,
		fps = 1 / h.dt,
		frames = o.record_frames,
		io = {
			open = function(path: string): recorder.Sink
				return assert(io.open(path, "wb")) as recorder.Sink
			end,
			popen = function(command: string): recorder.Sink
				return assert(io.popen(command, "w")) as recorder.Sink
			end,
			mkdir = files.mkdir,
		},
	})
	h.rec = rec
	-- the spec's folder, inside the game or, outside it, where Lua's loader finds it
	local searchpath = (package as {string: any}).searchpath as function(string, string): string
	h.stack_roots = recorder.roots(o.spec, searchpath and searchpath(o.spec, package.path))
	-- every UI element's rectangle, written into each frame's timeline (config.marks)
	local marks = h.cfg.marks
	if marks then
		marks.on, marks.transform = true, love.graphics.transformPoint
	end
	-- clock jumps draw no frames, so they show up only as events
	local c = h.clock
	local set, advance = c.set, c.advance
	c.set = function(self: clock.Clock, when: number | os.DateTable)
		set(self, when)
		rec:event("clock", { wall = self.wall })
	end
	c.advance = function(self: clock.Clock, seconds: number)
		advance(self, seconds)
		rec:event("clock", { wall = self.wall, advanced = seconds })
	end
end

-- The file of tests to run: the recording of real play (`--replay`) as one test, a compiled spec outside the app
-- (`--file`), or the spec module.
local function load_file(h: host.Host): runner.File<context.T>
	local o = h.o
	local file: runner.File<context.T>
	if o.replay then
		-- one test: the recording, from its own save folder; the config's first load would open the database the
		-- replay is about to replace
		local recording = replay.parse(assert(files.read(o.replay), "no recording at " .. o.replay))
		file = runner.file(function(s: runner.Suite<context.T>)
			s:test(o.replay:match("[^/]*$"), function(tt: context.T)
				replay.run(recording, tt, function(data: string): string
					return love.data.decode("string", "base64", data) as string
				end)
			end)
		end)
	elseif o.file then
		local chunk = assert(load(assert(files.read(o.file), "no spec at " .. o.file), args.chunk(o.spec)))
		file = chunk() as runner.File<context.T>
	else
		file = require(o.spec) as runner.File<context.T>
	end
	assert(type(file) == "table" and file.root, o.spec .. " must return e2e.file(...)")
	return file
end

-- The project config wraps the file: setup and the first load are its first before_all hooks (so a game that fails
-- to load fails every test), its each-hooks run outside the file's, and fixture cleanups run last. Before them all,
-- each test starts with no sounds or requests logged and none of the last test's routes; after them all, a quit the
-- test didn't expect fails it.
local function wrap_hooks(h: host.Host, file: runner.File<context.T>, clean_fixtures: function(t: context.T))
	local cfg = h.cfg
	local root = file.root
	local first: {runner.Hook<context.T>} = {}
	if cfg.setup then
		first[#first + 1] = cfg.setup
	end
	if cfg.load ~= false and not h.o.replay then
		first[#first + 1] = function(tt: context.T)
			tt:reload(nil, file.args)
		end
	end
	for i, hook in ipairs(first) do
		table.insert(root.before_all, i, hook)
	end
	if cfg.teardown then
		root.after_all[#root.after_all + 1] = cfg.teardown
	end
	if cfg.before_each then
		table.insert(root.before_each, 1, cfg.before_each)
	end
	if cfg.after_each then
		root.after_each[#root.after_each + 1] = cfg.after_each
	end
	root.after_each[#root.after_each + 1] = clean_fixtures
	table.insert(root.before_each, 1, function(_: context.T)
		if h.mixer then
			h.mixer.plays = {}
		end
		if h.net then
			h.net:reset()
		end
	end)
	root.after_each[#root.after_each + 1] = function(_: context.T)
		local q = h.quit
		if q and not q.expected then
			-- said once: the game stays quit, and the next test's first frame says so
			q.expected = true
			error(host.quit_message({ status = q.status, expected = false }), 0)
		end
	end
end

-- Prints the run's summary and, with `--out`, writes its JSON report; returns the exit code.
local function write_report(h: host.Host, results: {runner.Result}): integer
	local o = h.o
	local counts = runner.summary(results)
	print(("%s: %d passed, %d failed, %d skipped"):format(o.spec, counts.passed, counts.failed, counts.skipped))
	if o.out then
		-- a shard writes beside its siblings (`e2e.boot_e2e.s1.json`, as the chaperone runner names them) so the runner
		-- merges them rather than overwriting
		local shard = o.shard and (".s" .. o.shard.index) or ""
		files.write(
			o.out .. "/" .. snapshot.slug(o.spec) .. shard .. ".json",
			report.encode(
				o.spec,
				o.worker,
				results,
				o.shard and { index = o.shard.index, total = o.shard.total } or nil
			)
		)
	end
	return counts.failed > 0 and 1 or 0
end

-- An agent plays: there is no spec file, so the run is the loop itself, answered over stdin and
-- stdout. The game is loaded first, the way a spec's first load happens in a `before_all` hook, so the seams an app
-- exposes are registered by the time the first command arrives. The run ends when the host says so, when the game is
-- over or when its limits are reached, and never through the runner's report.
local function play_agent(h: host.Host, run: args.AgentRun)
	-- The seed's day and hour are the clock's before the game first loads, so the game began then and a reload is
	-- the same day, not time away the game would catch up on.
	local start = agent_run.start_clock(h, run.seed)
	if start then
		h.clock:set(start)
	end
	if h.cfg.load ~= false then
		host.load(h, {})
	end
	agent_run.drive(h, run)
end

-- Takes over love.run (and love.errorhandler) for a run with options `o`; `exposed` looks up what the game exposed.
function driver.install(o: args.Options, exposed: function(name: string): any)
	io.stdout:setvbuf("line")
	-- LÖVE's own loader comes first, so a build that carries its specs loads its own
	local specs = outside_specs()
	if specs then
		package.path = package.path .. ";" .. specs .. "?.lua"
	end
	local cfg = load_config(o.config, specs)
	local out = o.out and config.absolute(o.out, love.filesystem.getWorkingDirectory())
	love.filesystem.setIdentity(config.identity(cfg, love.filesystem.getIdentity(), o.worker, out))
	tester.clear("")
	-- LÖVE makes the save folder only on its own first write, but an app may write files there with plain io:
	-- in a fresh folder that open would fail, on a checkout's first run only
	love.filesystem.createDirectory("")

	local h = host.new(o, exposed, cfg)
	virtual.install(h)
	local t, clean_fixtures = tester.new(h)

	love.errorhandler = function(msg: string): function(): number | string | nil
		io.stderr:write(debug.traceback("e2e: " .. tostring(msg), 2), "\n")
		return function(): number | string | nil
			return 2
		end
	end

	local function run(): function(): number | string | nil
		if not o.headed then
			-- frames never wait on the display: with vsync each present blocks for a refresh, so a spec would run at
			-- real speed and a long one could pass the runner's per-file limit. The window is already offscreen
			-- (e2e.window, from love.conf): minimising it here would show it black first, and could take focus.
			love.window.setVSync(0)
		end
		host.make_screen(h)
		if o.record then
			start_recorder(h)
		end
		if o.agent then
			play_agent(h, o.agent)
			return function(): number | string | nil
				return 0
			end
		end
		local file = load_file(h)
		wrap_hooks(h, file, clean_fixtures)
		local results = runner.run(file, t, {
			grep = o.grep,
			-- a table literal so args' Shard record is taken as runner's (`--shard`)
			shard = o.shard and { index = o.shard.index, total = o.shard.total } or nil,
			now = function(): number
				return h.clock.mono
			end,
			on_start = function(path: {string}, title: string)
				t.info = { path = path, title = title }
				if h.rec then
					h.rec:start(path, title)
				end
			end,
			on_result = function(r: runner.Result)
				t.info = nil
				if h.rec then
					h.rec:finish(r.status, r.error, r.duration)
				end
				print(report.line(r))
			end,
		})
		local code = write_report(h, results)
		return function(): number | string | nil
			return code
		end
	end
	-- main.lua sets a love.run of the game's own after this, and it must not undo the run's: it is kept for the host
	-- to step instead of calling love.update and love.draw itself
	h.game_run = takeover.field(love as table, "run", run) as function(): function(): function(): any
end

return driver
