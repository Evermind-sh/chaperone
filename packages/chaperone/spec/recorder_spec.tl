local assert = require("luassert")
local recorder = require("chaperone.recorder")

local record Fake
	path: string
	written: {string}
	closed: boolean
	write: function(self: Fake, s: string): Fake
	close: function(self: Fake): boolean, string, integer
end

-- Files and commands kept in memory: `files[path]` and `commands[i]` hold what was written.
local function fake_io(exit_ok?: boolean): recorder.Io, {string: Fake}, {Fake}, {string}
	local files: {string: Fake} = {}
	local commands: {Fake} = {}
	local dirs: {string} = {}
	local function sink(path: string): Fake
		local f: Fake = { path = path, written = {}, closed = false }
		function f:write(s: string): Fake
			assert.is_false(self.closed)
			table.insert(self.written, s)
			return self
		end
		function f:close(): boolean, string, integer
			self.closed = true
			if exit_ok == false then
				return nil, "exit", 1
			end
			return true, "exit", 0
		end
		return f
	end
	local io_: recorder.Io = {
		open = function(path: string): recorder.Sink
			files[path] = sink(path)
			return files[path] as recorder.Sink
		end,
		popen = function(command: string): recorder.Sink
			local f = sink(command)
			table.insert(commands, f)
			return f as recorder.Sink
		end,
		mkdir = function(path: string)
			table.insert(dirs, path)
		end,
	}
	return io_, files, commands, dirs
end

local function lines(f: Fake): {string}
	local out: {string} = {}
	for l in table.concat(f.written):gmatch("[^\n]+") do
		table.insert(out, l)
	end
	return out
end

local PIXELS = ("\0"):rep(2 * 1 * 4)

local function new(io_: recorder.Io): recorder.Recorder
	return recorder.new({ dir = "/out", spec = "e2e.boss_waves_e2e", width = 2, height = 1, fps = 60, io = io_ })
end

-- A recorder writing frame sequences instead of the MP4.
local function stills(io_: recorder.Io): recorder.Recorder
	return recorder.new({
		dir = "/out",
		spec = "e2e.boss_waves_e2e",
		width = 2,
		height = 1,
		fps = 60,
		io = io_,
		frames = true,
	})
end

