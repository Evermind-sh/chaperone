-- The agent loop (chaperone.agent): what it does to a game with each command, and what an observation carries. A fake
-- game stands in for the scene, so the loop and the wire are checked together without a window.
local assert = require("luassert")
local agent = require("chaperone.agent")
local json = require("chaperone.json")
local wire = require("chaperone.wire")

-- What the loop did to a fake game, and a log it can be made to grow.
local record Fake
	game: agent.Game
	events: {string}
	log: {any}
end

local function fake(): Fake
	local f: Fake = { game = {} as agent.Game, events = {}, log = {} }
	f.game = {
		see = function(): {string: any}
			return { place = "cave" }
		end,
		pressed = function(action: string)
			f.events[#f.events + 1] = "press " .. action
		end,
		released = function(action: string)
			f.events[#f.events + 1] = "release " .. action
		end,
		frames = function(n: integer)
			f.events[#f.events + 1] = "frames " .. n
		end,
		over = function(): boolean
			return false
		end,
		log = function(): {agent.Entry}
			local out: {agent.Entry} = {}
			for i, entry in ipairs(f.log) do
				out[i] = entry as agent.Entry
			end
			return out
		end,
	}
	return f
end

-- A wire the test drives: it reads `commands` in turn, and keeps what the loop wrote.
local record Exchange
	wire: wire.Wire
	written: {string}
	at: integer
	commands: {string}
end

local function exchanging(commands: {string}): Exchange
	local x: Exchange = { wire = {} as wire.Wire, written = {}, at = 0, commands = commands }
	x.wire = wire.of(function(): string
		x.at = x.at + 1
		return x.commands[x.at]
	end, function(text: string)
		x.written[#x.written + 1] = text
	end)
	return x
end

local function at(x: Exchange, n: integer): {string: any}
	return json.decode(x.written[n]) as {string: any}
end

-- Plays `commands` through `f`'s game, with a session for `purpose`.
local function drive(f: Fake, commands: {string}, purpose?: string, options?: agent.Options): Exchange
	local x = exchanging(commands)
	agent.drive(agent.session(purpose or "test", { purpose = "fresh" }, options), f.game, x.wire, 1 / 60)
	return x
end

describe("e2e agent", function()
	describe("wire", function()
		it("reads one command a line and says nothing to a blank one", function()
			local x = exchanging({ "", '{"cmd":"observe"}', "  ", nil })
			assert.are.same({ cmd = "observe" }, wire.command(x.wire))
			assert.is_nil(wire.command(x.wire))
			assert.are.same({}, x.written)
		end)

		it("refuses a line that is not a command, and reads on", function()
			local x = exchanging({ "not json", "[1,2]", '{"cmd":"shoot"}', nil })
			assert.are.same({ cmd = "shoot" }, wire.command(x.wire))
			assert.are.same({ ok = false, error = "not a command" }, at(x, 1))
			assert.are.same({ ok = false, error = "not a command" }, at(x, 2))
		end)

		it("ends on end, and on a closed pipe", function()
			assert.is_nil(wire.command(exchanging({ '{"cmd":"end"}' }).wire))
		end)

		it("answers ready, an observation, a shot and a failure", function()
			local written: {string} = {}
			local w = wire.of(function(): string
				return nil
			end, function(text: string)
				written[#written + 1] = text
			end)
			wire.ready(w, { purpose = "tutorial", dt = 0.25 })
			wire.observed(w, { place = "settlement" })
			wire.failed(w, "nope")
			assert.are.same({ ok = true, type = "ready", purpose = "tutorial", dt = 0.25 }, json.decode(written[1]))
			assert.are.same(
				{ ok = true, type = "observation", observation = { place = "settlement" } },
				json.decode(written[2])
			)
			assert.are.same({ ok = false, error = "nope" }, json.decode(written[3]))
		end)
	end)

	describe("splitting frame times into update and draw", function()
		it("says how much of the frames, and of the slowest one, was update", function()
			local ms = { 10, 40, 12 }
			local p = agent.split(agent.perf(ms), ms, { 2, 30, 4 })
			assert.are.equal(12, p.update_mean_ms)
			assert.are.equal(30, p.update_max_ms)
			-- the 40 ms frame was 30 ms of update and 10 of draw
			assert.are.equal(30, p.worst_update_ms)
			assert.are.equal(40, p.max_ms)
		end)

		it("counts a frame with no update time as all draw, and leaves an empty act alone", function()
			local p = agent.split(agent.perf({ 5, 9 }), { 5, 9 }, { 1 })
			assert.are.equal(0, p.worst_update_ms)
			local none = agent.split(agent.perf({}), {}, {})
			assert.is_nil(none.update_mean_ms)
		end)
	end)

	describe("act", function()
		it("holds, taps and releases by action name, then steps", function()
			local f = fake()
			local x = drive(f, { '{"cmd":"act","held":["up"],"pressed":["act"],"frames":30}', nil })
			-- the tap is up after its first frame, and the other 29 step with only the hold down
			assert.are.same({ "press up", "press act", "frames 1", "release act", "frames 29" }, f.events)
			-- `act` answers with the observation it made: the first one, counting the act just taken
			local seen = at(x, 2).observation as {string: any}
			assert.are.equal(1, seen.acted)
			assert.are.equal(1, seen.seen)
			assert.are.same({ place = "cave" }, seen.state)
		end)

		it("takes one action as a string, and steps one frame when frames is left out", function()
			local f = fake()
			drive(f, { '{"cmd":"act","pressed":"act"}', nil })
			assert.are.same({ "press act", "frames 1", "release act", "frames 0" }, f.events)
		end)

		it("lets a tap go down on one frame and up on the next, even in an act of no frames", function()
			local f = fake()
			drive(f, { '{"cmd":"act","pressed":["a"],"frames":0}', '{"cmd":"act","frames":0}', nil })
			-- the tap steps the one frame it needs; an act with nothing pressed steps the none it asked for
			assert.are.same({ "press a", "frames 1", "release a", "frames 0", "frames 0" }, f.events)
		end)

		it("taps in the order listed, each down a frame and up a frame before the next", function()
			local f = fake()
			drive(f, { '{"cmd":"act","pressed":["down","down","right"],"frames":10}', nil })
			assert.are.same({
				"press down",
				"frames 1",
				"release down",
				"frames 1",
				"press down",
				"frames 1",
				"release down",
				"frames 1",
				"press right",
				"frames 1",
				"release right",
				-- five of the ten frames were the taps'
				"frames 5",
			}, f.events)
		end)

		it("does not press again a button that is already down", function()
			local f = fake()
			drive(f, { '{"cmd":"act","held":["up"],"pressed":["up"],"frames":2}', nil })
			assert.are.same({ "press up", "frames 2" }, f.events)
		end)

		it("releases what it was asked to, and a hold outlives one act", function()
			local f = fake()
			drive(f, {
				'{"cmd":"act","held":["up"],"frames":1}',
				'{"cmd":"act","released":["up"],"frames":1}',
				nil,
			})
			assert.are.same({ "press up", "frames 1", "release up", "frames 1" }, f.events)
		end)

		it("holds an action it also releases for the act's frames, and lets go after them", function()
			local f = fake()
			drive(f, { '{"cmd":"act","held":["down"],"frames":30,"released":["down","left"]}', nil })
			-- left is not held by this act, so it is let go first; down is a 30-frame walk
			assert.are.same({ "release left", "press down", "frames 30", "release down" }, f.events)
		end)

		it("refuses an act naming an action nothing binds, before any button moves", function()
			local f = fake()
			f.game.knows = function(action: string): boolean
				return action ~= '"up"'
			end
			local x = drive(f, { '{"cmd":"act","held":["left","\\"up\\""],"frames":5}', nil })
			assert.are.same({}, f.events)
			assert.are.equal('nothing binds the action "\\"up\\"": nothing was pressed', at(x, 2).error)
		end)

		it("refuses a malformed act without touching the game", function()
			local f = fake()
			local x = drive(f, {
				'{"cmd":"act","frames":-1}',
				'{"cmd":"act","frames":1.5}',
				'{"cmd":"act","frames":"many"}',
				'{"cmd":"act","held":42}',
				nil,
			})
			assert.are.same({}, f.events)
			assert.are.equal("frames is a whole number of frames", at(x, 2).error)
			assert.are.equal("frames is a whole number of frames", at(x, 3).error)
			assert.are.equal("frames is a whole number of frames", at(x, 4).error)
			assert.are.equal("held is a list of action names", at(x, 5).error)
		end)

		it("clicks and taps the screen after the act's taps, each for one frame", function()
			local f = fake()
			f.game.point = function(kind: string, down: boolean, x: number, y: number, button: integer)
				f.events[#f.events + 1] = ("%s %s %g %g %d"):format(kind, down and "down" or "up", x, y, button)
			end
			drive(f, {
				'{"cmd":"act","pressed":"a","click":{"x":10,"y":20},"tap":[{"x":1,"y":2}],"frames":10}',
				'{"cmd":"act","click":[{"x":5,"y":6,"button":2}],"frames":0}',
				nil,
			})
			assert.are.same({
				"press a",
				"frames 1",
				"release a",
				"frames 1",
				"click down 10 20 1",
				"frames 1",
				"click up 10 20 1",
				"frames 1",
				"tap down 1 2 1",
				"frames 1",
				"tap up 1 2 1",
				"frames 5",
				"click down 5 6 2",
				"frames 1",
				"click up 5 6 2",
				"frames 0",
			}, f.events)
		end)

		it("refuses a malformed click or tap, and one in a run with no pointer", function()
			local f = fake()
			local x = drive(f, {
				'{"cmd":"act","click":3}',
				'{"cmd":"act","tap":[{"x":1}]}',
				'{"cmd":"act","click":{"x":1,"y":2,"button":1.5}}',
				'{"cmd":"act","tap":[4]}',
				'{"cmd":"act","click":{"x":1,"y":2}}',
				nil,
			})
			assert.are.same({}, f.events)
			assert.are.equal("click is a point {x, y} or a list of them", at(x, 2).error)
			assert.are.equal("tap is a point {x, y} or a list of them", at(x, 3).error)
			assert.are.equal("click is a point {x, y} or a list of them", at(x, 4).error)
			assert.are.equal("tap is a point {x, y} or a list of them", at(x, 5).error)
			assert.are.equal("this run has no pointer to click or tap with", at(x, 6).error)
		end)

		it("steps no more frames in one act than the run allows", function()
			local f = fake()
			local x = drive(f, { '{"cmd":"act","frames":100}', nil }, "far", { max_frames = 10, max_acts = 5 })
			assert.are.same({}, f.events)
			assert.are.equal("an act may step at most 10 frames", at(x, 2).error)
		end)

		it("stops a run that acts more than it may", function()
			local f = fake()
			local x = drive(f, { '{"cmd":"act"}', '{"cmd":"act"}', nil }, "long", { max_frames = 60, max_acts = 1 })
			assert.are.same({ "frames 1" }, f.events)
			assert.are.equal("the run may act at most 1 times", at(x, 3).error)
		end)

		it("stops after the act that left the game over", function()
			local f = fake()
			local over = false
			f.game.over = function(): boolean
				return over
			end
			f.game.frames = function(_: integer)
				over = true
			end
			local x = drive(f, { '{"cmd":"act"}', nil }, "ending")
			-- the act's own answer comes first, then the run stops
			assert.is_true((at(x, 2).observation as {string: any}).over)
			assert.is_nil(x.written[3])
		end)

		it("says what it does not know", function()
			local x = drive(fake(), { '{"cmd":"dance"}', nil })
			assert.are.equal("unknown command dance", at(x, 2).error)
		end)
	end)

	describe("observe", function()
		it("opens with the run's purpose, its seed and its dt", function()
			local x = exchanging({ nil })
			agent.drive(agent.session("finish the level", { purpose = "seeded", coins = 9 }), fake().game, x.wire, 0.5)
			assert.are.same({
				ok = true,
				type = "ready",
				purpose = "finish the level",
				seed = { purpose = "seeded", coins = 9 },
				dt = 0.5,
			}, at(x, 1))
		end)

		it("counts what the run has seen and done", function()
			-- ready, then one observation per command after it
			local x = drive(fake(), { '{"cmd":"observe"}', '{"cmd":"act"}', '{"cmd":"observe"}', nil }, "count")
			local first = at(x, 2).observation as {string: any}
			assert.are.same({ 1, 0 }, { first.seen, first.acted })
			local after = at(x, 3).observation as {string: any}
			assert.are.same({ 2, 1 }, { after.seen, after.acted })
			local again = at(x, 4).observation as {string: any}
			assert.are.same({ 3, 1 }, { again.seen, again.acted })
		end)

		it("carries only what the log gained since the last observation", function()
			local f = fake()
			f.log[1] = { kind = "bought", time = 3, amount = 9 }
			-- the run's first observation carries the whole log, numbered
			local x = drive(f, { '{"cmd":"act"}', '{"cmd":"act"}', nil }, "wal")
			local changes = (at(x, 2).observation as {string: any}).changes as {{string: any}}
			assert.are.equal(1, #changes)
			assert.are.same({ id = 1, kind = "bought", time = 3, amount = 9 }, changes[1])
			-- nothing new since: the next carries none
			local none = (at(x, 3).observation as {string: any}).changes as {{string: any}}
			assert.are.equal(0, #none)
		end)

		it("numbers a change the act caused after the ones already told", function()
			local f = fake()
			f.log[1] = { kind = "bought", time = 3, amount = 9 }
			-- the game writes once, as the second act steps: what the observation after it must pick up
			local acts = 0
			f.game.frames = function(_: integer)
				acts = acts + 1
				if acts == 2 then
					f.log[2] = { kind = "opened", time = 4, item = 7 }
				end
			end
			local x = drive(f, { '{"cmd":"act"}', '{"cmd":"act","frames":2}', nil }, "wal")
			-- the first act wrote nothing, so its observation carries only what was there before it
			local first = (at(x, 2).observation as {string: any}).changes as {{string: any}}
			assert.are.equal(1, #first)
			assert.are.same({ id = 1, kind = "bought", time = 3, amount = 9 }, first[1])
			-- the second wrote one entry, numbered after the first: a run tells each entry once
			local second = (at(x, 3).observation as {string: any}).changes as {{string: any}}
			assert.are.equal(1, #second)
			assert.are.same({ id = 2, kind = "opened", time = 4, item = 7 }, second[1])
		end)

		it("says the run is over, and stops after that observation", function()
			local f = fake()
			f.game.over = function(): boolean
				return true
			end
			local x = drive(f, { '{"cmd":"observe"}', nil }, "done")
			assert.is_true((at(x, 2).observation as {string: any}).over)
			-- the run stops after it: the commands after it are never read
			assert.is_nil(x.written[3])
		end)
	end)

	describe("perf", function()
		it("sums up what each frame took against the 60 fps budget", function()
			-- twenty frames: 1 to 20 ms, so the mean is 10.5, the median 10, the 95th percentile 19, and 17 to 20 miss
			-- the 16.67 ms budget
			local ms: {number} = {}
			for i = 20, 1, -1 do
				ms[#ms + 1] = i
			end
			local p = agent.perf(ms)
			assert.are.equal(20, p.frames)
			assert.are.equal(10.5, p.mean_ms)
			assert.are.equal(10, p.p50_ms)
			assert.are.equal(19, p.p95_ms)
			assert.are.equal(20, p.max_ms)
			assert.are.equal(4, p.over_budget)
			-- the samples are the caller's, left in the order they came
			assert.are.equal(20, ms[1])
			-- another budget, and no frames at all
			assert.are.equal(10, agent.perf(ms, 10).over_budget)
			assert.are.same(
				{ frames = 0, mean_ms = 0, p50_ms = 0, p95_ms = 0, max_ms = 0, over_budget = 0 },
				agent.perf({})
			)
			-- one frame is its own every percentile
			local one = agent.perf({ 40 })
			assert.are.same({ 40, 40, 40, 1 }, { one.p50_ms, one.p95_ms, one.max_ms, one.over_budget })
		end)

		it("reads the resident memory Linux reports, and nothing where there is none", function()
			local status = "Name:\tlove\nVmPeak:\t  412000 kB\nVmRSS:\t   98304 kB\nThreads:\t9\n"
			assert.are.equal(98304, agent.rss_kb(status))
			assert.is_nil(agent.rss_kb("Name:\tlove\n"))
			assert.is_nil(agent.rss_kb(nil))
		end)

		it("rides on each act's observation, never a plain look's", function()
			local f = fake()
			local timed = 0
			f.game.perf = function(): agent.Perf
				timed = timed + 1
				return agent.perf({ 5, 25 })
			end
			local x = drive(f, { '{"cmd":"observe"}', '{"cmd":"act","frames":2}', nil })
			assert.is_nil((at(x, 2).observation as {string: any}).perf)
			local perf = (at(x, 3).observation as {string: any}).perf as {string: any}
			assert.are.same({ 2, 15, 1 }, { perf.frames, perf.mean_ms, perf.over_budget })
			assert.are.equal(1, timed)
			-- a game that can't time its frames leaves it out
			local y = drive(fake(), { '{"cmd":"act"}', nil })
			assert.is_nil((at(y, 2).observation as {string: any}).perf)
		end)
	end)

	describe("start", function()
		local BASE: os.DateTable = { year = 2026, month = 1, day = 8, hour = 10, min = 0 }

		it("starts the run's clock on the seed's day and hour", function()
			assert.are.same(
				{ year = 2026, month = 10, day = 31, hour = 18, min = 30, sec = 0 },
				agent.start({ date = "2026-10-31", hour = 18.5 }, BASE)
			)
			-- a date alone keeps the run's hour, an hour alone its day
			assert.are.same(
				{ year = 2026, month = 2, day = 14, hour = 10, min = 0, sec = 0 },
				agent.start({ date = "2026-02-14" }, BASE)
			)
			assert.are.same(
				{ year = 2026, month = 1, day = 8, hour = 0, min = 0, sec = 0 },
				agent.start({ hour = 0 }, BASE)
			)
			-- neither is the run's own start
			assert.is_nil(agent.start({ purpose = "fresh" }, BASE))
		end)

		it("refuses a date or an hour that isn't one", function()
			for _, bad in ipairs({
				{ date = "31/10/2026" },
				{ date = "2026-13-01" },
				{ date = "2026-10-00" },
				{ date = 20261031 },
				{ hour = 24 },
				{ hour = -1 },
				{ hour = "noon" },
			} as {{string: any}}) do
				assert.has_error(function()
					agent.start(bad, BASE)
				end)
			end
		end)
	end)

	describe("ask, shoot and schema", function()
		it("answers a read-only question without stepping the game", function()
			local f = fake()
			f.game.ask = function(sql: string, params: {any}): {string: any}
				return { ok = true, rows = { { name = "Ada" } }, columns = { "name" }, params = params, sql = sql }
			end
			local x = drive(f, { '{"cmd":"ask","sql":"SELECT name FROM creatures","params":[1]}', nil }, "ask")
			assert.are.same({}, f.events)
			assert.is_true(at(x, 2).ok)
			local answer = at(x, 2).answer as {string: any}
			assert.are.equal("SELECT name FROM creatures", answer.sql)
		end)

		it("refuses an ask with no statement", function()
			local f = fake()
			f.game.ask = function(): {string: any}
				return { ok = true }
			end
			local x = drive(f, { '{"cmd":"ask"}', nil }, "ask")
			assert.are.equal('ask takes { cmd = "ask", sql = "SELECT …" }', at(x, 2).error)
		end)

		it("takes a screenshot when the run can, and says so when it can't", function()
			local f = fake()
			local x = drive(f, { '{"cmd":"shoot"}', nil }, "shoot")
			assert.are.equal("this run can't take screenshots", at(x, 2).error)

			local y = exchanging({ '{"cmd":"shoot"}', nil })
			agent.drive(agent.session("shoot", { purpose = "fresh" }), f.game, y.wire, 1 / 60, function(): string
				return "/tmp/frame.png"
			end)
			assert.are.equal("/tmp/frame.png", at(y, 2).path)
		end)

		it("answers the save's schema", function()
			local f = fake()
			f.game.schema = function(): {string: any}
				return { version = 34, tables = { { name = "log" } } }
			end
			local x = drive(f, { '{"cmd":"schema"}', nil }, "schema")
			assert.are.same({ version = 34, tables = { { name = "log" } } }, at(x, 2).schema)
		end)
	end)
end)
