local assert = require("luassert")
local options = require("chaperone.cli.options")

local function env(vars: {string: string}): function(string): string
	return function(name: string): string
		return vars[name]
	end
end

describe("chaperone's command line", function()
	it("defaults every folder from the game's", function()
		local o = options.parse({ "run" }, env({}))
		assert.are.equal("run", o.command)
		assert.are.same({ ".", "./e2e", "./e2e/__snapshots__", ".chaperone" }, { o.game, o.specs, o.snapshots, o.out })
		assert.are.equal("love", o.love)
		assert.are.same({ 600, 7200 }, { o.stall, o.wall })
		o = options.parse({ "run", "--game", "dist/game/" }, env({ CHAPERONE_LOVE = "/opt/love" }))
		assert.are.same({ "dist/game", "dist/game/e2e" }, { o.game, o.specs })
		assert.are.equal("/opt/love", o.love)
	end)

	it("reads every option and the spec names", function()
		local o = options.parse({
			"run",
			"boot",
			"--specs",
			"build/e2e",
			"--snapshots",
			"e2e/__snapshots__",
			"--out",
			"out",
			"--grep",
			"x",
			"--update-snapshots",
			"--save-screenshots",
			"--headed",
			"--workers",
			"3",
			"--record",
			"--record-frames",
			"--skip-draw",
			"--config",
			"e2e.config",
			"--seed",
			"4",
			"--clock",
			"1.5",
			"--timeout",
			"9",
			"--love",
			"love11",
			"--stall",
			"60",
			"--wall",
			"120",
			"shop",
		}, env({}))
		assert.are.same({ "boot", "shop" }, o.files)
		assert.are.same({ "build/e2e", "e2e/__snapshots__", "out", "x" }, { o.specs, o.snapshots, o.out, o.grep })
		assert.is_true(o.update_snapshots and o.save_screenshots and o.headed and o.record and o.record_frames)
		assert.is_true(o.skip_draw)
		assert.are.same({ 3, "e2e.config", 4, 1.5, 9 }, { o.workers, o.config, o.seed, o.clock, o.timeout })
		assert.are.same({ "love11", 60, 120 }, { o.love, o.stall, o.wall })
	end)

	it("knows help and version, and shows help with no command", function()
		for _, a in ipairs({ "help", "--help", "-h" }) do
			assert.are.equal("help", options.parse({ a }, env({})).command)
		end
		assert.are.equal("version", options.parse({ "--version" }, env({})).command)
		assert.are.equal("help", options.parse({}, env({})).command)
	end)

	it("refuses what it can't read", function()
		local cases: {{string}: string} = {
			[{ "go" }] = 'unknown command "go"',
			[{ "run", "--fast" }] = 'unknown option "--fast"',
			[{ "run", "--grep" }] = "--grep needs a value",
			[{ "run", "--workers", "two" }] = '--workers takes a number, not "two"',
			[{ "run", "--workers", "1.5" }] = '--workers takes a number, not "1.5"',
			[{ "run", "--workers", "0" }] = "--workers takes 1 or more",
			[{ "run", "--record-frames" }] = "--record-frames needs --record",
			[{ "replay" }] = "replay takes one file",
			[{ "agent", "a.json", "b.json" }] = "agent takes one file",
			[{ "replay", "a.rec", "--file", "s.lua" }] = "--file is for run",
			[{ "run", "boot", "--file", "s.lua" }] = "--file runs one file: leave out the spec names",
			[{ "run", "--module", "e2e.s" }] = "--module needs --file",
		}
		for argv, why in pairs(cases) do
			local o, err = options.parse(argv, env({}))
			assert.is_nil(o)
			assert.are.equal(why, err)
		end
	end)

	it("runs one spec file from anywhere, as a module it names", function()
		local o = options.parse({ "run", "--file", "/tmp/s.lua", "--module", "e2e.scenarios.s" }, env({}))
		assert.are.same({ "/tmp/s.lua", "e2e.scenarios.s" }, { o.file, o.module })
		assert.are.same({}, o.files)
		o = options.parse({ "run" }, env({ CHAPERONE_FILE = "s.lua" }))
		assert.are.same({ "s.lua" }, { o.file, o.module })
	end)

	it("shards unless turned off, and takes a shared timing file", function()
		local o = options.parse({ "run" }, env({}))
		assert.is_true(o.shard)
		assert.is_nil(o.timing)
		o = options.parse({ "run", "--no-shard", "--timing", "/cache/game.json" }, env({}))
		assert.is_false(o.shard)
		assert.are.equal("/cache/game.json", o.timing)
		o = options.parse({ "run" }, env({ CHAPERONE_SHARD = "0", CHAPERONE_TIMING = "t.json" }))
		assert.are.same({ false, "t.json" }, { o.shard, o.timing })
		assert.is_true(options.parse({ "run", "--no-shard" }, env({ CHAPERONE_SHARD = "1" })).shard)
		assert.matches("%-%-no%-shard", options.USAGE)
	end)

	it("lists every option with its config key and environment variable", function()
		for _, o in ipairs(options.OPTIONS) do
			assert.is_not_nil((options.USAGE:find(o.env, 1, true)))
			if not o.no_file then
				assert.is_not_nil((options.USAGE:find(o.key .. ", " .. o.env, 1, true)))
			end
		end
		assert.matches("then the command line, then the environment", options.USAGE)
	end)
end)

