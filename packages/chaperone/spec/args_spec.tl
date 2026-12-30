local assert = require("luassert")
local args = require("chaperone.args")

-- The handle a test writes a run file through.
local record Handle
	write: function(self: Handle, text: string)
	close: function(self: Handle)
end

describe("e2e args", function()
	it("is nil for a normal run", function()
		assert.is_nil(args.parse({ "--debug" }))
	end)

	it("reads the spec module, defaults and every option after --e2e", function()
		local o = args.parse({
			"--debug",
			"--e2e",
			"e2e.boot_e2e",
			"--grep",
			"idle",
			"--worker",
			"3",
			"--clock",
			"1767268800.5",
			"--update-snapshots",
			"--record",
			"/out/videos",
		})
		assert.are.same({
			spec = "e2e.boot_e2e",
			grep = "idle",
			record = "/out/videos",
			worker = 3,
			clock = 1767268800.5,
			update_snapshots = true,
			headed = false,
		}, o)
	end)

	it("reads a shard as its index and total, and --skip-draw", function()
		local o = args.parse({ "--e2e", "e2e.boot_e2e", "--shard", "2/3", "--skip-draw" })
		assert.are.same({ index = 2, total = 3 }, o.shard)
		assert.is_true(o.skip_draw)
		assert.is_nil(args.parse({ "--e2e", "e2e.boot_e2e" }).shard)
	end)

	it("reads --perf as the seconds each measure runs for", function()
		assert.are.equal(10, args.parse({ "--e2e", "e2e.perf_e2e", "--perf", "10" }).perf)
		assert.is_nil(args.parse({ "--e2e", "e2e.perf_e2e" }).perf)
		assert.has_error(function()
			args.parse({ "--e2e", "e2e.perf_e2e", "--perf", "soon" })
		end)
	end)

	it("reads --save-screenshots, which keeps every frame for review and compares none", function()
		assert.is_true(args.parse({ "--e2e", "e2e.boot_e2e", "--save-screenshots" }).save_screenshots)
		-- absent, the run compares with the goldens
		assert.is_nil(args.parse({ "--e2e", "e2e.boot_e2e" }).save_screenshots)
	end)

	it("reads --record-frames, a frame sequence beside the recording folder", function()
		local o = args.parse({ "--e2e", "e2e.boot_e2e", "--record", "/out", "--record-frames" })
		assert.are.equal("/out", o.record)
		assert.is_true(o.record_frames)
		-- absent, the run writes the MP4 as it always did
		assert.is_nil(args.parse({ "--e2e", "e2e.boot_e2e", "--record", "/out" }).record_frames)
	end)

	it("names a spec loaded from a file after the module it stands for", function()
		local o = args.parse({ "--e2e", "e2e.scenarios.night", "--file", "/repo/.review/scenarios/night/spec.lua" })
		assert.are.equal("/repo/.review/scenarios/night/spec.lua", o.file)
		assert.are.equal("@e2e/scenarios/night.lua", args.chunk(o.spec))
	end)

	it("reads the recording to replay", function()
		local o = args.parse({ "--e2e", "e2e.replay", "--replay", "/repo/bug.replay" })
		assert.are.equal("/repo/bug.replay", o.replay)
		assert.is_nil(args.parse({ "--e2e", "e2e.boot_e2e" }).replay)
	end)

	it("rejects a malformed command line", function()
		assert.has_error(function()
			args.parse({ "--e2e" })
		end)
		assert.has_error(function()
			args.parse({ "--e2e", "--grep", "x" })
		end)
		assert.has_error(function()
			args.parse({ "--e2e", "s", "--frobnicate" })
		end)
		assert.has_error(function()
			args.parse({ "--e2e", "s", "--seed" })
		end)
		assert.has_error(function()
			args.parse({ "--e2e", "s", "--worker", "1.5" })
		end)
		assert.has_error(function()
			args.parse({ "--e2e", "s", "--worker", "0" })
		end)
		-- a shard must be <i>/<k> with 1 <= i <= k
		assert.has_error(function()
			args.parse({ "--e2e", "s", "--shard", "0/2" })
		end)
		assert.has_error(function()
			args.parse({ "--e2e", "s", "--shard", "3/2" })
		end)
		assert.has_error(function()
			args.parse({ "--e2e", "s", "--shard", "2" })
		end)
	end)

	describe("--agent", function()
		-- a run file, as the host writes it (a JSON object)
		local function runfile(contents: string): string
			local path = os.tmpname()
			local f = io.open(path, "w") as Handle
			f:write(contents)
			f:close()
			return path
		end

		it("reads a run file and fills in what it leaves out", function()
			local run = args.runfile(runfile('{"purpose":"tutorial","seed":{"purpose":"fresh"},"shots":"/out"}'))
			assert.are.same({
				purpose = "tutorial",
				seed = { purpose = "fresh" },
				shots = "/out",
				max_frames = 60 * 60,
				-- the same default `agent.session` uses, so a hand-written file behaves like a spec's session
				max_acts = 20000,
			}, run)
			local set = args.runfile(
				runfile('{"purpose":"tutorial","seed":{},"shots":"/out","max_frames":10,"max_acts":2}')
			)
			assert.are.same({ 10, 2 }, { set.max_frames, set.max_acts })
		end)

		it("takes no spec module when --agent names a run file", function()
			local path = runfile('{"purpose":"tutorial","seed":{"purpose":"fresh"},"shots":"/out"}')
			local o = args.parse({ "--e2e", "--agent", path, "--worker", "2" })
			assert.are.equal("", o.spec)
			assert.are.equal(2, o.worker)
			assert.are.equal("tutorial", (o.agent as args.AgentRun).purpose)
		end)

		it("refuses a run file it cannot use", function()
			assert.has_error(function()
				args.runfile("/no/such/run.json")
			end)
			assert.has_error(function()
				args.runfile(runfile("not json"))
			end)
			assert.has_error(function()
				args.runfile(runfile('{"seed":{},"shots":"/out"}'))
			end)
			assert.has_error(function()
				args.runfile(runfile('{"purpose":"tutorial","shots":"/out"}'))
			end)
			assert.has_error(function()
				args.runfile(runfile('{"purpose":"tutorial","seed":{}}'))
			end)
		end)
	end)
end)