describe("e2e recorder", function()
	it("builds an ffmpeg command reading raw RGBA and quoting the output path", function()
		assert.are.equal(
			"ffmpeg -hide_banner -loglevel error -y -f rawvideo -pix_fmt rgba -s 320x240 -r 60 -i - "
				.. "-vf scale=iw*2:ih*2:flags=neighbor -c:v libx264 -preset veryfast -crf 18 -tune animation -pix_fmt yuv420p "
				.. "-g 120 -movflags +faststart '/a/it'\\''s.mp4'",
			recorder.ffmpeg("/a/it's.mp4", 320, 240, 60)
		)
	end)

	it("keeps only frames from the app's e2e folder, outermost first", function()
		local levels: {debug.GetInfoTable} = {
			{ source = "@shared/e2e/driver.lua", currentline = 10 },
			{ source = "@e2e/helpers.lua", currentline = 7 },
			{ source = "=[C]", currentline = -1 },
			{ source = "@e2e/boss_waves_e2e.lua", currentline = 200 },
			{ source = "@shared/e2e/runner.lua", currentline = 3 },
		}
		local stack = recorder.stack(function(level: integer, what: string): debug.GetInfoTable
			assert.are.equal("Sl", what)
			return levels[level - 1]
		end, 2)
		assert.are.same(
			{ { file = "e2e/boss_waves_e2e.lua", line = 200 }, { file = "e2e/helpers.lua", line = 7 } },
			stack
		)
	end)

	it("reads the run's own specs folder, inside the game or outside it", function()
		local levels: {debug.GetInfoTable} = {
			{ source = "@tests/helpers.lua", currentline = 7 },
			{ source = "@/work/specs/tests/menu_e2e.lua", currentline = 30 },
			{ source = "@e2e/other.lua", currentline = 4 },
			{ source = "=[C]", currentline = -1 },
		}
		local roots = recorder.roots("tests.menu_e2e", "/work/specs/tests/menu_e2e.lua")
		assert.are.same({ ["tests/"] = "tests/", ["/work/specs/tests/"] = "tests/" }, roots)
		local stack = recorder.stack(function(level: integer): debug.GetInfoTable
			return levels[level]
		end, 1, roots)
		assert.are.same({ { file = "tests/menu_e2e.lua", line = 30 }, { file = "tests/helpers.lua", line = 7 } }, stack)
		assert.are.same({ ["e2e/"] = "e2e/" }, recorder.roots("e2e.boot_e2e"))
		assert.are.same(
			{ ["e2e/"] = "e2e/", ["./g/e2e/"] = "e2e/" },
			recorder.roots("e2e.boot_e2e", "./g/e2e/boot_e2e.lua")
		)
		assert.are.same({ ["e2e/"] = "e2e/" }, recorder.roots("boot_e2e", "/elsewhere/boot_e2e.lua"))
	end)

	it("writes a video, a timeline and the index for each test", function()
		local io_, files, commands, dirs = fake_io()
		local r = new(io_)
		assert.are.same({ "/out/e2e.boss_waves_e2e" }, dirs)
		-- frames and events outside a test are dropped
		r:frame(PIXELS, 0, 0, {})
		r:event("key", { key = "x" })
		r:finish("passed")
		assert.are.equal(0, #commands)

		local here = { { file = "e2e/boss_waves_e2e.lua", line = 12 } }
		r:start({ "bosses" }, "A hero heals!")
		r:event("key", { key = "space" })
		r:frame(PIXELS, 0.5, 100, here)
		r:frame(PIXELS, 0.75, 101, { { file = "e2e/boss_waves_e2e.lua", line = 12 } })
		r:frame(PIXELS, 1, 102, { { file = "e2e/boss_waves_e2e.lua", line = 13 } })
		r:event("screenshot", { name = "healed" })
		r:finish("failed", "boom", 1.5)

		assert.are.equal(1, #commands)
		local mp4 = "'/out/e2e.boss_waves_e2e/01-a-hero-heals.mp4'"
		assert.are.equal(mp4, commands[1].path:sub(-#mp4))
		assert.are.equal(PIXELS:rep(3), table.concat(commands[1].written))
		assert.is_true(commands[1].closed)

		local timeline = files["/out/e2e.boss_waves_e2e/01-a-hero-heals.timeline.jsonl"]
		assert.is_true(timeline.closed)
		assert.are.same({
			'{"events":[{"key":"space","kind":"key"}],"f":0,"mono":0.5,"stack":[{"file":"e2e/boss_waves_e2e.lua","line":12}],'
				.. '"t":0,"wall":100}',
			'{"f":1,"mono":0.75,"t":0.016666666666666666,"wall":101}',
			'{"f":2,"mono":1,"stack":[{"file":"e2e/boss_waves_e2e.lua","line":13}],"t":0.033333333333333333,"wall":102}',
			'{"end":true,"error":"boom","events":[{"kind":"screenshot","name":"healed"}],"f":3,"status":"failed"}',
		}, lines(timeline))

		assert.are.same({
			'{"fps":60,"height":2,"spec":"e2e.boss_waves_e2e","tests":[{"duration":1.5,"error":"boom","frames":3,"index":1,'
				.. '"path":["bosses"],"status":"failed","timeline":"e2e.boss_waves_e2e/01-a-hero-heals.timeline.jsonl",'
				.. '"title":"A hero heals!","video":"e2e.boss_waves_e2e/01-a-hero-heals.mp4"}],"width":4}',
		}, lines(files["/out/e2e.boss_waves_e2e/index.json"]))
	end)

	it("numbers tests, ends an unfinished one and drops the video of a test with no frames", function()
		local io_, files = fake_io()
		local r = new(io_)
		r:start({}, "one")
		r:start({}, "two")
		r:finish("passed", nil, 0)
		assert.are.equal("failed", r.tests[1].status)
		assert.are.equal("the test never finished", r.tests[1].error)
		assert.is_nil(r.tests[1].video)
		assert.are.equal("02-two.timeline.jsonl", r.tests[2].timeline:match("[^/]+$"))
		assert.are.same(
			{ '{"end":true,"f":0,"status":"passed"}' },
			lines(files["/out/e2e.boss_waves_e2e/02-two.timeline.jsonl"])
		)
	end)

	it("rejects a frame of the wrong size and reports ffmpeg failing", function()
		local io_ = fake_io(false)
		local r = new(io_)
		r:start({}, "t")
		assert.has_error(function()
			r:frame("rgba", 0, 0, {})
		end)
		r:frame(PIXELS, 0, 0, {})
		r:finish("failed", "assertion")
		assert.are.equal("assertion\nffmpeg failed (exit 1)", r.tests[1].error)
		r:start({}, "u")
		r:frame(PIXELS, 0, 0, {})
		r:finish("passed")
		assert.are.equal("ffmpeg failed (exit 1)", r.tests[2].error)
	end)

	it("builds the image2 command for a frame sequence, at native size in RGB, numbered from 0", function()
		assert.are.equal(
			"ffmpeg -hide_banner -loglevel error -y -f rawvideo -pix_fmt rgba -s 320x240 -r 60 -i - "
				.. "-pix_fmt rgb24 -start_number 0 '/out/e2e.boss_waves_e2e/01-a'\\''s/%05d.png'",
			recorder.stills("/out/e2e.boss_waves_e2e/01-a's", 320, 240, 60)
		)
	end)

	it("writes a folder of stills per test, and the index at the game's native size", function()
		local io_, files, commands, dirs = fake_io()
		local r = stills(io_)
		-- the spec's folder
		assert.are.same({ "/out/e2e.boss_waves_e2e" }, dirs)
		r:start({}, "A hero")
		-- then the test's own stills folder
		assert.are.same({ "/out/e2e.boss_waves_e2e", "/out/e2e.boss_waves_e2e/01-a-hero" }, dirs)
		r:frame(PIXELS, 0, 0, {})
		r:frame(PIXELS, 0.5, 1, {})
		r:frame(PIXELS, 0.75, 2, {})
		r:finish("passed")
		-- the ffmpeg pipe holds the frames, not an MP4: the same raw bytes the video path writes
		assert.are.equal(1, #commands)
		assert.are.equal(PIXELS:rep(3), table.concat(commands[1].written))
		-- no video, a stills folder instead
		local test = r.tests[1]
		assert.is_nil(test.video)
		assert.are.equal("e2e.boss_waves_e2e/01-a-hero", test.stills)
		assert.are.equal(3, test.frames)
		assert.are.equal("e2e.boss_waves_e2e/01-a-hero.timeline.jsonl", test.timeline)
		-- the index reports the game's size, not the MP4's doubled one
		local index = files["/out/e2e.boss_waves_e2e/index.json"]
		assert.are.equal(1, #lines(index))
		local json = lines(index)[1]
		assert.is_not_nil(json:match('"height":1'))
		assert.is_not_nil(json:match('"width":2'))
		assert.is_not_nil(json:match('"stills":"e2e%.boss_waves_e2e/01%-a%-hero"'))
		assert.is_nil(json:match('"video"'))
	end)

	it("drops the stills folder of a test that drew no frames", function()
		local io_ = fake_io()
		local r = stills(io_)
		r:start({}, "none")
		r:finish("passed")
		assert.is_nil(r.tests[1].stills)
		assert.is_nil(r.tests[1].video)
	end)
end)
