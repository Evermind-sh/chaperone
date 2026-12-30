-- The state an e2e run shares and the frame loop that drives it. The driver builds one `Host` per process; the pieces
-- of an e2e run (the virtual world over LÖVE, screenshots, timed runs, agent runs, the `t` object) each take it and
-- read and write the fields they own, so no piece reaches into another's locals. The frame loop is here because every
-- one of them steps frames: `frame` is the run's heartbeat, event pump, clock tick, update and draw, and `draw` puts
-- the game's frame on the screen canvas.
--
-- This module requires none of the pieces that use it: the order they load in is host first. LÖVE glue, covered by
-- the example game's e2e specs (examples/basic/e2e/).
local args = require("chaperone.args")
local type audio = require("chaperone.audio")
local clock = require("chaperone.clock")
local config = require("chaperone.config")
local events = require("chaperone.events")
local graphics = require("chaperone.graphics")
local input = require("chaperone.input")
local measure = require("chaperone.measure")
local type network = require("chaperone.network")
local pointer = require("chaperone.pointer")
local recorder = require("chaperone.recorder")

local record host
	record Quit
		status: any
		expected: boolean
	end

	record Host
		-- The run's options and project config.
		o: args.Options
		cfg: config.Config
		-- Looks up what the game exposed (e2e.expose).
		exposed: function(name: string): any
		-- Seconds of game time per frame, the seed `t:reload` applies by default and the default `t:poll` timeout.
		dt: number
		seed_value: integer
		timeout: number
		-- The virtual clocks.
		clock: clock.Clock
		-- The machine's own clock, for what is timed in real seconds (`t:measure`, `t:timed`, an agent
		-- run's frames: the game's is virtual) and the real os.date, which the virtual one formats through.
		real_time: function(): number
		real_date: function(format: string, time: number): any
		-- The virtual keyboard, gamepad and joystick (chaperone.virtual), set once it is installed.
		keyboard: input.Keyboard
		pad: input.Gamepad
		joystick: love.joystick.Joystick
		-- The virtual mouse and touchscreen (chaperone.pointer).
		mouse: pointer.Mouse
		touch: pointer.Touchscreen
		-- The screen canvas the game draws into and, when recording, the canvas its frames are scaled onto. Both are
		-- made in love.run, once the window exists.
		screen: love.graphics.Canvas
		record_canvas: love.graphics.Canvas
		-- What "the screen" is as a canvas setup: the screen canvas with its stencil (and depth) canvas.
		screen_target: love.graphics.CanvasSetup
		-- LÖVE's own setCanvas and getCanvas, which the game's are redirected around (chaperone.virtual).
		real_set_canvas: function(...: any)
		real_get_canvas: function(): love.graphics.Canvas
		-- And its present, which the game's is redirected around too.
		real_present: function()
		-- The graphics state after the last frame that drew without an error, and whether a frame since raised
		-- partway, leaving the state wherever it stopped (chaperone.graphics).
		kept: graphics.State
		dirty: boolean
		-- Set in love.run when the run records, with where its timeline's `stack` reads spec files from.
		rec: recorder.Recorder
		stack_roots: {string: string}
		-- A replayed frame's dt, else the run's.
		frame_dt: number
		-- The last frame's update alone, in real milliseconds, so an agent run can split a slow frame into update and
		-- draw.
		update_ms: number
		-- Whether the window was closed.
		closed: boolean
		-- The game's own event queue (love.event.push and quit), and LÖVE's pump and poll for SDL's.
		events: events.Queue
		real_pump: function()
		real_poll: function(): function(): string
		-- The game's own love.run, when it set one (chaperone.takeover reads it), and the step function its last call
		-- returned: each frame is then that step, on the virtual clock and events.
		game_run: function(): function(): function(): any
		step: function(): any
		-- Whether a frame of the game's own loop is running, so its present ends the frame on the screen canvas.
		stepping: boolean
		-- Set once the game quits (love.event.quit, the window closing, its loop returning): its exit status, and
		-- whether the test said it would (`t:expect_quit`, `t:quit`).
		quit: Quit
		-- The virtual love.audio and the blocked network, unless the config turns them off.
		mixer: audio.Mixer
		net: network.Network
		-- Whether the screen canvas holds the frame for the current game state. Drawing is assumed pure (it changes
		-- no game state), so with `--skip-draw` a frame nobody inspects is just stepped, and the screen is drawn the
		-- moment something reads it (a screenshot), capturing exactly what drawing every frame would have.
		drawn: boolean
		-- While `t:measure` runs, the game draws to the window as it does outside a spec.
		direct: boolean
		-- While `t:timed` runs: each stepped frame's times, and what the game says it drew after each.
		timing: {measure.Step}
		timing_at: number
		timing_probe: function(): string
		-- Whether the runner asked for heartbeats (CHAPERONE_HEARTBEAT), and the frames since the last one.
		beating: boolean
		since_beat: integer
	end
