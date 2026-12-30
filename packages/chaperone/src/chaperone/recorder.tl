-- Records each test of an e2e run (`--record <dir>`) for review: a video of every frame the test
-- drew, piped raw into ffmpeg, and a timeline beside it that ties each video frame to the spec code that was running
-- (the stack of `e2e/` frames, file and line) and to what happened on it (input, clock jumps, screenshots, the end).
--
-- Files, per spec file, under `<dir>/<spec slug>/`:
--   <nn>-<test slug>.mp4             H.264, the frames scaled up 2x with nearest filtering
--   <nn>-<test slug>.timeline.jsonl  one JSON object per video frame, then one for the end
--   index.json                       every recorded test: its title, result, files and frame count
--
-- With `frames` set (lossless takes for video editing), a test writes a PNG sequence instead of the MP4:
-- `<dir>/<spec slug>/<nn>-<test slug>/%05d.png`, numbered from 0 at the game's native size, in RGB, so an editor can
-- cut on exact frames. The timeline is the same, and its `f` is the still's number.
--
-- A timeline line is `{"f": frame, "t": video seconds, "mono": game seconds, "wall": wall clock, "stack": [...],
-- "events": [...]}`. `stack` (outermost first, `{"file": "e2e/x_e2e.lua", "line": n}`) is only written when it
-- changed since the last line, so a reader carries it forward. The last line is `{"end": true, "status": ..., ...}`.
-- Teal keeps line numbers when it compiles, so a `.lua` line is the `.tl` line.
--
-- The I/O is passed in (`Io`), so this runs headless; the driver hands it io.open, io.popen and debug.getinfo.
local report = require("chaperone.report")
local shell = require("chaperone.shell")
local snapshot = require("chaperone.snapshot")

