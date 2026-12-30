local assert = require("luassert")
local expect = require("chaperone.expect")

-- The failure message `fn` raises, or nil when it passes; a crash (not an expectation failure) is re-raised.
local function failure(fn: function()): string
	local ok, e = pcall(function(): boolean
		fn()
		return true
	end)
	if ok then
		return nil
	end
	assert.is_true(expect.is_failure(e))
	return (e as expect.Failure).message
end

describe("e2e expect", function()
	it("passes and fails each matcher with a readable message", function()
		assert.is_nil(failure(function()
			expect.value(3):to_be(3)
		end))
		assert.are.equal('expected "a" to be "b"', failure(function()
			expect.value("a"):to_be("b")
		end))
		assert.are.equal("expected { 1, 2, x = { y = true } } to equal { 1, 2 }", failure(function()
			expect.value({ 1, 2, x = { y = true } } as any):to_equal({ 1, 2 })
		end))
		assert.is_nil(failure(function()
			expect.value({ a = { 1 } } as any):to_equal({ a = { 1 } })
		end))
		assert.are.equal(
			'expected { a = { b = { c = {...} } } } to equal { [2.5] = true, ["two words"] = 1 }',
			failure(function()
				expect.value({ a = { b = { c = { d = 1 } } } } as any):to_equal({ ["two words"] = 1, [2.5] = true })
			end)
		)
		assert.are.equal("expected { a = 1 } to equal { a = 1, b = 2 }", failure(function()
			expect.value({ a = 1 } as any):to_equal({ a = 1, b = 2 })
		end))
		assert.are.equal("expected 3 to be greater than 3", failure(function()
			expect.value(3):to_be_greater_than(3)
		end))
		assert.are.equal("expected 5 to contain 5", failure(function()
			expect.value(5 as any):to_contain(5)
		end))
		assert.are.equal("expected 0.5 to be within 0.1 of 1", failure(function()
			expect.value(0.5):to_be_close_to(1, 0.1)
		end))
		assert.are.equal('expected "x" to be greater than 1', failure(function()
			expect.value("x" as any):to_be_greater_than(1)
		end))
		assert.is_nil(failure(function()
			expect.value(2):to_be_less_than(3)
			expect.value("hay needle"):to_contain("needle")
			expect.value({ { id = 1 } } as any):to_contain({ id = 1 })
			expect.value("abc123"):to_match("%d+$")
			expect.value(false as any).never:to_be_truthy()
			expect.value(nil as any):to_be_nil()
		end))
		assert.are.equal("expected 4 to satisfy odd", failure(function()
			expect.value(4):to_satisfy(function(n: integer): boolean
				return n % 2 == 1
			end, "odd")
		end))
	end)

	it("negates with never", function()
		assert.are.equal("expected 1 not to be 1", failure(function()
			expect.value(1).never:to_be(1)
		end))
		assert.is_nil(failure(function()
			expect.value(1).never:to_be(2)
		end))
	end)

	it("polls until the value passes, stepping a frame each time", function()
		local frames = 0
		local function wait(): number
			frames = frames + 1
			return 0.25
		end
		expect.poll(function(): integer
			return frames
		end, wait, 5):to_be(3)
		assert.are.equal(3, frames)
	end)

	it("fails a poll once its timeout in game time has passed", function()
		local frames = 0
		local message = failure(function()
			expect.poll(function(): string
				return "loading"
			end, function(): number
				frames = frames + 1
				return 0.5
			end, 2):to_be("ready")
		end)
		assert.are.equal('expected "loading" to be "ready" (polled for 2.00 s)', message)
		assert.are.equal(4, frames)
	end)

	it("tells failures from crashes", function()
		assert.is_false(expect.is_failure("boom"))
		assert.is_false(expect.is_failure({}))
		assert.has_error(function()
			failure(function()
				error("boom")
			end)
		end)
	end)
end)