end

-- 2026-01-01 12:00 UTC: a fixed default start, so runs don't depend on the day they happen on.
local DEFAULT_CLOCK = 1767268800

-- Every HEARTBEAT frames, a line on stderr that tells the chaperone runner the spec is still advancing; the
-- runner asks for it with CHAPERONE_HEARTBEAT, strips it from the output, and kills a spec only when these stop coming.
-- Other drivers of the game (agent sessions, say) don't ask, so their logs stay clean.
local HEARTBEAT = 120

-- The host for a run with options `o` and project config `cfg`; `exposed` looks up what the game exposed. Built before
-- anything replaces LÖVE's timer, os.date or setCanvas, so it holds the real ones.
function host.new(o: args.Options, exposed: function(name: string): any, cfg: config.Config): host.Host
	local dt = cfg.dt or 1 / 60
	local real_date = os.date as function(string, number): any
	return {
		o = o,
		cfg = cfg,
		exposed = exposed,
		dt = dt,
		seed_value = o.seed or cfg.seed or 1,
		timeout = o.timeout or cfg.timeout or 5,
		clock = clock.new(o.clock or cfg.clock or DEFAULT_CLOCK),
		real_time = love.timer.getTime,
		real_date = real_date,
		real_set_canvas = love.graphics.setCanvas as function(...: any),
		real_get_canvas = (love.graphics.getCanvas as function(): love.graphics.Canvas),
		real_present = love.graphics.present,
		dirty = false,
		events = events.new(),
		real_pump = love.event.pump,
		real_poll = (love.event.poll as function(): function(): string),
		stepping = false,
		frame_dt = dt,
		update_ms = 0,
		closed = false,
		drawn = false,
		direct = false,
		beating = os.getenv("CHAPERONE_HEARTBEAT") == "1",
		since_beat = 0,
	}
end

-- Adds the screen canvas as the recorder's next frame, scaled onto the recording canvas.
function host.record_frame(h: host.Host)
	local screen, record_canvas = h.screen, h.record_canvas
	love.graphics.push("all")
	love.graphics.origin()
	h.real_set_canvas(record_canvas)
	love.graphics.clear(0, 0, 0, 1)
	love.graphics.setColor(1, 1, 1, 1)
	love.graphics.draw(screen, 0, 0, 0, record_canvas:getWidth() / screen:getWidth())
	h.real_set_canvas()
	love.graphics.pop()
	local img = record_canvas:newImageData()
	-- the UI this frame drew, on this frame's line (config.marks)
	local ui = h.cfg.marks and h.cfg.marks.take()
	if ui and #ui > 0 then
		h.rec:event("ui", { rects = ui })
	end
	h.rec:frame(img:getString(), h.clock.mono, h.clock.wall, recorder.stack(debug.getinfo, 3, h.stack_roots))
	img:release()
end

