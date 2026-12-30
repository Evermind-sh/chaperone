local assert = require("luassert")
local merge = require("chaperone.cli.merge")

local function report(passed: integer, failed: integer, tests: {{string: any}}): merge.Report
	return { summary = { passed = passed, failed = failed, skipped = 0, crashed = 0 }, tests = tests }
end

describe("chaperone run's merged report", function()
	it("puts a sharded file's tests back in order and sums the summary", function()
		local m = merge.runs({
			{
				name = "b_e2e",
				shard = 2,
				code = 1,
				seconds = 2,
				report = report(0, 1, { { title = "two", order = 2 } }),
			},
			{ name = "b_e2e", shard = 1, code = 0, seconds = 3, report = report(2, 0, {
					{ title = "three", order = 3 },
					{ title = "one", order = 1 },
				}) },
			{ name = "a_e2e", code = 0, seconds = 1, report = report(1, 0, { { title = "x" }, { title = "y" } }) },
		})
		assert.is_false(m.ok)
		assert.are.same({ passed = 3, failed = 1, skipped = 0, crashed = 0 }, m.summary)
		assert.are.equal("a_e2e", m.files[1].name)
		assert.are.same({ "x", "y" }, { m.files[1].tests[1].title, m.files[1].tests[2].title })
		local b = m.files[2]
		assert.are.same({ "one", "two", "three" }, { b.tests[1].title, b.tests[2].title, b.tests[3].title })
		assert.are.equal(1, b.code)
		assert.are.equal(5, b.seconds)
	end)

	it("counts a process that wrote no report as crashed", function()
		local m = merge.runs({ { name = "a_e2e", code = 137, seconds = 1 } })
		assert.is_false(m.ok)
		assert.is_true(m.files[1].crashed)
		assert.are.equal(137, m.files[1].code)
		assert.are.equal("0 passed, 0 failed, 0 skipped, 1 crashed", merge.line(m.summary))
	end)

	it("passes when nothing failed or crashed, and reads a report with no summary or tests", function()
		local m = merge.runs({ { name = "a_e2e", code = 0, seconds = 1, report = {} as merge.Report } })
		assert.is_true(m.ok)
		assert.are.equal("0 passed, 0 failed, 0 skipped", merge.line(m.summary))
	end)

	it("keeps the timing of files that crashed from the last run", function()
		local m = merge.runs({
			{ name = "a_e2e", code = 0, seconds = 1.26, report = report(2, 0, { {}, {} }) },
			{ name = "b_e2e", code = 9, seconds = 0.1 },
		})
		assert.are.same({
			a_e2e = { seconds = 1.3, tests = 2 },
			b_e2e = { seconds = 40, tests = 3 },
			c_e2e = { seconds = 5, tests = 1 },
		}, merge.timing(m, { b_e2e = { seconds = 40, tests = 3 }, c_e2e = { seconds = 5, tests = 1 } }))
	end)
end)
