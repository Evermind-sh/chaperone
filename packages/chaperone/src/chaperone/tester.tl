-- The `t` every test and hook receives (chaperone.context's `T`), built over a host: frames, time, input, saves,
-- fixtures, screenshots, agents and timed runs, each a thin call into the piece that does it. LÖVE glue, covered by
-- the example game's e2e specs (examples/basic/e2e/).
local type agent = require("chaperone.agent")
local agent_run = require("chaperone.agent_run")
local audio = require("chaperone.audio")
local context = require("chaperone.context")
local expect = require("chaperone.expect")
local host = require("chaperone.host")
local shots = require("chaperone.shots")
local snapshot = require("chaperone.snapshot")
local timing = require("chaperone.timing")
local type measure = require("chaperone.measure")
local type network = require("chaperone.network")

local record tester
end

-- Deletes everything under `dir` in the save folder (files from the game's source folder are left alone).
function tester.clear(dir: string)
	local save = love.filesystem.getSaveDirectory()
	for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
		local path = dir == "" and name or dir .. "/" .. name
		if love.filesystem.getRealDirectory(path) == save then
			local info = love.filesystem.getInfo(path)
			if info and info.type == "directory" then
				tester.clear(path)
			end
			love.filesystem.remove(path)
		end
	end
end

-- The `t` for the run `h`, and the hook that cleans up the fixtures a test built.
function tester.new(h: host.Host): context.T, function(t: context.T)
	local o, cfg = h.o, h.cfg
	local keyboard, pad, mouse, touch = h.keyboard, h.pad, h.mouse, h.touch
	local load_args: {string} = {}

	local t: context.T = {
		clock = h.clock,
		keyboard = keyboard,
		gamepad = pad,
		mouse = mouse,
		touch = touch,
		worker = o.worker,
		dt = h.dt,
		store = {},
	}

	-- fixtures built in the current test, and their cleanups (run in reverse order after it)
	local built: {string: any} = {}
	local cleanups: {function()} = {}
	function t:use(name: string): any
		if built[name] == nil then
			local fixture = cfg.fixtures and cfg.fixtures[name]
			if not fixture then
				expect.fail(("no fixture named %q in the e2e config"):format(name))
			end
			local value, cleanup = fixture(self)
			built[name] = value == nil and false or value
			if cleanup then
				cleanups[#cleanups + 1] = cleanup
			end
		end
		return built[name]
	end
	local function clean_fixtures(_: context.T)
		local pending = cleanups
		built, cleanups = {}, {}
		for i = #pending, 1, -1 do
			pending[i]()
		end
	end
	local function wait(): number
		return host.wait(h)
	end
	t.expect = function<V>(_: context.T, value: V): expect.Expectation<V>
		return expect.value(value)
	end
	t.poll = function<V>(_: context.T, read: (function(): V), timeout?: number): expect.Expectation<V>
		return expect.poll(read, wait, timeout or h.timeout)
	end
	function t:wait_for(ready: (function(): boolean), timeout?: number, description?: string)
		local limit = timeout or h.timeout
		local waited: number = 0
		while not ready() do
			if waited >= limit then
				expect.fail(("timed out after %.2f s waiting for %s"):format(waited, description or "the condition"))
			end
			waited = waited + wait()
		end
	end
	function t:frames(n: integer)
		host.frames(h, n)
	end
	function t:advance(seconds: number)
		host.frames(h, math.floor(seconds / h.dt + 0.5))
	end
	function t:get(name: string): any
		local v = h.exposed(name)
		if v == nil then
			expect.fail(("the game exposed nothing named %q (e2e.expose)"):format(name))
		end
		return v
	end
	function t:reload(value?: integer, argv?: {string})
		if h.rec then
			h.rec:event("reload")
		end
		keyboard:release_all()
		pad:release_all()
		touch:release_all()
		mouse:release_all()
		local seed = value or h.seed_value
		love.math.setRandomSeed(seed)
		math.randomseed(seed)
		host.load(h, argv or load_args)
		-- the game before the reload is garbage now: collected at once, so its canvases (freed only when Lua collects
		-- them) leave the GPU's texture memory before the spec reads it
		collectgarbage("collect")
		collectgarbage("collect")
	end
	function t:clear()
		tester.clear("")
	end
	function t:step(dt: number, wall?: number)
		host.frame(h, dt, wall)
	end
	function t:focus(focused: boolean)
		if love.focus then
			love.focus(focused)
		end
	end
	function t:click(x: number, y: number, button?: integer)
		mouse:click(x, y, button)
	end
	function t:click_mark(name: string, button?: integer)
		for _, m in ipairs(shots.frame_marks(h, ("click_mark(%q)"):format(name))) do
			if m.k == name or m.s == name then
				mouse:click(m.x + m.w / 2, m.y + m.h / 2, button)
				return
			end
		end
		expect.fail(("click_mark: the frame drew no UI mark %q"):format(name))
	end
	function t:mouse_move(x: number, y: number)
		mouse:move(x, y)
	end
	function t:drag(x1: number, y1: number, x2: number, y2: number, seconds?: number, button?: integer)
		mouse:drag(x1, y1, x2, y2, seconds, button)
	end
	function t:wheel(dx: number, dy: number)
		mouse:wheel(dx, dy)
	end
	function t:tap(x: number, y: number)
		touch:tap(x, y)
	end
	function t:touch_down(id: any, x: number, y: number, pressure?: number)
		touch:down(id, x, y, pressure)
	end
	function t:touch_move(id: any, x: number, y: number, pressure?: number)
		touch:move(id, x, y, pressure)
	end
	function t:touch_up(id: any)
		touch:up(id)
	end
	function t:expect_quit(status?: any, timeout?: number)
		local limit = timeout or h.timeout
		local waited: number = 0
		while not h.quit do
			if waited >= limit then
				expect.fail(("the game didn't quit within %.2f s"):format(waited))
			end
			waited = waited + wait()
		end
		local q = h.quit
		q.expected = true
		if status ~= nil and q.status ~= status then
			expect.fail(("the game quit with exit status %s, not %s"):format(tostring(q.status), tostring(status)))
		end
	end
	function t:quit(): boolean
		h.events:push("quit")
		host.frame(h)
		if h.quit then
			h.quit.expected = true
			return true
		end
		return false
	end
	local function mixer(): audio.Mixer
		if not h.mixer then
			expect.fail("the config turns the virtual audio off (audio = false), so no sounds are logged")
		end
		return h.mixer
	end
	function t:sounds(): {audio.Play}
		return mixer().plays
	end
	function t:expect_sound(sound: any, timeout?: number): audio.Play
		local m = mixer()
		local limit = timeout or h.timeout
		local waited: number = 0
		while true do
			for _, p in ipairs(m.plays) do
				if audio.matches(p, sound) then
					return p
				end
			end
			if waited >= limit then
				local played: {string} = {}
				for i, p in ipairs(m.plays) do
					played[i] = audio.describe(p, m)
				end
				local wanted = sound is string and ("%q"):format(sound) or "the source"
				expect.fail(
					("no sound %s played within %.2f s (played: %s)"):format(
						wanted,
						waited,
						#played > 0 and table.concat(played, ", ") or "none"
					)
				)
			end
			waited = waited + wait()
		end
	end
	local function net(): network.Network
		if not h.net then
			expect.fail("the config leaves the real network to the game (network = false), so no requests are logged")
		end
		return h.net
	end
	function t:requests(): {network.Request}
		return net().requests
	end
	function t:route(key: string, answer: network.Route)
		net():route(key, answer)
	end
	function t:reset()
		tester.clear("")
		self:reload()
	end
	function t:write_save(path: string, contents: string)
		local dir = path:match("^(.*)/[^/]*$")
		if dir then
			love.filesystem.createDirectory(dir)
		end
		assert(love.filesystem.write(path, contents))
	end
	function t:read_save(path: string): string
		if love.filesystem.getRealDirectory(path) ~= love.filesystem.getSaveDirectory() then
			return nil
		end
		return (love.filesystem.read(path))
	end
	function t:save_dir(): string
		return love.filesystem.getSaveDirectory()
	end
	function t:screenshot(name: string, opts?: snapshot.Options)
		shots.take(h, name, opts)
	end
	function t:agent(run_seed: {string: any}): agent.Game
		-- the seed's day and hour, as a run sets them: before the game first loads, on an empty save folder
		local start = agent_run.start_clock(h, run_seed)
		if start then
			h.clock:set(start)
			self:reset()
		end
		agent_run.setup(h, run_seed)
		return (agent_run.game(h))
	end
	function t:mark(name: string)
		if h.rec then
			h.rec:event("mark", { name = name })
		end
	end
	function t:timed(label: string, probe: function(): string, body: function()): measure.Moment
		return timing.timed(h, label, probe, body)
	end
	function t:measure(label: string, opts?: context.MeasureOptions): {measure.Result}
		return timing.measure(h, label, opts)
	end
	return t, clean_fixtures
end

return tester