-- Makes the screen canvas the game draws into, the size of the window and with what the window has: a stencil, a
-- depth buffer when love.conf asked for one, and its multisampling. Called in love.run, once the window exists.
function host.make_screen(h: host.Host)
	local width, height, flags = love.window.getMode()
	local setup = graphics.screen(flags as graphics.WindowFlags, love.graphics.getCanvasFormats() as {string: boolean})
	local msaa = setup.msaa > 0 and setup.msaa or nil
	h.screen = love.graphics.newCanvas(width, height, { msaa = msaa })
	h.screen:setFilter("nearest", "nearest")
	local target: love.graphics.CanvasSetup = { (h.screen as love.graphics.RenderTargetSetup) }
	if setup.depthstencil then
		target.depthstencil = love.graphics.newCanvas(width, height, {
			format = setup.depthstencil as love.image.PixelFormat,
			msaa = msaa,
		}) as love.graphics.RenderTargetSetup
	end
	h.screen_target = target
end

-- After a frame raised partway through drawing or updating: unwinds the pushes it left and puts back the state the
-- last good frame ended with, drawing to the window again.
function host.recover(h: host.Host)
	if not h.dirty then
		return
	end
	h.dirty = false
	h.stepping = false
	local real_set_canvas = h.real_set_canvas
	graphics.recover(love.graphics as graphics.Functions, h.kept, function()
		real_set_canvas()
	end)
end

-- Draws the game into the screen canvas, and nothing else: no recording, no window. The graphics state it ends in is
-- kept for `recover`.
function host.render(h: host.Host)
	host.recover(h)
	love.graphics.origin()
	h.dirty = true
	h.real_set_canvas(h.screen_target)
	love.graphics.clear(love.graphics.getBackgroundColor())
	if love.draw then
		love.draw()
	end
	h.kept = graphics.capture(love.graphics as graphics.Functions)
	h.dirty = false
	h.real_set_canvas()
end

-- Shows the frame on the screen canvas: recorded when recording, copied to the window when headed, and presented.
local function show(h: host.Host)
	if h.rec then
		host.record_frame(h)
	end
	if h.o.headed then
		love.graphics.push("all")
		love.graphics.origin()
		love.graphics.setColor(1, 1, 1, 1)
		love.graphics.draw(h.screen)
		love.graphics.pop()
	end
	h.real_present()
	h.drawn = true
end

-- Draws the game into the screen canvas and presents it: also recorded when recording and copied to the window when
-- headed.
function host.draw(h: host.Host)
	if not love.graphics.isActive() then
		return
	end
	host.render(h)
	show(h)
end

-- The game's own loop presented its frame: it drew into the screen canvas (set before its step), so that frame is
-- kept and shown as `draw` shows one.
function host.presented(h: host.Host)
	h.kept = graphics.capture(love.graphics as graphics.Functions)
	h.real_set_canvas()
	show(h)
	h.real_set_canvas(h.screen_target)
end

-- Loads the game (again): love.load with `argv` as its arguments, or, when the game runs its own loop, that loop's
-- start, which calls love.load itself and hands back the step function each frame runs. A load is a new start, so
-- the game is no longer quit, its event queue is empty and its sounds are stopped.
function host.load(h: host.Host, argv: {string})
	h.quit = nil
	h.events:clear()
	-- and no sound from before it plays on
	if h.mixer then
		h.mixer:stop()
	end
	local game_run = h.game_run and h.game_run()
	if game_run then
		local game_load = love.load
		if game_load then
			love.load = function()
				game_load(argv, argv)
			end
		end
		local ok, step = pcall(game_run)
		love.load = game_load
		if not ok then
			error(step, 0)
		end
		h.step = step
	elseif love.load then
		love.load(argv, argv)
	end
end

-- What a frame stepped after the game quit says.
function host.quit_message(q: host.Quit): string
	if q.expected then
		return "the game has quit; t:reload() starts it again"
	end
	return ("the game quit (exit status %s) and the test didn't expect it: call t:expect_quit() after what quits it"):format(
		tostring(q.status)
	)
