local assert = require("luassert")
local cli = require("chaperone.cli")

-- A stand-in for `love`: records its arguments and environment, then writes the report the driver would, passing or
-- failing as the spec's name says (`fail_e2e` fails, `crash_e2e` writes nothing).
local FAKE_LOVE = [=[#!/bin/sh
printf '%s\n' "$@" > "$(dirname "$0")/args.$$"
printf '%s\n' "$LUA_PATH" "$CHAPERONE_HEARTBEAT" "$SDL_MAC_BACKGROUND_APP" > "$(dirname "$0")/env.$$"
out=""; module=""; shard=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="$2"; shift ;;
    --e2e) module="$2"; shift ;;
    --shard) shard=".s${2%%/*}"; shift ;;
  esac
  shift
done
echo "ran $module"
case "$module" in
  *crash_e2e) exit 9 ;;
  *fail_e2e) printf '{"summary":{"passed":0,"failed":1,"skipped":0},"tests":[{"title":"t","status":"failed"}]}' > "$out/$module$shard.json"; exit 1 ;;
  *scenario*|*_e2e) printf '{"summary":{"passed":1,"failed":0,"skipped":0},"tests":[{"title":"t","status":"passed"}]}' > "$out/$module$shard.json" ;;
esac
exit 0
]=]

local function read(path: string): string
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local text = f:read("*a")
	f:close()
	return text
end

local function write(path: string, text: string)
	local f = io.open(path, "wb")
	assert.is_not_nil(f)
	f:write(text)
	f:close()
end

local function is_dir(path: string): boolean
	local p = io.popen(("test -d '%s' && echo yes"):format(path))
	local answer = p:read("*a")
	p:close()
	return answer == "yes\n"
end

