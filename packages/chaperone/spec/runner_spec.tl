local assert = require("luassert")
local expect = require("chaperone.expect")
local runner = require("chaperone.runner")

-- The context the runner passes along; here it only records what ran.
local record Ctx
	log: {string}
end

-- A hook or test body that logs `name` and, with `err`, then fails (a string crashes, true fails an expectation).
local function step(name: string, err?: string | boolean): function(t: Ctx)
	return function(t: Ctx)
		table.insert(t.log, name)
		if err is string then
			error(err, 0)
		elseif err then
			expect.fail(name .. " failed")
		end
	end
end

local function run(body: function(s: runner.Suite<Ctx>), opts?: runner.Options<Ctx>): {runner.Result}, {string}
	local t: Ctx = { log = {} }
	local results = runner.run(runner.file(body), t, opts)
	return results, t.log
end

-- "status title" per result.
local function statuses(results: {runner.Result}): {string}
	local out: {string} = {}
	for i, r in ipairs(results) do
		out[i] = r.status .. " " .. runner.full_title(r.path, r.title)
	end
	return out
end

describe("e2e runner", function()
	it("runs hooks around each test in Playwright's order", function()
		local results, log = run(function(s: runner.Suite<Ctx>)
			s:before_all(step("all"))
			s:before_each(step("each"))
			s:after_each(step("/each"))
			s:after_all(step("/all"))
			s:test("one", step("one"))
			s:describe("group", function(g: runner.Suite<Ctx>)
				g:before_all(step("g.all"))
				g:before_each(step("g.each"))
				g:after_each(step("/g.each"))
				g:after_all(step("/g.all"))
				g:test("two", step("two"))
			end)
		end)
		assert.are.same({ "passed one", "passed group › two" }, statuses(results))
		assert.are.same({
			"all",
			"each",
			"one",
			"/each",
			"g.all",
			"each",
			"g.each",
			"two",
			"/g.each",
			"/each",
			"/g.all",
			"/all",
		}, log)
	end)

	it("runs every after hook when a test fails, and reports the first error", function()
		local results, log = run(function(s: runner.Suite<Ctx>)
			s:after_each(step("/each", "after broke"))
			s:after_each(step("/each2"))
			s:test("bad", step("bad", true))
			s:test("good", step("good"))
		end)
		assert.are.same({ "bad", "/each", "/each2", "good", "/each", "/each2" }, log)
		assert.are.same({ "failed bad", "failed good" }, statuses(results))
		assert.are.equal("bad failed", results[1].error)
		assert.matches("^after broke\n", results[2].error)
	end)

	it("skips a test whose before_each failed, still running the after hooks of the groups it entered", function()
		local results, log = run(function(s: runner.Suite<Ctx>)
			s:after_each(step("/outer"))
			s:describe("g", function(g: runner.Suite<Ctx>)
				g:before_each(step("setup", true))
				g:after_each(step("/inner"))
				g:test("t", step("t"))
			end)
		end)
		assert.are.same({ "setup", "/inner", "/outer" }, log)
		assert.are.equal("setup failed", results[1].error)
	end)

	it(
		"fails every test of a group whose before_all failed without running them, still cleaning up in after_all",
		function()
			local results, log = run(function(s: runner.Suite<Ctx>)
				s:describe("g", function(g: runner.Suite<Ctx>)
					g:before_all(step("boot", "no save"))
					g:after_all(step("/g"))
					g:test("a", step("a"))
					g:describe("inner", function(i: runner.Suite<Ctx>)
						i:test("b", step("b"))
					end)
				end)
				s:test("c", step("c"))
			end)
			assert.are.same({ "boot", "/g", "c" }, log)
			assert.are.same({ "failed g › a", "failed g › inner › b", "passed c" }, statuses(results))
			assert.matches("^before_all failed: no save", results[2].error)
		end
	)

	it("reports an after_all failure against its group", function()
		local results = run(function(s: runner.Suite<Ctx>)
			s:after_all(step("/all", true))
			s:test("a", step("a"))
		end)
		assert.are.same({ "passed a", "failed file (after_all)" }, statuses(results))
	end)

	it("passes an after_all failure to on_result too", function()
		local seen: {string} = {}
		run(function(s: runner.Suite<Ctx>)
			s:describe("g", function(g: runner.Suite<Ctx>)
				g:after_all(step("/g", true))
				g:test("a", step("a"))
			end)
		end, {
			on_result = function(r: runner.Result)
				seen[#seen + 1] = r.status .. " " .. r.title .. (r.error and (": " .. r.error) or "")
			end,
		})
		assert.are.same({ "passed a", "failed g (after_all): /g failed" }, seen)
	end)

	it("skips tests marked skip, and all but the only ones", function()
		local results, log = run(function(s: runner.Suite<Ctx>)
			s:skip("a", step("a"))
			s:test("b", step("b"))
		end)
		assert.are.same({ "skipped a", "passed b" }, statuses(results))
		results, log = run(function(s: runner.Suite<Ctx>)
			s:test("a", step("a"))
			s:describe("g", function(g: runner.Suite<Ctx>)
				g:before_all(step("g.all"))
				g:only("b", step("b"))
			end)
		end)
		assert.are.same({ "skipped a", "passed g › b" }, statuses(results))
		assert.are.same({ "g.all", "b" }, log)
	end)

	it("runs only tests whose full title contains the grep, leaving out the rest and unused hooks", function()
		local results, log = run(function(s: runner.Suite<Ctx>)
			s:describe("shop", function(g: runner.Suite<Ctx>)
				g:before_all(step("shop.all"))
				g:test("sells (a)", step("buy"))
			end)
			s:describe("town", function(g: runner.Suite<Ctx>)
				g:before_all(step("town.all"))
				g:test("shops", step("shop"))
			end)
		end, { grep = "shop › sells (" })
		assert.are.same({ "passed shop › sells (a)" }, statuses(results))
		assert.are.same({ "shop.all", "buy" }, log)
	end)

	it("runs only this process's share of the tests when sharded, numbering every test either way", function()
		local build = function(s: runner.Suite<Ctx>)
			s:test("a", step("a"))
			s:test("b", step("b"))
			s:test("c", step("c"))
			s:test("d", step("d"))
			s:test("e", step("e"))
		end
		local first, log = run(build, { shard = { index = 1, total = 2 } })
		assert.are.same({ "passed a", "passed c", "passed e" }, statuses(first))
		assert.are.same({ "a", "c", "e" }, log)
		local second, log2 = run(build, { shard = { index = 2, total = 2 } })
		assert.are.same({ "passed b", "passed d" }, statuses(second))
		assert.are.same({ "b", "d" }, log2)
		-- the order is the file's, so the runner can merge shards back into it
		assert.are.same({ 1, 3, 5 }, { first[1].order, first[2].order, first[3].order })
		assert.are.same({ 2, 4 }, { second[1].order, second[2].order })
	end)

	it("runs a group's hooks only in a shard that runs one of its tests", function()
		local build = function(s: runner.Suite<Ctx>)
			s:test("a", step("a"))
			s:describe("night", function(g: runner.Suite<Ctx>)
				g:before_all(step("night.all"))
				g:test("b", step("b"))
				g:after_all(step("/night.all"))
			end)
		end
		local _, first = run(build, { shard = { index = 1, total = 2 } })
		local _, second = run(build, { shard = { index = 2, total = 2 } })
		assert.are.same({ "a" }, first)
		assert.are.same({ "night.all", "b", "/night.all" }, second)
	end)

	it("numbers an unsharded run's tests in registration order, skipping nothing it reports", function()
		local results = run(function(s: runner.Suite<Ctx>)
			s:test("a", step("a"))
			s:skip("b", step("b"))
			s:test("c", step("c"))
		end)
		assert.are.same({ "passed a", "skipped b", "passed c" }, statuses(results))
		assert.are.same({ 1, 2, 3 }, { results[1].order, results[2].order, results[3].order })
	end)

	it("reports a skipped test in exactly one shard, so the shards merge without duplicating it", function()
		local build = function(s: runner.Suite<Ctx>)
			s:test("a", step("a"))
			s:skip("b", step("b"))
			s:test("c", step("c"))
		end
		local first, log = run(build, { shard = { index = 1, total = 2 } })
		local second, log2 = run(build, { shard = { index = 2, total = 2 } })
		-- b is reported skipped by one of them, not both, and in the file's place
		local all = {}
		for _, r in ipairs(first) do
			all[r.order] = r.status .. " " .. r.title
		end
		for _, r in ipairs(second) do
			all[r.order] = r.status .. " " .. r.title
		end
		assert.are.same({ "passed a", "skipped b", "passed c" }, all)
		assert.are.same(2, #log + #log2)
	end)

	it("times tests with the given clock and calls the start and result callbacks", function()
		local clock: number = 0
		local events: {string} = {}
		local results = run(function(s: runner.Suite<Ctx>)
			s:test("slow", function()
				clock = clock + 2.5
			end)
		end, {
			now = function(): number
				return clock
			end,
			on_start = function(_: {string}, title: string)
				events[#events + 1] = "start " .. title
			end,
			on_result = function(r: runner.Result)
				events[#events + 1] = "done " .. r.title
			end,
		})
		assert.are.equal(2.5, results[1].duration)
		assert.are.same({ "start slow", "done slow" }, events)
	end)

	it("counts results by status", function()
		assert.are.same({ passed = 1, failed = 0, skipped = 2 }, runner.summary({
			{ path = {}, title = "a", status = "skipped", order = 1, duration = 0 },
			{ path = {}, title = "b", status = "passed", order = 2, duration = 0 },
			{ path = {}, title = "c", status = "skipped", order = 3, duration = 0 },
		}))
	end)

	it("points an expectation failure at its spec line and keeps a crash's traceback", function()
		local failure: expect.Failure = { message = "expected 1 to be 2", e2e_failure = true }
		local trace = "stack traceback:\n\tshared/e2e/expect.lua:9: in function 'fail'\n\te2e/boot_e2e.lua:14: in function <x>"
		assert.are.equal("e2e/boot_e2e.lua:14: expected 1 to be 2", runner.describe_error(failure, trace))
		assert.are.equal("expected 1 to be 2", runner.describe_error(failure, "stack traceback:"))
		assert.are.equal("boom\nstack traceback:", runner.describe_error("boom", "stack traceback:"))
	end)
end)
