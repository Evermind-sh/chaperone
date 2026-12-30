-- The loop an agent plays a game through: the game answers `observe` with what a player can see,
-- applies an `act` (buttons held or pressed, and how long to step), and answers the next `observe` with the new state.
-- The host never touches the game's own callbacks: it sends intents, and this module is what the game turns them into.
--
-- It touches neither love nor io: everything it does to the game goes through the `agent.Game` the caller hands in, so
-- a spec drives the loop with a fake game and no window. The run's cost lives on the `Session` it is given, not here.
local json = require("chaperone.json")
local measure = require("chaperone.measure")
local wire = require("chaperone.wire")

local record agent
	-- The budget a frame has at 60 fps, in milliseconds: a frame over it is one a player sees dropped.
	BUDGET_MS: number

	-- How a run's game is driven: what the scene reads for an observation, presses a button, steps frames and ends.
	record Game
		-- What a player can see now, as JSON-ready tables.
		see: function(): {string: any}
		-- Presses or releases buttons by their action names (`act`), through the game's own callbacks.
		pressed: function(action: string)
		released: function(action: string)
		-- Whether anything binds `action` on the screen up now. An act naming one that nothing binds is refused before
		-- any button moves: pressing it would raise inside the game and end the run over a typo.
		-- @optional
		knows: function(action: string): boolean
		-- Steps `n` frames of the run's dt.
		frames: function(n: integer)
		-- Whether the game is over for good (the player quit, or reached the ending): a run stops there.
		over: function(): boolean
		-- Runs a read-only SQL query against the save: its rows, or why it couldn't.
		ask: function(sql: string, params?: {any}): {string: any}
		-- The save's tables and their columns, so an agent knows what it may ask before it asks.
		schema: function(): {string: any}
		-- The save's event log, oldest first, as it stands now: one entry per change the game committed, with its kind
		-- by name and the ids it names. Like a write-ahead log: what changed between two reads is the slice
		-- from the shorter one's end on, so an observation carries everything that happened since the last one.
		log: function(): {agent.Entry}
		-- What the frames stepped since the last call cost (`agent.perf`), for the act's observation; nil when the run
		-- can't time them.
		-- @optional
		perf: function(): agent.Perf
		-- Puts the mouse's `button` (kind "click") or a finger (kind "tap") down at x, y, or lifts it (`down` false),
		-- for an act's `click` and `tap`; nil when the run has no pointer.
		-- @optional
		point: function(kind: string, down: boolean, x: number, y: number, button: integer)
	end

	-- What one act's frames cost on the machine running the game: each a full frame (update, draw, present) timed on
	-- the real clock, so a run on slower hardware shows its frame times. Milliseconds, and kilobytes of memory.
	record Perf
		frames: integer
		mean_ms: number
		p50_ms: number
		p95_ms: number
		max_ms: number
		-- Frames over the 60 fps budget (1000 / 60 ms).
		over_budget: integer
		-- The update part alone (love.update), and how much of the slowest frame was update; the rest of a frame is
		-- draw and present (agent.split).
		-- @optional
		update_mean_ms: number
		-- @optional
		update_p95_ms: number
		-- @optional
		update_max_ms: number
		-- @optional
		worst_update_ms: number
		-- Lua's heap (collectgarbage("count")) and the process's resident memory (VmRSS, Linux only), after the frames.
		-- @optional
		lua_kb: number
		-- @optional
		rss_kb: integer
	end

	-- One committed change: its kind ("item_bought", "level_started"…), the game minute, and the ids it names.
	record Entry
		kind: string
		time: integer
		-- @optional
		actor: integer
		-- @optional
		target: integer
		-- @optional
		item: integer
		-- @optional
		amount: integer
	end

	record Options
		-- Most frames one act may step, so a stuck agent can't hold the game still forever.
		max_frames: integer
		-- Most acts one run may take, so a transcript always ends.
		max_acts: integer
	end

	record Session
		-- Observations taken, and acts applied (a run's cost).
		observed: integer
		acted: integer
		-- The run's opening message: why it was started (`purpose`), and the seed it should start from (`seed`).
		purpose: string
		seed: {string: any}
		options: Options
		-- How many log entries the last observation carried, so the next one starts after them.
		logged: integer
		told: {agent.Entry}
	end
end

-- A run that may take `max_acts` acts and step `max_frames` frames an act.
function agent.session(purpose: string, seed: {string: any}, options?: agent.Options): agent.Session
	return {
		observed = 0,
		acted = 0,
		purpose = purpose,
		seed = seed,
		-- the same defaults a run file gets (`chaperone.args`), so a spec's session matches a run from a file
		options = options or { max_frames = 60 * 60, max_acts = 20000 },
		logged = 0,
		told = {},
	}
end

agent.BUDGET_MS = 1000 / 60

-- The cost of the frames that took `ms` milliseconds each, against `budget_ms` a frame (agent.BUDGET_MS by default).
-- No frames is all zeros, so an act that stepped none still says so.
function agent.perf(ms: {number}, budget_ms?: number): agent.Perf
	local budget = budget_ms or agent.BUDGET_MS
	if #ms == 0 then
		return { frames = 0, mean_ms = 0, p50_ms = 0, p95_ms = 0, max_ms = 0, over_budget = 0 }
	end
	local sorted: {number} = {}
	local total: number = 0
	local over = 0
	for i, t in ipairs(ms) do
		sorted[i] = t
		total = total + t
		if t > budget then
			over = over + 1
		end
	end
	table.sort(sorted)
	return {
		frames = #ms,
		mean_ms = total / #ms,
		p50_ms = measure.rank(sorted, 50),
		p95_ms = measure.rank(sorted, 95),
		max_ms = sorted[#sorted],
		over_budget = over,
	}
end

-- `p` with the update part of the same frames: `updates[i]` is how much of frame `i` (`ms[i]`) was love.update, so the
-- slowest frame says whether it was update or draw. Frames left without an update time count as all draw.
function agent.split(p: agent.Perf, ms: {number}, updates: {number}): agent.Perf
	if #ms == 0 then
		return p
	end
	local u = agent.perf(updates)
	p.update_mean_ms, p.update_p95_ms, p.update_max_ms = u.mean_ms, u.p95_ms, u.max_ms
	local worst = 1
	for i, t in ipairs(ms) do
		if t > ms[worst] then
			worst = i
		end
	end
	p.worst_update_ms = updates[worst] or 0
	return p
end

-- The process's resident memory in kilobytes, from the text of Linux's /proc/self/status (its `VmRSS:` line), or nil
-- when there is no such line (the Mac has no /proc).
function agent.rss_kb(status?: string): integer
	local kb = status and status:match("VmRSS:%s*(%d+)%s*kB")
	return kb and math.floor(tonumber(kb)) or nil
end

-- The wall clock a run starts at, as os.time takes it: the seed's `date` ("YYYY-MM-DD") and `hour` (0 to 24, a
-- fraction being minutes) over `base`, the run's default start, or nil when the seed names neither. Set before the
-- game first loads, so the game began on that day and a reload is the same day, not a jump the game catches up.
-- Raises on a date or hour that isn't one.
function agent.start(seed: {string: any}, base: os.DateTable): os.DateTable
	local date, hour = seed.date, seed.hour
	if date == nil and hour == nil then
		return nil
	end
	local out: os.DateTable = { year = base.year, month = base.month, day = base.day, hour = base.hour, min = base.min }
	if date ~= nil then
		local y, m, d = tostring(date):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
		assert(y, ("date is YYYY-MM-DD, not %s"):format(tostring(date)))
		out.year, out.month, out.day = math.floor(tonumber(y)), math.floor(tonumber(m)), math.floor(tonumber(d))
		assert(out.month >= 1 and out.month <= 12 and out.day >= 1 and out.day <= 31, "no such date " .. tostring(date))
	end
	if hour ~= nil then
		local h = tonumber(hour)
		assert(type(hour) == "number" and h >= 0 and h < 24, ("hour is 0 to 24, not %s"):format(tostring(hour)))
		out.hour = math.floor(h)
		out.min = math.floor((h - out.hour) * 60 + 0.5)
	end
	out.sec = 0
	return out
end

-- Applies one `act` command: `held` action names stay down for the frames it steps, `pressed` ones go down for exactly
-- one frame (a tap), `released` ones come up, and `frames` steps the game (one when left out). A held action stays held
-- into the next act until something releases it, as a button held by a player does; one the act also releases is let
-- go after its frames, which is what an agent means by `held: ["down"], frames: 30, released: ["down"]` (releasing
-- first would walk too far). A run's `over` releases everything. Returns an error string when the command
-- is malformed, or nil.
local function act(game: agent.Game, command: wire.Command, options: agent.Options): string
	local given = command.frames
	local steps: integer = 1
	if given ~= nil then
		if type(given) ~= "number" then
			return "frames is a whole number of frames"
		end
		local n = given as number
		if n ~= math.floor(n) or n < 0 then
			return "frames is a whole number of frames"
		end
		steps = math.floor(n)
	end
	if steps > options.max_frames then
		return ("an act may step at most %d frames"):format(options.max_frames)
	end
	-- a list of action names, or a single one for a one-button act
	local function names(key: string): {string}
		local v = command[key]
		if v == nil then
			return {}
		end
		if type(v) == "string" then
			return { v as string }
		end
		if type(v) ~= "table" then
			error(("%s is a list of action names"):format(key), 0)
		end
		return v as {string}
	end
	local ok, held, pressed, released = pcall(function(): {string}, {string}, {string}
		return names("held"), names("pressed"), names("released")
	end)
	if not ok then
		return tostring(held)
	end
	-- `click` and `tap`: a point `{"x": 10, "y": 20}` (a click may name its `button`, 1 the left), or a list of them
	local pointed: {{string: any}} = {}
	for _, kind in ipairs({ "click", "tap" }) do
		local v = command[kind]
		if v ~= nil then
			if type(v) ~= "table" then
				return ("%s is a point {x, y} or a list of them"):format(kind)
			end
			local list = (v as {string: any}).x ~= nil and { v as {string: any} } or v as {{string: any}}
			for _, p in ipairs(list) do
				if type(p) ~= "table" then
					return ("%s is a point {x, y} or a list of them"):format(kind)
				end
				local button = p.button or 1
				if type(p.x) ~= "number"
					or type(p.y) ~= "number"
					or type(button) ~= "number"
					or (button as number) % 1 ~= 0 then
					return ("%s is a point {x, y} or a list of them"):format(kind)
				end
				pointed[#pointed + 1] = { kind = kind, x = p.x, y = p.y, button = button }
			end
		end
	end
	if #pointed > 0 and not game.point then
		return "this run has no pointer to click or tap with"
	end
	if game.knows then
		for _, list in ipairs({ held, pressed, released }) do
			for _, action in ipairs(list) do
				if not game.knows(action) then
					return ("nothing binds the action %q: nothing was pressed"):format(tostring(action))
				end
			end
		end
	end
	-- an action the act both holds and releases is a walk of exactly its frames: held for them, let go after. Every
	-- other release is a letting go now, before the frames step
	local holding: {string: boolean} = {}
	for _, h in ipairs(held) do
		holding[h] = true
	end
	local after: {string} = {}
	for _, action in ipairs(released) do
		if holding[action] then
			after[#after + 1] = action
		else
			game.released(action)
		end
	end
	for _, action in ipairs(held) do
		game.pressed(action)
	end
	-- the taps, in the order the act lists them: something the act also holds is already down, so not a new press
	local taps: {string} = {}
	for _, action in ipairs(pressed) do
		if not holding[action] then
			taps[#taps + 1] = action
		end
	end
	-- Each tap goes down for one frame and comes up, and the next waits a frame with it up, so `["down", "down",
	-- "right"]` is three presses and `["menu", "tab_next"]` reaches the next tab of the menu the first one opened:
	-- pressed on one frame, all but one would be lost. A tap is never held for the whole act either: a button read
	-- on release (a short press opens a map, say) would answer only on the next act. The taps' frames count towards
	-- the act's; an act asking for fewer still takes them.
	-- clicks and taps of the screen are taps too, after the actions', in the order the act lists them
	local presses: {{function(), function()}} = {}
	for _, action in ipairs(taps) do
		presses[#presses + 1] = {
			function()
				game.pressed(action)
			end,
			function()
				game.released(action)
			end,
		}
	end
	for _, p in ipairs(pointed) do
		local kind, x, y, button = p.kind as string, p.x as number, p.y as number, math.floor(p.button as number)
		presses[#presses + 1] = {
			function()
				game.point(kind, true, x, y, button)
			end,
			function()
				game.point(kind, false, x, y, button)
			end,
		}
	end
	for i, press in ipairs(presses) do
		if i > 1 then
			game.frames(1)
		end
		press[1]()
		game.frames(1)
		press[2]()
	end
	if #presses > 0 then
		steps = math.max(0, steps - (2 * #presses - 1))
	end
	game.frames(steps)
	for _, action in ipairs(after) do
		game.released(action)
	end
	return nil
end

-- The observation for `observe`: the state, what the run has cost so far, and everything the save's log gained since
-- the last observation (`changes`), which is how the agent sees what happened during the frames it stepped. Each entry
-- is also `told` in full once, so an entry's index is its `id`. An act's observation also carries what its frames
-- cost (`perf`), when the game can time them.
local function observe(session: agent.Session, game: agent.Game, acted?: boolean): {string: any}
	session.observed = session.observed + 1
	local written = game.log()
	local changes: {any} = {}
	for i = session.logged + 1, #written do
		local entry = written[i]
		session.told[#session.told + 1] = entry
		changes[#changes + 1] = {
			id = #session.told,
			kind = entry.kind,
			time = entry.time,
			actor = entry.actor,
			target = entry.target,
			item = entry.item,
			amount = entry.amount,
		}
	end
	session.logged = #written
	return {
		seen = session.observed,
		acted = session.acted,
		over = game.over(),
		state = game.see(),
		changes = json.array(changes),
		perf = acted and game.perf and game.perf() or nil,
	}
end

-- Plays until the host ends the conversation, the run takes too many acts or the game is over. `shoot` is how a
-- screenshot is taken and its path; nil when the run can't take them.
function agent.drive(session: agent.Session, game: agent.Game, w: wire.Wire, dt: number, shoot?: function(): string)
	wire.ready(w, { purpose = session.purpose, seed = session.seed, dt = dt })
	while true do
		local command = wire.command(w)
		if not command then
			return
		end
		local cmd = command.cmd
		if cmd == "schema" then
			wire.reply(w, { ok = true, type = "schema", schema = game.schema() })
		elseif cmd == "ask" then
			local asked = command.sql
			if type(asked) ~= "string" then
				wire.failed(w, 'ask takes { cmd = "ask", sql = "SELECT …" }')
				return
			end
			wire.reply(w, {
				ok = true,
				type = "answer",
				answer = game.ask(asked as string, command.params as {any}),
			})
		elseif cmd == "shoot" then
			if shoot then
				wire.reply(w, { ok = true, type = "shot", path = shoot() })
			else
				wire.failed(w, "this run can't take screenshots")
			end
		elseif cmd == "observe" then
			wire.observed(w, observe(session, game))
			if game.over() then
				return
			end
		elseif cmd == "act" then
			if session.acted >= session.options.max_acts then
				wire.failed(w, ("the run may act at most %d times"):format(session.options.max_acts))
				return
			end
			local problem = act(game, command, session.options)
			if problem then
				wire.failed(w, problem)
			else
				session.acted = session.acted + 1
				wire.observed(w, observe(session, game, true))
			end
			if game.over() then
				return
			end
		else
			wire.failed(w, "unknown command " .. tostring(cmd))
		end
	end
end

return agent
