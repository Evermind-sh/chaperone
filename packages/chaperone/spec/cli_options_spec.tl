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
		}
		for argv, why in pairs(cases) do
			local o, err = options.parse(argv, env({}))
			assert.is_nil(o)
			assert.are.equal(why, err)
		end
	end)
end)
