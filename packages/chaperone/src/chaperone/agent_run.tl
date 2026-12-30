-- An agent run's side of the driver: sets the game up from a run's seed, builds the
-- `agent.Game` an agent plays through the virtual pad and keyboard, and answers the host over stdin and stdout until
-- the run ends. The pure session logic is chaperone.agent; this is the LÖVE glue around it, covered by the example
-- game's e2e specs (examples/basic/e2e/).
--
-- An agent run plays the game through the modules the app exposes, so this file stays free of any game's own code:
--
--   e2e.expose("agent_world")    -- the scene of the game in progress, or nil while no game has been started
--   e2e.expose("agent_seed")     -- applies a seed to a fresh scene
--   e2e.expose("agent_reopen")   -- what a seed asks of the reopened game that the save doesn't keep
--   e2e.expose("agent_title")    -- a first boot, with no game started (a seed's `purpose = "title"`)
--   e2e.expose("agent_see")      -- the observation's state, whichever screen is up
--   e2e.expose("agent_control")  -- how an action becomes a press of the virtual pad
--   e2e.expose("agent_controls") -- the controls data the actions are read from
--   e2e.expose("agent_over")     -- whether the run has nothing left to play (the player quit, the ending)
--   e2e.expose("agent_log")      -- the save's event log, oldest first (an observation carries a slice of it)
--   e2e.expose("agent_ask")      -- runs a read-only SELECT against the save
--   e2e.expose("agent_schema")   -- the save's tables and their columns
--   e2e.expose("agent_skip_opening") -- reads any opening story past, so the game takes input
--
-- An app that exposes none of them is an app no agent can play, which this says rather than pretending.
local agent = require("chaperone.agent")
local args = require("chaperone.args")
local files = require("chaperone.files")
local host = require("chaperone.host")
local shots = require("chaperone.shots")
local wire = require("chaperone.wire")

local record agent_run
	-- The game side of an agent run, as the app exposes it: how to make a control pressing the
	-- virtual pad and keyboard under the app's controls data, and press, release and let go of its actions.
	record Control
		new: function(pad: any, keyboard: any, controls: any): any
		pressed: function(control: any, action: string)
		released: function(control: any, action: string)
		-- The key an action presses; raises when nothing binds it.
		key: function(control: any, action: string): string, boolean
		release_all: function(control: any)
	end
end

local function given(h: host.Host, name: string): any
	local value = h.exposed(name)
	if value == nil then
		error("this app has no e2e.expose(\"" .. name .. "\"): an agent can't play it", 0)
	end
	return value
end

-- Puts the game where a run's seed starts it, once the game has loaded (on the seed's day and hour: `agent.start`
-- is the clock's before the first load). `"title"` is a first boot, with no game started. Otherwise the opening
-- story is skipped, as a spec skips it: a scene may hold the input until it is read on, so an agent that did not
-- know to read it would find that nothing it pressed did anything. And unless the seed is `"fresh"` (a new game as
-- it starts), the described state is set up on that game, saved the way closing the game does, and opened again as
-- a player would find it. `"pending"` is a host that wrote the run before its agent described a state, so reaching
-- here means the host broke its own contract.
function agent_run.setup(h: host.Host, start: {string: any})
	if start.purpose == "pending" then
		error("this run's seed is still pending: the host must write the described state before starting the game", 0)
	end
	if start.purpose == "title" then
		(given(h, "agent_title") as function())()
		host.frame(h)
		return
	end
	local world = given(h, "agent_world") as function(): any
	if start.past_opening ~= false and world() then
		(given(h, "agent_skip_opening") as function(any))(world())
		host.frame(h)
	end
	if start.purpose == "fresh" then
		return
	end
	local scene = world()
	if not scene then
		error("a seeded run starts in a game in progress, and the game opened with none", 0)
	end
	(given(h, "agent_seed") as function(any, {string: any}))(scene, start)
	host.frame(h)
	-- `love.quit` writes the save without the quit event a `love.event.quit` would queue, which the frame loop
	-- would turn into a closed window
	love.quit()
	love.load({} as {string}, {} as {string})
	host.frame(h)
	(given(h, "agent_reopen") as function({string: any}))(start)
	host.frame(h)
end

-- The game an agent plays (agent.Game), and how to let go of whatever it still holds. A press goes down on the same
-- virtual pad and keyboard a spec presses, so it reaches the game through its own callbacks and routing (whatever
-- screen is up). Every frame is a whole one, drawn and presented, and timed on the real clock, so a run on slower
-- hardware reports that hardware's frame times.
function agent_run.game(h: host.Host): agent.Game, function()
	local real_time = h.real_time
	local control_module = given(h, "agent_control") as agent_run.Control
	local control = control_module.new(h.pad, h.keyboard, (given(h, "agent_controls") as function(): any)())
	-- each stepped frame's wall time, in milliseconds, until the act's observation reads them
	local timings: {number} = {}
	-- and the update part of each, so a slow frame can be told update from draw
	local updates: {number} = {}
	local game: agent.Game = {
		see = (given(h, "agent_see") as function(): {string: any}),
		pressed = function(action: string)
			control_module.pressed(control, action)
		end,
		released = function(action: string)
			control_module.released(control, action)
		end,
		knows = function(action: string): boolean
			return (pcall(control_module.key, control, action))
		end,
		frames = function(n: integer)
			for _ = 1, n do
				local before = real_time()
				h.update_ms = 0
				host.frame(h)
				timings[#timings + 1] = (real_time() - before) * 1000
				updates[#updates + 1] = h.update_ms
			end
		end,
		perf = function(): agent.Perf
			local p = agent.split(agent.perf(timings), timings, updates)
			timings, updates = {}, {}
			p.lua_kb = collectgarbage("count")
			-- Linux's own count of the process's resident memory; the Mac has no /proc
			local status = io.open("/proc/self/status", "r")
			if status then
				p.rss_kb = agent.rss_kb(status:read("*a"))
				status:close()
			end
			return p
		end,
		over = (given(h, "agent_over") as function(): boolean),
		log = (given(h, "agent_log") as function(): {agent.Entry}),
		ask = (given(h, "agent_ask") as function(string, {any}): {string: any}),
		schema = (given(h, "agent_schema") as function(): {string: any}),
		-- an act's clicks and taps, on the same virtual mouse and touchscreen a spec uses
		point = function(kind: string, down: boolean, x: number, y: number, button: integer)
			if kind == "tap" then
				if down then
					h.touch:down("agent", x, y)
				else
					h.touch:up("agent")
				end
			elseif down then
				h.mouse:move(x, y)
				h.mouse:down(button)
			else
				h.mouse:up(button)
			end
		end,
	}
	return game, function()
		control_module.release_all(control)
	end
end

-- Plays an agent run: answers the host over stdin and stdout until it ends the conversation, the game is over, or
-- the run's limits are reached.
function agent_run.drive(h: host.Host, run: args.AgentRun)
	agent_run.setup(h, run.seed)
	local game, let_go = agent_run.game(h)
	local session = agent.session(run.purpose, run.seed, { max_frames = run.max_frames, max_acts = run.max_acts })
	-- one JSON object a line, in and out
	local stdin, stdout = io.stdin, io.stdout
	local w = wire.of(function(): string
		return stdin:read("*l")
	end, function(text: string)
		stdout:write(text, "\n")
		stdout:flush()
	end)
	-- a screenshot: the screen canvas, drawn now if this run hasn't drawn (a `--skip-draw` run hasn't), which is
	-- what a player sees whatever the window is doing offscreen
	local function shoot(): string
		if not h.drawn then
			host.draw(h)
		end
		files.mkdir(run.shots)
		local path = run.shots .. "/" .. tostring(h.clock.mono) .. ".png"
		path = path:gsub("[^%w%/%-%._]", "-")
		files.write(path, shots.png(h.screen:newImageData()))
		return path
	end
	agent.drive(session, game, w, h.dt, shoot)
	let_go()
end

-- The clock a run's seed starts on (its date and hour over the run's own start), or nil to keep the run's.
function agent_run.start_clock(h: host.Host, run_seed: {string: any}): os.DateTable
	return agent.start(run_seed, h.real_date("*t", h.clock.wall) as os.DateTable)
end

return agent_run
