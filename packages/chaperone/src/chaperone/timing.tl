-- Timed and measured runs for e2e specs: `t:timed` times the frames a body steps and sums them up
-- as a load, and `t:measure` runs real frames against the display and times them in parts. The arithmetic is
-- chaperone.measure; this is the LÖVE side that takes the times on the real clock. Covered by the example game's
-- e2e specs (examples/basic/e2e/).
local context = require("chaperone.context")
local files = require("chaperone.files")
local host = require("chaperone.host")
local measure = require("chaperone.measure")
local operations = require("chaperone.operations")
local profile = require("chaperone.profile")
local report = require("chaperone.report")
local snapshot = require("chaperone.snapshot")

local record timing
end

-- The parts of LuaJIT's sampling profiler (jit.profile) the probe uses.
local record JitProfile
	start: function(mode: string, cb: function(thread, integer, string))
	stop: function()
	dumpstack: function(th: thread, fmt: string, depth: integer): string
end

-- `CHAPERONE_PROFILE=<ms>`: LuaJIT's profiler and a run keeping the samples of updates slower than that, or nil
-- (chaperone.profile). The profiler samples every millisecond, interpreted code included.
local function profiler(): JitProfile, profile.Run
	local ms = profile.wanted(os.getenv("CHAPERONE_PROFILE"))
	if not ms then
		return nil, nil
	end
	-- by a name in a variable: Teal resolves a literal require at compile time, and LuaJIT's modules have no types
	local name = "jit.profile"
	local ok, jp = pcall(require, name) as (boolean, any)
	if not ok then
		print(
			("CHAPERONE_PROFILE=%s: no profile, %s did not load: %s"):format(
				os.getenv("CHAPERONE_PROFILE"),
				name,
				tostring(jp)
			)
		)
		return nil, nil
	end
	return jp as JitProfile, profile.new(ms)
end

-- The collector's step in KB when `setting` names one (the game paces its own collector), else nil.
local function collector_step(setting: string): number
	local kb = tonumber(setting)
	if kb and kb > 0 then
		return kb
	end
	return nil
end

-- `CHAPERONE_ALLOC=1` (best on a fast machine, as a line hook slows it): a run counting the bytes each source line
-- allocates in the update and in the draw, with the collector stopped around each so a count is what was made. Refused
-- with a paced collector (`CHAPERONE_GC_STEP`): the loop's step would free inside the counted frame.
local function allocations(): profile.Run, profile.Run
	if not profile.alloc_wanted(os.getenv("CHAPERONE_ALLOC"), collector_step(os.getenv("CHAPERONE_GC_STEP"))) then
		return nil, nil
	end
	return profile.new(0), profile.new(0)
end

-- An xpcall handler keeping where an error was raised: a string gets the traceback once (an error rethrown through
-- another xpcall keeps the first), anything else (an expectation's own object) goes through as it is.
local function traced(err: any): any
	if type(err) == "string" and not (err as string):find("\nstack traceback:", 1, true) then
		return debug.traceback(err as string, 2)
	end
	return err
end

-- Calls `fn` with a line hook that adds the bytes allocated since the last line to that line in `run`, the last line's
-- once `fn` returns. The collector is stopped for the whole measured run (`measured`), not around each call: a
-- "restart" in LuaJIT sets the threshold to the heap's size, so the next allocation would collect inside the frame
-- and the frame's sampled KB would read what was freed. Every update or draw it tracks is kept (profile.finish with a
-- time over the 0 threshold).
local function tracked(run: profile.Run, fn: function())
	local where: string
	local before = 0.0
	local function count()
		local kb = collectgarbage("count")
		if where and kb > before then
			profile.sample(run, where, math.floor((kb - before) * 1024 + 0.5))
		end
	end
	local hook, mask, every = debug.gethook() as (function(string, integer), string, integer)
	debug.sethook(function(_: string, line: integer)
		count()
		where = debug.getinfo(2, "S").short_src .. ":" .. tostring(line)
		before = collectgarbage("count")
	end, "l")
	local ok, err = xpcall(fn, traced) as (boolean, any)
	-- whatever hook was there before (none: an empty mask), put back whether or not `fn` failed
	debug.sethook(hook, mask or "", every)
	if not ok then
		error(err, 0)
	end
	count()
	profile.finish(run, 1)
end

-- Writes `text` as `<out>/<dir>/<spec>--<label>--<on|off>.txt` and prints it.
local function write_report(h: host.Host, dir: string, label: string, on: boolean, text: string)
	print(text)
	if h.o.out then
		files.mkdir(h.o.out .. "/" .. dir)
		files.write(
			("%s/%s/%s--%s--%s.txt"):format(
				h.o.out,
				dir,
				snapshot.slug(h.o.spec),
				snapshot.slug(label),
				on and "on" or "off"
			),
			text
		)
	end