end

-- The game quit with exit `status` (0, or "restart"): no more frames until it loads again.
local function quits(h: host.Host, status: any)
	h.quit = { status = status, expected = false }
	if h.rec then
		h.rec:event("quit", { status = status })
	end
end

-- Hands the game's own events to it, as LÖVE's loop does: a quit to love.quit, which may abort it, and the rest to
-- love.handlers. Returns whether the game quit.
local function handle_events(h: host.Host): boolean
	local q = h.events
	local event = q:take()
	while event do
		local name = event[1] as string
		if name == "quit" then
			if not love.quit or not love.quit() then
				quits(h, event[2] == nil and 0 or event[2])
				return true
			end
		else
			local handler = ((love as {string: any}).handlers as {string: function(...: any)})[name]
			if handler then
				local unpack = (_G as {string: any}).unpack as function({any}, integer, integer): any...
				handler(unpack(event, 2, (event as {string: any}).n as integer))
			end
		end
		event = q:take()
	end
	return false
end

-- One frame of the game's own loop: its step, with the screen canvas set so what it draws lands there. Returns
-- whether the game quit (its step returned an exit status).
local function step_own_loop(h: host.Host): boolean
	h.dirty = true
	h.stepping = true
	h.real_set_canvas(h.screen_target)
	local status = h.step()
	h.stepping = false
	h.dirty = false
	h.real_set_canvas()
	if status ~= nil then
		quits(h, status)
		return true
	end
	return false
end

-- One frame of `dt` (default the run's), with the wall clock set to `wall` after it ticks when given.
function host.frame(h: host.Host, dt?: number, wall?: number)
	local real_time = h.real_time
	local since_beat = h.since_beat + 1
	if h.beating and since_beat >= HEARTBEAT then
		since_beat = 0
		io.stderr:write("\0e2e-alive\n")
	end
	h.since_beat = since_beat
	if h.quit then
		error(host.quit_message(h.quit), 0)
	end
	-- before anything else: LÖVE refuses to pump events while a canvas a raising frame left is still set
	host.recover(h)
	h.real_pump()
	for name in h.real_poll() do
		if name == "quit" then
			h.closed = true
		end
	end
	if h.closed then
		error("the window was closed", 0)
	end
	local frame_dt = dt or h.dt
	h.frame_dt = frame_dt
	local c = h.clock
	c:tick(frame_dt)
	if wall then
		c.wall = wall
	end
	local o = h.o
	local timing = h.timing
	if h.step then
		-- the game's loop handles its own events, updates and draws every frame
		h.drawn = false
		local before = real_time()
		if step_own_loop(h) then
			return
		end
		h.update_ms = (real_time() - before) * 1000
	else
		if handle_events(h) then
			return
		end
		if love.update then
			local before = real_time()
			-- a game may draw into its own canvases here, so a raise leaves the graphics state as dirty as one in
			-- love.draw
			h.dirty = true
			love.update(frame_dt)
			h.dirty = false
			h.update_ms = (real_time() - before) * 1000
		end
		h.drawn = false
		-- an agent run draws every frame, as real play does, so the time it reports for a frame is a whole one; so
		-- does a timed load, whose first draw is part of what it waits on
		if not o.skip_draw or o.agent or timing then
			host.draw(h)
		end
	end
	if timing then
		-- Input callbacks run before host.frame. Charge them to the frame they trigger.
		timing[#timing + 1] = {
			ms = (real_time() - h.timing_at) * 1000,
			update = h.update_ms,
			shown = h.timing_probe(),
		}
		h.timing_at = real_time()
	end
end

-- `n` frames.
function host.frames(h: host.Host, n: integer)
	for _ = 1, n do
		host.frame(h)
	end
end

-- One frame, for waiting on a condition: how many game seconds it took.
function host.wait(h: host.Host): number
	host.frame(h)
	return h.dt
end

return host
