-- A project's e2e setup, so the framework itself assumes nothing about the game: the app's `e2e/config.tl` returns
-- `e2e.config({...})` with project-wide lifecycle hooks, fixtures and run defaults. The driver loads it (`--config`,
-- default `e2e.config` when that module exists) and wraps every spec file in it:
--
--   setup → (game loads) → file before_all → [before_each → file before_each → test → file after_each →
--   after_each → fixture cleanups] … → file after_all → teardown
--
-- Every field is optional; command-line options override the run defaults.
local context = require("chaperone.context")
local type network = require("chaperone.network")
local runner = require("chaperone.runner")

local record config
	type Hook = runner.Hook<context.T>

	-- Builds a fixture's value for one test; the optional second result runs after the test, even when it failed.
	type Fixture = function(t: context.T): any, function()

	-- One UI element a frame drew, in canvas pixels: its kind, rectangle, text (for a line of text) and layer above the
	-- frame's first (absent on the first).
	record Mark
		k: string
		x: number
		y: number
		w: number
		h: number
		s: string
		l: integer
	end

	-- Where the game's UI drew each frame, kept by the game itself and read by recordings.
	-- The game's drawing code adds a rectangle per element while `on` is true, mapping it through `transform`; the
	-- driver turns it on while recording, sets `transform` to love.graphics.transformPoint and calls `take` once a
	-- frame. The module lives in the game, so nothing of chaperone ships with it.
	record Marks
		on: boolean
		transform: function(x: number, y: number): number, number
		take: function(): {Mark}
	end

	record Config
		-- Once per process, after the save folder is emptied and before the game first loads: seed files, databases,
		-- settings.
		-- @optional
		setup: Hook
		-- Once per process after every test.
		-- @optional
		teardown: Hook
		-- Around every test of every file (outside the file's own hooks).
		-- @optional
		before_each: Hook
		-- @optional
		after_each: Hook
		-- Values tests get with `t:use(name)`, built on first use in each test and cleaned up after it.
		-- @optional
		fixtures: {string: Fixture}
		-- The save identity for a worker, given the game's own (default: "<identity>-e2e-<place>-<worker>", the place
		-- a short hash of the run's output folder). Parallel workers, and runs from different checkouts, must get
		-- different ones.
		-- @optional
		identity: function(base: string, worker: integer): string
		-- Load the game (love.load) before the first test (default true). Turn off to load in setup or per test.
		-- @optional
		load: boolean
		-- Seconds of game time per frame (default 1/60).
		-- @optional
		dt: number
		-- Default `t:poll` and `t:wait_for` timeout in game seconds.
		-- @optional
		timeout: number
		-- Start of the wall clock: seconds since the epoch, or a date table read as UTC (chaperone.clock).
		-- @optional
		clock: number | os.DateTable
		-- @optional
		seed: integer
		-- The game's UI marks, written into each recorded frame's timeline and named by screenshot masks.
		-- @optional
		marks: Marks
		-- Keep goldens per system, in `<snapshots>/<platform>/<spec>/` (macos, linux, windows), for a game that
		-- draws differently on each; a missing one falls back to the shared golden.
		-- @optional
		platform_snapshots: boolean
		-- Replace love.audio with a silent one on the virtual clock that logs every sound (`t:sounds()`); default true.
		-- Turn off to hear the game.
		-- @optional
		audio: boolean
		-- The network's answers: routes from "[METHOD ]url" (or a prefix ending in "*") to a response, or a function of
		-- the request that returns one (chaperone.network). An e2e run blocks the network by default, so a request no
		-- route answers fails as an unreachable server's would; `false` leaves the real network to the game.
		-- @optional
		network: boolean | {string: network.Route}
	end
end

-- A short tag for `path` (six hex digits of its djb2 hash), so runs from different checkouts, each with its own output
-- folder, don't share a save folder.
function config.place(path: string): string
	local h = 5381
	for i = 1, #path do
		h = (h * 33 + path:byte(i)) % 16777216
	end
	return ("%06x"):format(h)
end

-- `out` as an absolute path, `cwd` the folder a relative one is under. A run started by hand with `--out dist/e2e/x`
-- would otherwise hash the same in every checkout, and two checkouts' runs would share one save folder.
function config.absolute(out: string, cwd: string): string
	-- "/x", or on Windows "C:/x" or "C:\\x"
	if out:sub(1, 1) == "/" or out:match("^%a:[/\\]") then
		return out
	end
	return (cwd:gsub("/+$", "")) .. "/" .. out:gsub("^%./", "")
end

-- The save identity for `worker` in a run writing to `out` (none: no place in it).
function config.identity(c: config.Config, base: string, worker: integer, out?: string): string
	if c.identity then
		return c.identity(base, worker)
	end
	return base .. "-e2e-" .. (out and config.place(out) .. "-" or "") .. worker
end

return config