end

-- One measured run of `n` frames after `warmup`, with vsync `on`: the game's own frame (`e2e.expose("frame", fn)`,
-- its loop's step) when it has one, else update, draw and present as LÖVE's default loop does. The game's
-- love.update, love.draw and the present are wrapped for the run to time each part on the real clock.
local function measured(
	h: host.Host,
	label: string,
	n: integer,
	warmup: integer,
	on: boolean,
	opts?: context.MeasureOptions
): measure.Result
	local offscreen = opts and opts.offscreen
	local real_now = h.real_time
	local c = h.clock
	local dt_step = h.dt
	local gfx = love.graphics as {string: any}
	-- refused before anything is changed (CHAPERONE_ALLOC with a paced collector), so a refusal leaves nothing to put
	-- back
	local alloc_update, alloc_draw = allocations()
	local was_vsync = love.window.getVSync()
	love.window.setVSync(on and 1 or 0)
	local update, draw_, present = love.update, love.draw, love.graphics.present
	local spent = { update = 0.0, draw = 0.0, present = 0.0, kb_update = 0.0, kb_draw = 0.0 }
	local stats = {} as {string: integer}
	local jp, prof = profiler()
	local sampling = false
	if jp then
		jp.start("i1", function(th: thread, samples: integer, _vm: string)
			if sampling then
				profile.sample(prof, jp.dumpstack(th, "pl;", -24), samples)
			end
		end)
	end
	if alloc_update then
		-- counted with nothing freed: the collector stays stopped until the run ends
		collectgarbage("stop")
	end
	love.update = function(dt: number)
		local t0, k0 = real_now(), collectgarbage("count")
		sampling = true
		if alloc_update then
			tracked(alloc_update, function()
				update(dt)
			end)
		else
			update(dt)
		end
		sampling = false
		local took = real_now() - t0
		spent.update = spent.update + took
		spent.kb_update = spent.kb_update + collectgarbage("count") - k0
		if prof then
			profile.finish(prof, took)
		end
	end
	love.draw = function()
		local t0, k0 = real_now(), collectgarbage("count")
		if alloc_draw then
			tracked(alloc_draw, draw_)
		else
			draw_()
		end
		spent.draw = spent.draw + real_now() - t0
		spent.kb_draw = spent.kb_draw + collectgarbage("count") - k0
	end
	local baked = offscreen and offscreen() or 0
	gfx.present = function()
		love.graphics.getStats(stats as {any: any})
		-- the frame's own draw calls, not what it painted into the game's canvases
		if offscreen then
			local now = offscreen()
			stats.drawcalls = (stats.drawcalls or 0) - (now - baked)
			baked = now
		end
		local t0 = real_now()
		present()
		spent.present = spent.present + real_now() - t0
	end
	h.direct = true
	local own_frame = h.exposed("frame") as function(dt: number)
	local run = measure.new()
	local watch = opts and opts.operations and operations.watch(opts.operations, real_now)
	local last = real_now()
	-- the last frame's length, present to present: the dt a game loop is handed, as LÖVE's own loop hands it
	local interval = dt_step
	-- the frames in an xpcall, so an error mid-run still puts back the hooks, the vsync and the collector, and fails
	-- with the traceback from where it was raised
	local ok, err = xpcall(function()
		for i = 1, warmup + n do
			if watch and i == warmup + 1 then
				watch.active = true
			end
			spent.update, spent.draw, spent.present, spent.kb_update, spent.kb_draw = 0, 0, 0, 0, 0
			local heap = collectgarbage("count")
			love.event.pump()
			for name in love.event.poll() do
				if name == "quit" then
					h.closed = true
				end
			end
			if h.closed then
				error("the window was closed", 0)
			end
			-- the game's clocks move a fixed dt a frame, as in every spec. Under --perf with vsync on, the game's own
			-- loop gets the last frame's real length, so a slow frame costs it what it would in real play. With vsync
			-- off it gets one step's worth, so every frame is one update and one draw: what a frame at 60 fps costs,
			-- not a frame that ran ten times faster than the display and skipped its update.
			c:tick(dt_step)
			local dt = dt_step
			if h.o.perf and on then
				dt = interval
			end
			if own_frame then
				own_frame(dt)
			else
				love.update(dt_step)
				love.graphics.origin()
				love.graphics.clear(love.graphics.getBackgroundColor())
				love.draw()
				love.graphics.present()
			end
			local now = real_now()
			if i > warmup then
				measure.add(run, {
					frame = now - last,
					update = spent.update,
					draw = spent.draw,
					present = spent.present,
					kb = collectgarbage("count") - heap,
					kb_update = spent.kb_update,
					kb_draw = spent.kb_draw,
					drawcalls = stats.drawcalls or 0,
					batched = stats.drawcallsbatched or 0,
					canvas_switches = stats.canvasswitches or 0,
					shader_switches = stats.shaderswitches or 0,
				})
			end
			interval = now - last
			last = now
		end
	end, traced) as (boolean, any)
	h.direct = false
	love.update, love.draw, gfx.present = update, draw_, present
	local costs = watch and operations.finish(watch)
	local vsync = on and "on" or "off"
	-- put the profiler, the collector, vsync and the drawn flag back whether the run finished or failed
	if jp then
		jp.stop()
	end
	if alloc_update then
		collectgarbage("restart")
	end
	love.window.setVSync(was_vsync)
	h.drawn = false
	if not ok then
		-- the traceback xpcall kept from where it failed
		error(err, 0)
	end
	if jp then
		write_report(h, "profile", label, on, profile.report(prof, ("%s, vsync %s"):format(label, vsync), 40))
	end
	if alloc_update then
		-- the "samples" of an allocation run are bytes
		local title = "%s, vsync %s, bytes allocated in the %s"
		write_report(
			h,
			"alloc",
			label .. "--update",
			on,
			profile.report(alloc_update, title:format(label, vsync, "update"), 30)
		)
		write_report(
			h,
			"alloc",
			label .. "--draw",
			on,
			profile.report(alloc_draw, title:format(label, vsync, "draw"), 30)
		)
	end
	local result = measure.result(run, label, on)
	result.operations = costs
	return result