local record recorder
	-- A file being written: what io.open and io.popen return.
	interface Sink
		write: function(self: Sink, s: string): Sink
		close: function(self: Sink): boolean, string, integer
	end

	record Io
		-- Opens a file for writing.
		open: function(path: string): Sink
		-- Starts a command whose stdin is written to.
		popen: function(command: string): Sink
		-- Creates a folder and its parents.
		mkdir: function(path: string)
	end

	record Where
		-- The chunk, e.g. "e2e/boss_waves_e2e.lua".
		file: string
		line: integer
	end

	record Options
		-- The recordings folder.
		dir: string
		-- The spec module, e.g. "e2e.boss_waves_e2e".
		spec: string
		-- The size of the frames handed to `frame` (the game's virtual screen).
		width: integer
		height: integer
		-- Frames per second (1 / dt).
		fps: number
		io: Io
		-- Write a PNG frame sequence instead of an MP4: `<nn>-<test slug>/%05d.png`, numbered from 0, at `width` x
		-- `height` in RGB (lossless, unscaled). For takes that a video editor cuts frame by frame.
		-- @optional
		frames: boolean
	end

	record Test
		index: integer
		path: {string}
		title: string
		-- Nil when the test drew no frames.
		-- @optional
		video: string
		-- The PNG sequence's folder, when the run records frames instead of the video.
		-- @optional
		stills: string
		timeline: string
		frames: integer
		-- @optional
		status: string
		-- @optional
		error: string
		-- @optional
		duration: number
	end

	record Recorder
		-- Starts recording a test.
		start: function(self: Recorder, path: {string}, title: string)
		-- Adds one drawn frame (`pixels`: width x height RGBA bytes) and the code that was running.
		frame: function(self: Recorder, pixels: string, mono: number, wall: number, stack: {Where})
		-- Notes something that happened; it goes on the next frame's line (or the end line).
		event: function(self: Recorder, kind: string, detail?: {string: any})
		-- Ends the current test and writes the index.
		finish: function(self: Recorder, status: string, err?: string, duration?: number)
		-- The tests recorded so far.
		tests: {Test}
	end
end

local type Where = recorder.Where
local type Test = recorder.Test

-- The ffmpeg command that reads raw RGBA frames on stdin and writes `out`. Frames are scaled up 2x by nearest
-- neighbour so every art pixel is a 2x2 block, which keeps 4:2:0 chroma (what every browser decodes) from bleeding
-- colours between art pixels. CRF 18 with a keyframe every 2 s is much smaller than CRF 12 every 0.5 s
-- at the same speed, and still seeks quickly.
function recorder.ffmpeg(out: string, width: integer, height: integer, fps: number): string
	return table.concat({
		"ffmpeg -hide_banner -loglevel error -y",
		("-f rawvideo -pix_fmt rgba -s %dx%d -r %s -i -"):format(width, height, tostring(fps)),
		"-vf scale=iw*2:ih*2:flags=neighbor",
		("-c:v libx264 -preset veryfast -crf 18 -tune animation -pix_fmt yuv420p -g %d -movflags +faststart"):format(
			math.max(1, math.floor(fps * 2))
		),
		shell.quote(out),
	}, " ")
end

-- The ffmpeg command that reads raw RGBA frames on stdin and writes a PNG per frame into `dir`, numbered from 0:
-- `00000.png`, `00001.png`, … at the frames' own size, lossless and unscaled. The image2
-- muxer's `%05d` is its sequence pattern, so a take of 100k frames still names one file an image.
function recorder.stills(dir: string, width: integer, height: integer, fps: number): string
	return table.concat({
		"ffmpeg -hide_banner -loglevel error -y",
		("-f rawvideo -pix_fmt rgba -s %dx%d -r %s -i -"):format(width, height, tostring(fps)),
		-- RGB, not RGBA: an editor's still has no alpha to carry, and it is a third less to write
		"-pix_fmt rgb24 -start_number 0",
		shell.quote(dir .. "/%05d.png"),
	}, " ")
end

-- The spec-side frames of the stack: chunks in the run's specs folder (specs, their helpers and the project config),
-- outermost first, each named from the folder down (`e2e/helpers.lua`). `roots` maps where a chunk's path starts, as
-- Lua names it, to how the file is shown: by default the `e2e/` folder inside the game (`recorder.roots`). `getinfo`
-- is debug.getinfo; `from` is the first level to look at.
function recorder.stack(
	getinfo: function(level: integer, what: string): debug.GetInfoTable,
	from: integer,
	roots?: {string: string}
): {Where}
	roots = roots or { ["e2e/"] = "e2e/" }
	local out: {Where} = {}
	local level = from
	while true do
		local info = getinfo(level, "Sl")
		if not info then
			break
		end
		local path = info.source and info.source:match("^@(.*)$")
		if path and info.currentline and info.currentline > 0 then
			for root, shown in pairs(roots) do
				if path:sub(1, #root) == root then
					table.insert(out, 1, { file = shown .. path:sub(#root + 1), line = math.floor(info.currentline) })
					break
				end
			end
		end
		level = level + 1
	end
	return out
end

-- The roots `stack` reads for spec module `spec` (`tests.player_e2e`): its folder inside the game (`tests/`), as LÖVE
-- names chunks it loads from there, and, when `found` (where Lua's loader finds the module, or nil) is outside the
-- game, that folder's own path.
function recorder.roots(spec: string, found?: string): {string: string}
	local folder = (spec:match("^([%w_]+)%.") or "e2e") .. "/"
	local roots: {string: string} = { [folder] = folder }
	local outside = found and found:match("^(.*/" .. folder:gsub("%W", "%%%0") .. ")")
	if outside then
		roots[outside] = folder
	end
	return roots
end

local function same(a: {Where}, b: {Where}): boolean
	if not a or #a ~= #b then
		return false
	end
	for i, w in ipairs(a) do
		if w.file ~= b[i].file or w.line ~= b[i].line then
			return false
		end
	end
	return true
end

-- A recorder for one spec file's run.
function recorder.new(o: recorder.Options): recorder.Recorder
	local folder = snapshot.slug(o.spec)
	local dir = o.dir .. "/" .. folder
	o.io.mkdir(dir)

	local r: recorder.Recorder = { tests = {} }
	local test: Test
	local video: recorder.Sink
	local timeline: recorder.Sink
	local last_stack: {Where}
	local events: {any} = {}
	local frame_bytes = o.width * o.height * 4

	local function write_index()
		local f = o.io.open(dir .. "/index.json")
		-- the game's native size for a frame sequence; the MP4's own size (2x) otherwise
		local width, height = o.width * 2, o.height * 2
		if o.frames then
			width, height = o.width, o.height
		end
		f:write(report.json({ spec = o.spec, fps = o.fps, width = width, height = height, tests = r.tests }))
		f:close()
	end

	function r:start(path: {string}, title: string)
		if test then
			self:finish("failed", "the test never finished")
		end
		local index = #self.tests + 1
		local name = ("%02d-%s"):format(index, snapshot.slug(title))
		test = {
			index = index,
			path = path,
			title = title,
			timeline = folder .. "/" .. name .. ".timeline.jsonl",
			frames = 0,
		}
		if o.frames then
			test.stills = folder .. "/" .. name
			o.io.mkdir(o.dir .. "/" .. test.stills)
			video = o.io.popen(recorder.stills(o.dir .. "/" .. test.stills, o.width, o.height, o.fps))
		else
			test.video = folder .. "/" .. name .. ".mp4"
			video = o.io.popen(recorder.ffmpeg(o.dir .. "/" .. test.video, o.width, o.height, o.fps))
		end
		self.tests[index] = test
		timeline = o.io.open(o.dir .. "/" .. test.timeline)
		last_stack = nil
		events = {}
		write_index()
	end

	function r:frame(pixels: string, mono: number, wall: number, stack: {Where})
		if not test then
			return
		end
		assert(#pixels == frame_bytes, ("a frame is %d bytes, got %d"):format(frame_bytes, #pixels))
		video:write(pixels)
		local line: {string: any} = { f = test.frames, t = test.frames / o.fps, mono = mono, wall = wall }
		if not same(last_stack, stack) then
			line.stack = stack
			last_stack = stack
		end
		if #events > 0 then
			line.events = events
			events = {}
		end
		timeline:write(report.json(line) .. "\n")
		test.frames = test.frames + 1
	end

	function r:event(kind: string, detail?: {string: any})
		if not test then
			return
		end
		local e: {string: any} = {}
		for k, v in pairs(detail or {}) do
			e[k] = v
		end
		e.kind = kind
		events[#events + 1] = e
	end

	function r:finish(status: string, err?: string, duration?: number)
		if not test then
			return
		end
		test.status, test.error, test.duration = status, err, duration
		local line: {string: any} = { ["end"] = true, f = test.frames, status = status, error = err }
		if #events > 0 then
			line.events = events
		end
		timeline:write(report.json(line) .. "\n")
		timeline:close()
		local ok, _, code = video:close()
		if test.frames == 0 then
			-- ffmpeg makes no video from no frames (a test failed by its before_all draws none), and no stills either
			test.video, test.stills = nil, nil
		elseif not ok then
			test.error = (err and err .. "\n" or "") .. ("ffmpeg failed (exit %s)"):format(tostring(code))
		end
		test, video, timeline, events = nil, nil, nil, {}
		write_index()
	end

	return r
end

return recorder
