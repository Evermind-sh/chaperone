local assert = require("luassert")
local args = require("chaperone.args")
local e2e = require("chaperone")
local network = require("chaperone.network")
local runner = require("chaperone.runner")

describe("e2e", function()
	it("registers a spec file the runner can run", function()
		local ran: {string} = {}
		local file = e2e.file(function(s: e2e.Suite)
			s:test("first", function(_: e2e.T)
				ran[#ran + 1] = "first"
			end)
			s:test("second", function(_: e2e.T)
				ran[#ran + 1] = "second"
			end)
		end)
		local results = runner.run(file as runner.File<e2e.T>, {} as e2e.T)
		assert.are.same({ "first", "second" }, ran)
		assert.are.same({ passed = 2, failed = 0, skipped = 0 }, runner.summary(results))
	end)

	it("keeps the command line a spec file's first load gets, none unless it names one", function()
		local function body(_: e2e.Suite) end
		assert.is_nil(e2e.file(body).args)
		assert.are.same({ "--title" }, e2e.file(body, { "--title" }).args)
	end)

	it("returns a project's config with its hooks", function()
		local identity = function(base: string, worker: integer): string
			return base .. "#" .. worker
		end
		assert.are.equal(identity, e2e.config({ identity = identity }).identity)
	end)

	it("hands exposed values back by name", function()
		local level = { size = 3 }
		e2e.expose("level", level)
		assert.are.equal(level, e2e.exposed("level"))
		assert.is_nil(e2e.exposed("nothing"))
	end)

	describe("window", function()
		it("moves a headless e2e run's window offscreen with no border", function()
			local w: table = { width = 640, height = 480 }
			e2e.window({ "--e2e", "e2e.boot_e2e", "--worker", "2" }, w)
			assert.are.same({ width = 640, height = 480, borderless = true, x = -30000, y = -30000 }, w)
		end)

		it("leaves a normal or --headed run's window alone", function()
			for _, argv in ipairs({ { "--debug" }, { "--e2e", "e2e.boot_e2e", "--headed" } }) do
				local w: table = { width = 640, height = 480 }
				e2e.window(argv, w)
				assert.are.same({ width = 640, height = 480 }, w)
			end
		end)
	end)

	describe("attach", function()
		local installed: {any}
		before_each(function()
			installed = {}
			package.loaded["chaperone.driver"] = {
				install = function(opts: args.Options, lookup: function(string): any)
					installed[#installed + 1] = { opts.spec, lookup }
				end,
			}
		end)
		after_each(function()
			package.loaded["chaperone.driver"] = nil
		end)

		it("leaves a normal run alone", function()
			e2e.attach({ "--debug" })
			assert.are.same({}, installed)
			assert.is_false(e2e.running())
		end)

		it("records a normal run's play with CHAPERONE_RECORD=1", function()
			local getenv = os.getenv
			local captured = 0
			package.loaded["chaperone.capture"] = {
				install = function()
					captured = captured + 1
				end,
			}
			local env: {string: string} = { CHAPERONE_RECORD = "1" }
			local os_ = os as {string: any}
			os_.getenv = function(name: string): string
				return env[name]
			end
			e2e.attach({ "--debug" })
			env.CHAPERONE_RECORD = "0"
			e2e.attach({ "--debug" })
			os_.getenv = getenv
			package.loaded["chaperone.capture"] = nil
			assert.are.equal(1, captured)
			assert.are.same({}, installed)
			assert.is_false(e2e.running())
		end)

		it("installs the driver for --e2e with the spec and the exposed values", function()
			e2e.attach({ "--e2e", "e2e.boot_e2e" })
			assert.are.same({ { "e2e.boot_e2e", e2e.exposed } }, installed)
			assert.is_true(e2e.running())
			assert.is_true(e2e.scripted())
		end)

		it("only selects real-time measurement for a perf run", function()
			e2e.attach({ "--e2e", "e2e.perf_e2e", "--perf", "8" })
			assert.is_true(e2e.measuring())
			e2e.attach({ "--e2e", "e2e.perf_e2e" })
			assert.is_false(e2e.measuring())
		end)

		it("answers a game's own requests from the run's routes, only once an e2e run blocks the network", function()
			network.current = nil
			local none, err = e2e.request({ url = "http://x.test/" })
			assert.is_nil(none)
			assert.are.equal("not blocked", err)
			network.install({}, { ["http://x.test/"] = { body = "hi" } }, os.time)
			assert.are.equal("hi", (e2e.request({ url = "http://x.test/" })).body)
			network.current = nil
		end)

		it("knows a replay is an e2e run but not a scripted one", function()
			e2e.attach({ "--e2e", "e2e.replay", "--replay", "/r/bug.replay" })
			assert.is_true(e2e.running())
			assert.is_false(e2e.scripted())
		end)
	end)
end)