describe("the chaperone runner", function()
	local dir, printed: string, {string}
	local sys: cli.System
	local vars: {string: string}

	-- Every argument list the fake love was started with, joined by spaces.
	local function calls(prefix?: string): {string}
		local out: {string} = {}
		local p = io.popen(("ls %s/bin | grep '^%s'"):format(dir, prefix or "args"))
		for name in p:lines() do
			out[#out + 1] = (read(dir .. "/bin/" .. name):gsub("\n$", ""):gsub("\n", " "))
		end
		p:close()
		table.sort(out)
		return out
	end

	local function run(...: string): integer
		local argv = { ... }
		table.insert(argv, "--love")
		table.insert(argv, dir .. "/bin/love")
		return cli.main(argv, sys)
	end

	before_each(function()
		dir = os.tmpname()
		os.remove(dir)
		os.execute(("mkdir -p '%s/game/e2e' '%s/bin'"):format(dir, dir))
		write(dir .. "/game/main.lua", "")
		write(dir .. "/bin/love", FAKE_LOVE)
		os.execute(("chmod +x '%s/bin/love'"):format(dir))
		printed = {}
		sys = cli.system()
		sys.print = function(text: string)
			printed[#printed + 1] = text
		end
		vars = {}
		local real = sys.getenv
		sys.getenv = function(name: string): string
			if name == "PWD" then
				return dir
			elseif name:match("^CHAPERONE_") then
				-- only what a test sets, whatever the shell running the specs has
				return vars[name]
			end
			return real(name)
		end
		sys.home = "/rocks/share/lua/5.1/chaperone/init.lua"
	end)

	after_each(function()
		os.execute(("rm -rf '%s'"):format(dir))
	end)

	it("prints its usage and version", function()
		assert.are.equal(0, cli.main({ "help" }, sys))
		assert.matches("Usage: chaperone", printed[1])
		assert.are.equal(0, cli.main({ "version" }, sys))
		assert.are.equal("chaperone scm", printed[2])
		assert.are.equal(2, cli.main({ "run", "--nope" }, sys))
		assert.matches('unknown option "%-%-nope"', printed[3])
	end)

	it("reads chaperone.config.lua, which the command line and the environment override", function()
		write(dir .. "/game/e2e/a_e2e.lua", "")
		write(dir .. "/game/e2e/b_e2e.lua", "")
		write(dir .. "/chaperone.config.lua", 'return { game = "game", only = { "a_e2e" }, seed = 3, workers = 1 }')
		assert.are.equal(0, run("run"))
		assert.matches("e2e.a_e2e .*%-%-seed 3$", calls()[1])
		assert.are.equal(1, #calls())
		vars.CHAPERONE_SEED = "4"
		assert.are.equal(0, run("run", "b_e2e", "--seed", "9"))
		assert.matches("e2e.b_e2e .*%-%-seed 4$", calls()[2])
		-- another file, or none
		vars.CHAPERONE_SEED = nil
		write(dir .. "/ci.lua", 'return { game = "game", seed = 5, workers = 1 }')
		os.execute(("rm -f '%s'/bin/args.*"):format(dir))
		assert.are.equal(0, run("run", "--config-file", "ci.lua"))
		assert.matches("%-%-seed 5$", calls()[1])
		assert.are.equal(2, run("run", "--no-config-file"))
		assert.matches("has no main.lua", printed[#printed])
		write(dir .. "/chaperone.config.lua", "return { game = 1 }")
		assert.are.equal(2, run("run"))
		assert.are.equal(
			"chaperone: "
				.. dir
				.. "/chaperone.config.lua: game takes a string, not 1\n`chaperone help` lists the options.",
			printed[#printed]
		)
	end)

	it("runs every spec, one process each, and merges their reports", function()
		write(dir .. "/game/e2e/a_e2e.lua", "")
		write(dir .. "/game/e2e/b_e2e.lua", "")
		assert.are.equal(0, run("run", "--game", "game", "--workers", "1"))
		assert.are.same({
			dir
				.. "/game --e2e e2e.a_e2e --worker 1 --out "
				.. dir
				.. "/.chaperone --snapshots "
				.. dir
				.. "/game/e2e/__snapshots__/a_e2e",
			dir
				.. "/game --e2e e2e.b_e2e --worker 1 --out "
				.. dir
				.. "/.chaperone --snapshots "
				.. dir
				.. "/game/e2e/__snapshots__/b_e2e",
		}, calls())
		assert.are.same({
			"/rocks/share/lua/5.1/?.lua;/rocks/share/lua/5.1/?/init.lua;"
				.. dir
				.. "/game/?.lua;"
				.. dir
				.. "/game/?/init.lua;; 1 1",
		}, { calls("env")[1] })
		assert.matches("── a_e2e .*ran e2e.a_e2e", printed[1])
		assert.are.equal("chaperone: 2 passed, 0 failed, 0 skipped (.chaperone/report.json)", printed[3])
		assert.matches('"ok":true', read(dir .. "/.chaperone/report.json"))
		assert.matches('"a_e2e":{"seconds"', read(dir .. "/.chaperone/timing.json"))
	end)

	it("fails when a spec fails or crashes, and passes the driver its options", function()
		write(dir .. "/game/e2e/fail_e2e.lua", "")
		write(dir .. "/game/e2e/crash_e2e.lua", "")
		write(dir .. "/game/e2e/config.lua", "")
		assert.are.equal(
			1,
			run(
				"run",
				"--game",
				"game",
				"--grep",
				"x",
				"--update-snapshots",
				"--save-screenshots",
				"--headed",
				"--seed",
				"3",
				"--clock",
				"100",
				"--timeout",
				"2",
				"--skip-draw",
				"--out",
				"/tmp/../" .. dir .. "/out"
			)
		)
		local all = table.concat(calls(), "\n")
		for _, flag in ipairs({
			"--grep x",
			"--update-snapshots",
			"--save-screenshots",
			"--headed",
			"--config e2e.config",
			"--seed 3",
			"--clock 100",
			"--timeout 2",
		}) do
			assert.matches((flag:gsub("%-", "%%-")), all)
		end
		-- headed runs draw every frame
		assert.is_nil((all:find("--skip-draw", 1, true)))
		assert.matches("1 failed, 0 skipped, 1 crashed", printed[#printed])
	end)

	it("records, skips draws when headless, and shards long files by the last run's timing", function()
		write(dir .. "/game/e2e/long_e2e.lua", "")
		os.execute(("mkdir -p '%s/.chaperone/record/old'"):format(dir))
		write(dir .. "/.chaperone/timing.json", '{"long_e2e":{"seconds":60,"tests":8}}')
		assert.are.equal(0, run("run", "--game", "game", "--skip-draw", "--workers", "2"))
		local all = calls()
		assert.are.equal(2, #all)
		assert.matches("%-%-skip%-draw %-%-shard 1/2", all[1])
		assert.matches("%-%-shard 2/2", all[2])
		-- an unrecorded run keeps the last recordings
		assert.is_true(is_dir(dir .. "/.chaperone/record/old"))

		os.execute(("rm -f '%s'/bin/args.*"):format(dir))
		assert.are.equal(0, run("run", "--game", "game", "--record", "--record-frames"))
		all = calls()
		assert.are.equal(1, #all)
		assert.matches("%-%-record " .. dir:gsub("%p", "%%%0") .. "/%.chaperone/record %-%-record%-frames$", all[1])
		assert.is_false(is_dir(dir .. "/.chaperone/record/old"))
	end)

	it("turns sharding off, and shares timing across checkouts through a timing file", function()
		write(dir .. "/game/e2e/long_e2e.lua", "")
		local shared = dir .. "/cache/game/timing.json"
		os.execute(("mkdir -p '%s/cache/game'"):format(dir))
		write(shared, '{"long_e2e":{"seconds":60,"tests":8},"other_e2e":{"seconds":5,"tests":1}}')
		-- a fresh checkout has no timing of its own: the shared file's schedules it
		assert.are.equal(0, run("run", "--game", "game", "--workers", "2", "--timing", "cache/game/timing.json"))
		assert.are.equal(2, #calls())
		-- and both are written: the shared one keeps what other checkouts measured
		assert.matches('"long_e2e":{"seconds":[%d.]+,"tests":2}', read(shared))
		assert.matches('"other_e2e":{"seconds":5,"tests":1}', read(shared))
		assert.matches('"long_e2e":{"seconds":[%d.]+,"tests":2}', read(dir .. "/.chaperone/timing.json"))

		-- the checkout's own timing wins once it has one
		write(dir .. "/.chaperone/timing.json", '{"long_e2e":{"seconds":1,"tests":8}}')
		os.execute(("rm -f '%s'/bin/args.*"):format(dir))
		write(shared, '{"long_e2e":{"seconds":60,"tests":8}}')
		vars.CHAPERONE_TIMING = shared
		assert.are.equal(0, run("run", "--game", "game", "--workers", "2"))
		assert.are.equal(1, #calls())

		-- --no-shard keeps a long file in one process
		vars.CHAPERONE_TIMING = nil
		write(dir .. "/.chaperone/timing.json", '{"long_e2e":{"seconds":60,"tests":8}}')
		os.execute(("rm -f '%s'/bin/args.*"):format(dir))
		assert.are.equal(0, run("run", "--game", "game", "--workers", "2", "--no-shard"))
		assert.are.equal(1, #calls())
		assert.is_nil((calls()[1]:find("--shard", 1, true)))

		-- a half-written shared file is no timing, and one that can't be written is said
		os.execute(("rm -rf '%s/.chaperone'"):format(dir))
		write(shared, '{"long_e2e":')
		assert.are.equal(0, run("run", "--game", "game", "--timing", shared))
		assert.matches('"long_e2e"', read(shared))
		assert.are.equal(0, run("run", "--game", "game", "--timing", dir .. "/cache"))
		assert.are.equal("chaperone: cannot write the timing file " .. dir .. "/cache", printed[#printed - 1])
	end)

	it("runs one spec file from outside the specs folder, with the specs folder on the Lua path", function()
		write(dir .. "/game/e2e/a_e2e.lua", "")
		os.execute(("mkdir -p '%s/.review/night/build'"):format(dir))
		write(dir .. "/.review/night/build/scenario.lua", "")
		local file = dir .. "/.review/night/build/scenario.lua"
		assert.are.equal(
			0,
			run(
				"run",
				"--game",
				"game",
				"--file",
				".review/night/build/scenario.lua",
				"--module",
				"e2e.scenarios.night"
			)
		)
		assert.are.same({
			dir
				.. "/game --e2e e2e.scenarios.night --worker 1 --out "
				.. dir
				.. "/.chaperone --snapshots "
				.. dir
				.. "/game/e2e/__snapshots__/scenarios.night --file "
				.. file,
		}, calls())
		assert.matches("^── scenarios.night ", printed[1])
		assert.matches("1 passed", printed[#printed])
		assert.matches('"scenarios.night":', read(dir .. "/.chaperone/timing.json"))
		-- named after the file without --module, and by its whole name outside the specs package
		os.execute(("rm -f '%s'/bin/args.*"):format(dir))
		assert.are.equal(0, run("run", "--game", "game", "--file", file))
		assert.matches("%-%-e2e e2e%.scenario .*/__snapshots__/scenario %-%-file", calls()[1])
		os.execute(("rm -f '%s'/bin/args.*"):format(dir))
		assert.are.equal(0, run("run", "--game", "game", "--file", file, "--module", "review.scenario"))
		assert.matches("%-%-e2e review%.scenario .*/__snapshots__/review%.scenario %-%-file", calls()[1])
		assert.are.equal(2, run("run", "--game", "game", "--file", "nowhere.lua"))
		assert.are.equal("chaperone: no spec file at " .. dir .. "/nowhere.lua", printed[#printed])
	end)

	it("says what is wrong with the folders and the names", function()
		assert.are.equal(2, run("run", "--game", "nowhere"))
		assert.matches("nowhere has no main.lua", printed[1])
		assert.are.equal(2, run("run", "--game", "game", "--specs", "game/e2e-specs"))
		assert.matches("must be a Lua module name", printed[2])
		assert.are.equal(2, run("run", "--game", "game"))
		assert.matches("has no %*_e2e.lua specs", printed[3])
		write(dir .. "/game/e2e/a_e2e.lua", "")
		assert.are.equal(2, run("run", "--game", "game", "b"))
		assert.matches("no spec named b in", printed[4])
	end)

	it("replays a recording and plays an agent run in the foreground", function()
		write(dir .. "/play.replay", "")
		assert.are.equal(0, run("replay", "--game", "game", "--record", "--seed", "5", "play.replay"))
		assert.are.same({
			dir
				.. "/game --e2e e2e.replay --worker 1 --out "
				.. dir
				.. "/.chaperone/replay/play --seed 5 --replay "
				.. dir
				.. "/play.replay --record "
				.. dir
				.. "/.chaperone/replay/play/record",
		}, calls())
		assert.are.same({
			"/rocks/share/lua/5.1/?.lua;/rocks/share/lua/5.1/?/init.lua;"
				.. dir
				.. "/game/?.lua;"
				.. dir
				.. "/game/?/init.lua;;  1",
		}, calls("env"))
		-- the config comes from the specs folder, wherever it is, as for a run
		os.execute(("mkdir -p '%s/game/tests'"):format(dir))
		write(dir .. "/game/tests/config.lua", "")
		write(dir .. "/run.json", "{}")
		os.execute(("rm -f '%s'/bin/args.*"):format(dir))
		assert.are.equal(0, run("agent", "--game", "game", "--specs", "game/tests", "run.json"))
		assert.matches("%-%-e2e tests%.agent .* %-%-config tests%.config", calls()[1])
		assert.are.equal(2, run("agent", "--game", "game", "missing.json"))
		assert.matches("no file at", printed[1])
		assert.are.equal(2, run("agent", "--game", "nowhere", "play.replay"))
	end)

	it("runs from the game's own folder, and pins love to arm64 under Rosetta", function()
		write(dir .. "/main.lua", "")
		os.execute(("mkdir -p '%s/e2e'"):format(dir))
		write(dir .. "/e2e/a_e2e.lua", "")
		sys.translated = function(): boolean
			return true
		end
		-- arch can't start the fake love, so the run crashes, which is enough to see what it started
		assert.are.equal(1, cli.main({ "run", "--game", ".", "--love", "/no/love" }, sys))
		assert.matches("── a_e2e", printed[1])
	end)

	it("searches a path for a module, as package.searchpath does", function()
		os.execute(("mkdir -p '%s/lib/a/b'"):format(dir))
		write(dir .. "/lib/a/b/init.lua", "")
		local path = dir .. "/none/?.lua;" .. dir .. "/lib/?.lua;" .. dir .. "/lib/?/init.lua"
		assert.are.equal(dir .. "/lib/a/b/init.lua", cli.search("a.b", path))
		assert.is_nil(cli.search("a.c", path))
	end)

	it("finds chaperone wherever it was installed", function()
		assert.are.equal("/r/?.lua;/r/?/init.lua;/s/?.lua;/s/?/init.lua;;", cli.lua_path("/r/chaperone/init.lua", "/s"))
		assert.are.equal("/r/?.lua;/r/?/init.lua;/s/?.lua;/s/?/init.lua;;", cli.lua_path("/r/chaperone.lua", "/s"))
		assert.are.equal("/s/?.lua;/s/?/init.lua;;", cli.lua_path(nil, "/s"))
		assert.are.equal("/s/?.lua;/s/?/init.lua;;", cli.lua_path("/elsewhere.lua", "/s"))
		local real = cli.system()
		assert.is_true(real.now() > 0)
		real.sleep(0)
		assert.is_false(real.windows)
		assert.is_true(real.is_absolute("/x"))
		assert.is_false(real.is_absolute("x"))
		assert.is_string(real.cwd())
		assert.are.equal("boolean", type(real.translated()))
		assert.are.equal("love", real.find_love("love"))
		local cores, avg = real.machine()
		assert.is_true(cores >= 1)
		assert.is_true(avg >= 0)
		real.mkdir(dir .. "/x/y")
		write(dir .. "/x/y/f", "")
		write(dir .. "/x/keep", "")
		real.empty(dir .. "/x", "keep")
		assert.are.same({ "keep" }, real.list(dir .. "/x"))
		real.empty(dir .. "/x")
		assert.are.same({}, real.list(dir .. "/x"))
		real.remove(dir .. "/x")
		assert.is_false(real.exists(dir .. "/x"))
		assert.are.equal(3, real.run({ A = "1" }, { "sh", "-c", 'test "$A" = 1 && exit 3' }))
	end)

	it("runs on Windows through kernel32", function()
		local fake = {
			api = function(): any
				return {
					cwd = function(): string
						return "C:\\work"
					end,
					attributes = function(): any
						return nil
					end,
				}
			end,
		}
		package.loaded["chaperone.cli.kernel32"] = fake
		local win = cli.system(true)
		package.loaded["chaperone.cli.kernel32"] = nil
		assert.is_true(win.windows)
		assert.are.equal("C:/work", win.cwd())
		local said: {string} = {}
		win.print = function(text: string)
			said[#said + 1] = text
		end
		assert.are.equal(2, cli.main({ "replay", "--game", "sub\\game", "x.replay" }, win))
		assert.matches("C:/work/sub/game has no main.lua", said[1])
	end)
end)