describe("chaperone's options from a config file and the environment", function()
	-- A reader that hands back `values` as the file at "/repo/chaperone.config.lua", and remembers what it was asked.
	local asked: {string}
	local function file(values: {string: any}): options.Load
		asked = {}
		return function(path: string): {string: any}, string, string
			asked[#asked + 1] = path or "search"
			return values, "/repo/chaperone.config.lua", nil
		end
	end

	it("reads the file, then the command line, then the environment, each over the one before", function()
		local values: {string: any} = {
			game = "game",
			grep = "file",
			workers = 2,
			headed = true,
			seed = 1,
			only = { "menu" },
			config = "e2e.config",
		}
		local o = options.parse({ "run" }, env({}), file(values))
		assert.are.same({ "search" }, asked)
		assert.are.equal("/repo/chaperone.config.lua", o.config_file)
		assert.are.same({ "/repo/game", "/repo/game/e2e", "file", 2, true, 1 }, {
			o.game,
			o.specs,
			o.grep,
			o.workers,
			o.headed,
			o.seed,
		})
		assert.are.same({ "menu" }, o.files)
		assert.are.equal("e2e.config", o.config)

		o = options.parse({ "run", "shop", "--grep", "cli", "--workers", "3" }, env({}), file(values))
		assert.are.same({ "shop" }, o.files)
		assert.are.same({ "cli", 3, true }, { o.grep, o.workers, o.headed })

		o = options.parse({ "run", "shop", "--grep", "cli", "--workers", "3" }, env({
			CHAPERONE_GREP = "env",
			CHAPERONE_WORKERS = "4",
			CHAPERONE_HEADED = "0",
			CHAPERONE_ONLY = "boot, online loop",
			CHAPERONE_SEED = "5",
		}), file(values))
		assert.are.same({ "env", 4, false, 5 }, { o.grep, o.workers, o.headed, o.seed })
		assert.are.same({ "boot", "online", "loop" }, o.files)
	end)

	it("reads booleans from the environment as 1, 0, true or false", function()
		for raw, want in pairs({ ["1"] = true, ["true"] = true, ["0"] = false, ["false"] = false }) do
			local o = options.parse({ "run", "--headed" }, env({ CHAPERONE_HEADED = raw }))
			assert.are.equal(want, o.headed)
		end
	end)

	it("keeps CHAPERONE_RECORD for real play: the run's videos are CHAPERONE_RECORD_TESTS", function()
		assert.is_false(options.parse({ "run" }, env({ CHAPERONE_RECORD = "1" })).record)
		local o = options.parse({ "run" }, env({ CHAPERONE_RECORD_TESTS = "1", CHAPERONE_RECORD_FRAMES = "true" }))
		assert.is_true(o.record and o.record_frames)
	end)

	it("takes the file's relative paths from its folder, and leaves absolute paths and commands alone", function()
		local o = options.parse(
			{ "run" },
			env({}),
			file({ game = ".", specs = "./build/e2e", snapshots = "/goldens", out = "C:/out", love = "love11" })
		)
		assert.are.same({ "/repo", "/repo/build/e2e", "/goldens", "C:/out", "love11" }, {
			o.game,
			o.specs,
			o.snapshots,
			o.out,
			o.love,
		})
		assert.are.equal("/repo/bin/love", options.parse({ "run" }, env({}), file({ love = "bin/love" })).love)
		assert.are.equal("\\\\host\\love", options.parse({ "run" }, env({}), file({ love = "\\\\host\\love" })).love)
	end)

	it("reads the file named on the command line or in the environment, or none", function()
		local read = file({})
		options.parse({ "run", "--config-file", "ci.lua" }, env({}), read)
		options.parse({ "run", "--config-file", "ci.lua" }, env({ CHAPERONE_CONFIG_FILE = "env.lua" }), read)
		options.parse({ "run", "--no-config-file" }, env({}), read)
		options.parse({ "run" }, env({ CHAPERONE_NO_CONFIG_FILE = "1" }), read)
		options.parse({ "help" }, env({}), read)
		options.parse({ "version" }, env({}), read)
		assert.are.same({ "ci.lua", "env.lua" }, asked)
		local o = options.parse({ "run" }, env({}), function(): {string: any}, string, string
			return nil, nil, nil
		end)
		assert.is_nil(o.config_file)
		local none, why = options.parse({ "run" }, env({}), function(): {string: any}, string, string
			return nil, nil, "no config file at /x"
		end)
		assert.is_nil(none)
		assert.are.equal("no config file at /x", why)
	end)

	it(
		"reads the agent and custom agents: a table in the file, JSON on the command line and in the environment",
		function()
			local custom = { command = { "cmd", "acp" }, args = { "--x" }, env = { A = "1" }, name = "Cmd", cwd = "/w" }
			local o = options.parse(
				{ "agent", "run.json" },
				env({}),
				file({ agent = "cmd", agents = { cmd = custom }, agents_file = "agents.json" })
			)
			assert.are.same({ "cmd", { cmd = custom }, "/repo/agents.json" }, { o.agent, o.agents, o.agents_file })
			o = options.parse(
				{ "agent", "run.json", "--agent", "claude-acp", "--agents", '{"mine": {"command": "mine"}}' },
				env({
					CHAPERONE_AGENTS_FILE = "a.json",
				})
			)
			assert.are.same(
				{ "claude-acp", { mine = { command = "mine" } }, "a.json" },
				{ o.agent, o.agents, o.agents_file }
			)
			o = options.parse({ "agent", "run.json" }, env({
				CHAPERONE_AGENT = "pnpm exec claude-agent-acp",
				CHAPERONE_AGENTS = '{"d": {"distribution": {"npx": {"package": "x"}}}}',
			}))
			assert.are.equal("pnpm exec claude-agent-acp", o.agent)
			assert.are.same({ npx = { package = "x" } }, o.agents.d.distribution)
		end
	)

	it("says what is wrong with a custom agent", function()
		local F = "/repo/chaperone.config.lua: agents"
		local shape = "a table of custom agents, { id = { command = ... } }"
		local cases: {{string: any}: string} = {
			[{ agents = "cmd" }] = F .. ' takes ' .. shape .. ', not "cmd"',
			[{ agents = { "cmd" } }] = F .. " takes " .. shape .. ", not a table",
			[{ agents = { a = "cmd" } }] = F .. " takes " .. shape .. ", not a table",
			[{ agents = { a = {} } }] = F .. ': the agent "a" needs a command, a string or a list of strings',
			[{ agents = { a = { command = { 1 } } } }] = F
				.. ': the agent "a" needs a command, a string or a list of strings',
			[{ agents = { a = { command = 7 } } }] = F
				.. ': the agent "a" needs a command, a string or a list of strings',
		}
		local extras = "takes a list of args, a table of env strings, a name and a cwd"
		for _, bad in ipairs({
			{ args = "x" } as {string: any},
			{ env = { 1 } },
			{ env = "A=1" },
			{ name = 1 },
			{ cwd = false },
		}) do
			bad.command = "cmd"
			cases[{ agents = { a = bad } }] = F .. ': the agent "a" ' .. extras
		end
		for values, why in pairs(cases) do
			local o, err = options.parse({ "agent", "run.json" }, env({}), file(values))
			assert.is_nil(o)
			assert.are.equal(why, err)
		end
		local _, err = options.parse({ "agent", "run.json" }, env({ CHAPERONE_AGENTS = "{nope" }))
		assert.are.equal('CHAPERONE_AGENTS takes a JSON object of custom agents, not "{nope"', err)
		_, err = options.parse({ "agent", "run.json", "--agents", "[1]" }, env({}))
		assert.are.equal("--agents takes " .. shape .. ", not a table", err)
	end)

	it("reads a spec file, sharding and a timing file from the config file, with paths from its folder", function()
		local values: {string: any} = { file = "build/s.lua", module = "e2e.s", shard = false, timing = "cache/t.json" }
		local o = options.parse({ "run" }, env({}), file(values))
		assert.are.same(
			{ "/repo/build/s.lua", "e2e.s", false, "/repo/cache/t.json" },
			{ o.file, o.module, o.shard, o.timing }
		)
	end)

	it("takes the file's spec names for run only", function()
		local o = options.parse({ "replay", "a.rec" }, env({ CHAPERONE_ONLY = "menu" }), file({ only = { "boot" } }))
		assert.are.same({ "a.rec" }, o.files)
	end)

	it("names where a bad value came from", function()
		local F = "/repo/chaperone.config.lua"
		local cases: {{string: any}: string} = {
			[{ colour = "red" }] = F .. ': unknown key "colour"',
			[({ "x" } as any) as {string: any}] = F .. ': unknown key "1"',
			[{ config_file = "x.lua" }] = F .. ': unknown key "config_file"',
			[{ grep = 3 }] = F .. ": grep takes a string, not 3",
			[{ workers = "two" }] = F .. ': workers takes a number, not "two"',
			[{ workers = 1.5 }] = F .. ": workers takes a number, not 1.5",
			[{ workers = 0 }] = F .. ": workers takes 1 or more",
			[{ headed = "yes" }] = F .. ': headed takes true or false, not "yes"',
			[{ only = "menu" }] = F .. ': only takes a list of names, not "menu"',
			[{ only = { 1 } }] = F .. ": only takes a list of names, not a table",
			[{ only = { a = "menu" } }] = F .. ": only takes a list of names, not a table",
			[{ record_frames = true }] = F .. ": record_frames needs record",
			[{ module = "e2e.s" }] = F .. ": module needs file",
			[{ shard = "no" }] = F .. ': shard takes true or false, not "no"',
		}
		for values, why in pairs(cases) do
			local o, err = options.parse({ "run" }, env({}), file(values))
			assert.is_nil(o)
			assert.are.equal(why, err)
		end
		local vars: {{string: string}: string} = {
			[{ CHAPERONE_WORKERS = "x" }] = 'CHAPERONE_WORKERS takes a number, not "x"',
			[{ CHAPERONE_WORKERS = "0" }] = "CHAPERONE_WORKERS takes 1 or more",
			[{ CHAPERONE_HEADED = "yes" }] = 'CHAPERONE_HEADED takes 1, 0, true or false, not "yes"',
			[{ CHAPERONE_RECORD_FRAMES = "1" }] = "CHAPERONE_RECORD_FRAMES needs CHAPERONE_RECORD_TESTS",
			[{ CHAPERONE_MODULE = "e2e.s" }] = "CHAPERONE_MODULE needs CHAPERONE_FILE",
		}
		for vars_, why in pairs(vars) do
			local o, err = options.parse({ "run" }, env(vars_))
			assert.is_nil(o)
			assert.are.equal(why, err)
		end
	end)
end)