end

-- `t:timed(label, probe, body)`: the frames `body` steps, each timed and drawn, summed up as a load.
function timing.timed(h: host.Host, label: string, probe: function(): string, body: function()): measure.Moment
	local o = h.o
	local before = probe()
	h.timing, h.timing_probe = {}, probe
	-- A cold sprite or a shader can stop a transition in the draw. Sample the entire step until its
	-- end-of-frame probe, including presentation, instead of just the simulation.
	local jp, prof = profiler()
	if jp then
		h.timing_probe = function(): string
			profile.finish(prof, h.real_time() - h.timing_at)
			return probe()
		end
		jp.start("i1", function(th: thread, samples: integer, _vm: string)
			profile.sample(prof, jp.dumpstack(th, "pl;", -24), samples)
		end)
	end
	h.timing_at = h.real_time()
	local ok, err = pcall(body) as (boolean, any)
	if jp then
		jp.stop()
	end
	local steps = h.timing
	h.timing, h.timing_probe, h.timing_at = nil, nil, nil
	if not ok then
		error(err, 0)
	end
	if jp then
		write_report(
			h,
			"profile",
			label,
			love.window.getVSync() ~= 0,
			profile.report(prof, label .. " (whole frames)", 40)
		)
	end
	local m = measure.moment(label, steps, before, collectgarbage("count"))
	print(measure.moment_line(m))
	if o.out then
		files.mkdir(o.out .. "/loads")
		files.write(
			("%s/loads/%s--%s.json"):format(o.out, snapshot.slug(o.spec), snapshot.slug(label)),
			report.json({ spec = o.spec, moment = m, probe = jp and "profile" or nil })
		)
	end
	return m
end

-- What a probe in the run adds to its frames, or nil: the profiler's stack dumps and the allocation hook run inside the
-- timed update, so a probed run's times and KB are inflated and the report does not judge them.
local function probe(): string
	if os.getenv("CHAPERONE_ALLOC") == "1" then
		return "alloc"
	elseif profile.wanted(os.getenv("CHAPERONE_PROFILE")) then
		return "profile"
	end
	return nil
end

-- `t:measure(label, opts)`: `--perf <seconds>` of real frames with vsync on and then off, or a short run with vsync off
-- without it.
function timing.measure(h: host.Host, label: string, opts?: context.MeasureOptions): {measure.Result}
	local o = h.o
	local warmup = opts and opts.warmup or 30
	local results: {measure.Result} = {}
	if o.perf then
		local n = math.floor(o.perf / h.dt + 0.5)
		results[1] = measured(h, label, n, warmup, true, opts)
		results[2] = measured(h, label, n, warmup, false, opts)
	else
		results[1] = measured(h, label, 15, math.min(warmup, 5), false, opts)
	end
	for _, r in ipairs(results) do
		print(measure.line(r))
	end
	if o.out then
		files.mkdir(o.out .. "/perf")
		files.write(("%s/perf/%s--%s.json"):format(o.out, snapshot.slug(o.spec), snapshot.slug(label)), report.json({
			spec = o.spec,
			label = label,
			results = results,
			probe = probe(),
			counters = opts and opts.counters and opts.counters(),
		}))
	end
	return results
end

return timing
