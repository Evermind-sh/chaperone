-- The `t` every test and hook receives: it drives the running game (frames, time, input, saves, screenshots) and
-- reads its state. Declared here, apart from the driver, so spec files and the runner type against it without love.
local clock = require("chaperone.clock")
local expect = require("chaperone.expect")
local input = require("chaperone.input")
local type measure = require("chaperone.measure")
local type operations = require("chaperone.operations")
local snapshot = require("chaperone.snapshot")
local type agent = require("chaperone.agent")

local record context
	record Info
		-- Group titles, outermost first.
		path: {string}
		title: string
	end

	-- How `t:measure` runs.
	record MeasureOptions
		-- Frames to run before the measured ones, so a scene's first-frame loads are not counted (default 30).
		warmup: integer
		-- Numbers the scene reports about itself, read once the run ends and written into its perf JSON (`counters`).
		counters: function(): {string: number}
		-- Individual procedures to time on the real clock after warmup.
		operations: {string: operations.Target}
		-- The draw calls the game has made into its own canvases so far (a running total): one-off bakes, such as a
		-- sprite painted a few parts a frame, left out of each frame's count, which is the scene's own drawing.
		offscreen: function(): integer
	end

	record T
		-- The wall clock (os.time, os.date) and the monotonic one (love.timer.getTime).
		clock: clock.Clock
		keyboard: input.Keyboard
		gamepad: input.Gamepad
		-- The test running now (nil in before_all and after_all).
		info: Info
		-- This process's worker number; its save folder (and so its database) is its own.
		worker: integer
		-- Seconds of game time per frame.
		dt: number

		-- Checks `value` now.
		expect: function<V>(self: T, value: V): expect.Expectation<V>
		-- Re-reads `read()` every frame until the matcher passes or `timeout` game seconds (default: --timeout) pass.
		poll: function<V>(self: T, read: (function(): V), timeout?: number): expect.Expectation<V>
		-- Steps frames until `ready()` is true, failing after `timeout` game seconds.
		wait_for: function(self: T, ready: (function(): boolean), timeout?: number, description?: string)
		-- Steps `n` frames.
		frames: function(self: T, n: integer)
		-- Steps frames covering `seconds` of game time.
		advance: function(self: T, seconds: number)

		-- The project config's fixture `name` (config.fixtures), built once per test.
		use: function(self: T, name: string): any
		-- Shared by every hook and test in this process (one spec file), for handing state from before_all to tests.
		store: {string: any}

		-- What the game registered with `e2e.expose(name, value)`: state to read, or functions to call for setup.
		get: function(self: T, name: string): any

		-- Runs love.load again (the game must fully reset its state there), seeding love.math and math.random with
		-- `seed` (default: --seed or the config's) and passing `args` (default: none) as love.load's arguments.
		reload: function(self: T, seed?: integer, args?: {string})
		-- Empties the save folder (database included), then reloads: a fresh install.
		reset: function(self: T)
		-- Empties the save folder without reloading; nothing may have the database open (love.quit closes it).
		clear: function(self: T)
		-- One frame of `dt` seconds (not the run's dt), with the wall clock set to `wall` after it ticks when given:
		-- a replayed frame (chaperone.replay).
		step: function(self: T, dt: number, wall?: number)
		-- Tells the game the window gained or lost focus (love.focus).
		focus: function(self: T, focused: boolean)
		-- Writes a file into the save folder (seed data before a reload).
		write_save: function(self: T, path: string, contents: string)
		-- A file from the save folder, or nil.
		read_save: function(self: T, path: string): string
		-- The save folder's absolute path.
		save_dir: function(self: T): string

		-- Compares the screen with the golden `<name>.png` (or writes it with --update-snapshots).
		screenshot: function(self: T, name: string, opts?: snapshot.Options)

		-- The game an agent run plays, set up from `seed` as `--agent` sets it up: on its day
		-- and hour, a first boot, or a seeded game saved and reopened. Its presses go down on this test's
		-- virtual pad and its frames are timed, so a spec checks the run's own path without a host on stdin.
		agent: function(self: T, seed: {string: any}): agent.Game
		-- Names a moment for the recording: a `{"kind":"mark","name":...}` event on the next frame's timeline line, so
		-- a video editor can cut on it. A no-op when not recording.
		mark: function(self: T, name: string)

		-- Runs real frames of the staged scene against the display and times them in parts (chaperone.measure):
		-- `--perf <seconds>` of them with vsync on and then off, or a short run with vsync off
		-- without it. Writes perf/<spec>--<label>.json under --out and returns the results, vsync on first.
		measure: function(self: T, label: string, opts?: MeasureOptions): {measure.Result}
		-- Times every frame `body` steps on the real clock, each drawn even under --skip-draw, with what `probe` says
		-- the game drew after each ("loading" for a loading card), and sums them up as a load (chaperone.measure's
		-- Moment). Prints its line, and writes loads/<spec>--<label>.json under --out.
		timed: function(self: T, label: string, probe: function(): string, body: function()): measure.Moment
	end
end

return context
