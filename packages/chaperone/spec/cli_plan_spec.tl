local assert = require("luassert")
local plan = require("chaperone.cli.plan")

describe("chaperone run's plan", function()
	it("finds the spec files in a folder, sorted", function()
		assert.are.same(
			{ "a_e2e", "b_e2e" },
			plan.discover({ "b_e2e.lua", "config.lua", "a_e2e.lua", "__snapshots__", "c_e2e.tl" })
		)
	end)

	it("selects specs by name, with or without _e2e and an extension, and names the unknown ones", function()
		local all = { "boot_e2e", "shop_e2e" }
		assert.are.same(all, (plan.select(all, {})))
		assert.are.same({ "shop_e2e", "boot_e2e" }, (plan.select(all, { "shop", "boot_e2e.lua" })))
		assert.are.same({ "boot_e2e" }, (plan.select(all, { "boot_e2e.tl" })))
		local none, unknown = plan.select(all, { "boot", "nope" })
		assert.is_nil(none)
		assert.are.same({ "nope" }, unknown)
	end)

	it("splits long files with many tests into shards and puts the longest first", function()
		local work = plan.work({ "a_e2e", "b_e2e", "c_e2e" }, {
			a_e2e = { seconds = 10, tests = 20 },
			b_e2e = { seconds = 90, tests = 6 },
		}, true)
		assert.are.same({
			{ name = "b_e2e", shard = { index = 1, total = 3 }, cost = 30 },
			{ name = "b_e2e", shard = { index = 2, total = 3 }, cost = 30 },
			{ name = "b_e2e", shard = { index = 3, total = 3 }, cost = 30 },
			{ name = "a_e2e", cost = 10 },
			{ name = "c_e2e", cost = 0 },
		}, work)
	end)

	it("never shards when sharding is off, and orders equal costs by name", function()
		local work = plan.work({ "b_e2e", "a_e2e" }, { b_e2e = { seconds = 90, tests = 6 } }, false)
		assert.are.same({ { name = "b_e2e", cost = 90 }, { name = "a_e2e", cost = 0 } }, work)
		assert.are.same(
			{ { name = "a_e2e", cost = 0 }, { name = "b_e2e", cost = 0 } },
			plan.work({ "b_e2e", "a_e2e" }, {}, true)
		)
	end)

	it("caps shards at the test count", function()
		local work = plan.work({ "a_e2e" }, { a_e2e = { seconds = 600, tests = 4 } }, true)
		assert.are.equal(4, #work)
	end)

	it("runs on the free cores, at least two where there are two", function()
		assert.are.equal(8, plan.workers(10, 2.2))
		assert.are.equal(2, plan.workers(10, 30))
		assert.are.equal(1, plan.workers(1, 0))
		assert.are.equal(10, plan.workers(10, 0))
	end)

	it("reads the core count and load from sysctl or Linux", function()
		assert.are.same({ 10, 1.5 }, { plan.machine("10\n", "{ 1.50 1.20 0.90 }\n") })
		assert.are.same({ 4, 0.25 }, { plan.machine("4", "0.25 0.10 0.05 1/234 5678") })
		assert.are.same({ 1, 0 }, { plan.machine("", "") })
	end)

	it("names reports as the driver writes them", function()
		assert.are.equal("e2e.boot_e2e.json", plan.report_name("e2e.boot_e2e"))
		assert.are.equal("e2e.boot_e2e.s2.json", plan.report_name("e2e.boot_e2e", 2))
	end)
end)
