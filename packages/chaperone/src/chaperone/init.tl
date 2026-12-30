-- End-to-end tests for LÖVE games, in the style of Playwright. A spec file (`<app>/e2e/<name>_e2e.tl`) returns
-- `e2e.file(function(s) ... end)`; the chaperone runner (`chaperone run`) runs each file in its own LÖVE process (in
-- parallel, each with its own save folder) with `--e2e <module>`, and `attach` takes over love.run to step the real
-- game with a fixed dt, virtual clocks and virtual input.
--
-- local e2e = require("chaperone") return e2e.file(function(s: e2e.Suite) s:before_each(function(t: e2e.T) t:reset()
-- end) s:test("the player idles", function(t: e2e.T) t:poll(function(): integer return (t:get("idle") as
-- Idle).anim.position end):to_be(2) end) end) Types only at load: a release build of a game need keep just this module,
-- `args` and the recording modules (`capture`, `replay`, `takeover`, `files`), so the runner, the driver and the rest
-- load only when a spec file or an e2e run asks for them.
local type config = require("chaperone.config")
local type context = require("chaperone.context")
local type network = require("chaperone.network")
local type runner = require("chaperone.runner")

-- Aliased outside the record: tl 0.24 drops the type argument of a generic instance aliased inside one, and doesn't
-- treat an alias as the instance itself, so e2e.file converts once here instead of in every spec.
local type Suite = runner.Suite<context.T>
local type File = runner.File<context.T>

local record e2e
	type T = context.T
	type Suite = Suite
	type File = File
	type Hook = function(t: context.T)
	type Config = config.Config
end

local exposed: {string: any} = {}
local running = false
local replaying = false
local measuring = false

-- Registers a spec file's tests and hooks. `args` is the command line the game's first load gets (a spec of a
-- first launch may want a flag of the game's own), none by default.
function e2e.file(body: function(s: Suite), args?: {string}): File
	local run = require("chaperone.runner")
	return run.file(body as function(s: runner.Suite<context.T>), args) as File
end

-- Declares the project's config (the app's `e2e/config.tl` returns this): project-wide hooks, fixtures, defaults.
function e2e.config(c: config.Config): config.Config
	return c
end

-- Lets specs reach game state or setup helpers as `t:get(name)`. Harmless outside e2e runs.
function e2e.expose(name: string, value: any)
	exposed[name] = value
end

-- What `expose` registered under `name`.
function e2e.exposed(name: string): any
	return exposed[name]
end

-- Takes over love.run when the command line has `--e2e`. Otherwise, with CHAPERONE_RECORD=1 in the environment, records
-- the session's real play for replaying (chaperone.capture); a normal run is left alone. Call from main.lua before
-- anything else runs.
function e2e.attach(argv: {string})
	local args = require("chaperone.args")
	local opts = args.parse(argv)
	if opts then
		running = true
		replaying = opts.replay ~= nil
		measuring = opts.perf ~= nil
		require("chaperone.driver").install(opts, e2e.exposed)
	elseif os.getenv("CHAPERONE_RECORD") == "1" then
		require("chaperone.capture").install()
	end
end

-- Far outside every display: macOS leaves borderless windows where they are put.
local OFFSCREEN = -30000

-- Hides a headless e2e run's window: call from love.conf with `arg` and `t.window`. The window is made before
-- love.run, so minimising it there still showed a black window and could take focus; a borderless window this far
-- offscreen never appears. Does nothing for a normal or `--headed` run.
function e2e.window(argv: {string}, window: table)
	local args = require("chaperone.args")
	local opts = args.parse(argv)
	if opts and not opts.headed then
		local w = window as {string: any}
		w.borderless = true
		w.x = OFFSCREEN
		w.y = OFFSCREEN
	end
end

-- For a game with an HTTP client of its own (not LuaSocket's): in an e2e run, the answer to request `r` from the run's
-- routes (config.network, `t:route`), logged for `t:requests()`, or nil and an error, as chaperone answers LuaSocket.
-- Outside one, or when the config leaves the real network to the game, nil and "not blocked": the game then makes the
-- request itself.
function e2e.request(r: network.Request): network.Response, string
	-- set only once an e2e run blocks the network
	local net = (require("chaperone.network") as network).current
	if not net then
		return nil, "not blocked"
	end
	return net:request(r)
end

-- Whether this run is an e2e run (`attach` installed the driver), for games that set themselves up for specs.
function e2e.running(): boolean
	return running
end

-- Whether this e2e run measures frame time (`--perf`): the game then runs as a player's does where a spec's
-- determinism would cost frames the player never pays for (a save writer run in lockstep, say).
function e2e.measuring(): boolean
	return measuring
end

-- Whether this run is a spec's: an e2e run that isn't a replay. A game may take shortcuts for specs here (a fixed
-- level, no menus) that a replay must not, since the play it repeats went the normal way.
function e2e.scripted(): boolean
	return running and not replaying
end

return e2e
