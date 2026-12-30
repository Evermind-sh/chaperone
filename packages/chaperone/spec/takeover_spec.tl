-- chaperone.takeover: a field that reads as ours while keeping what the owner sets it to later.
local assert = require("luassert")
local takeover = require("chaperone.takeover")

describe("takeover.field", function()
	it("reads as ours and keeps what is assigned after", function()
		local t: {string: any} = { run = "theirs at first", other = 1 }
		local theirs = takeover.field(t, "run", "ours")
		assert.equal("ours", t.run)
		assert.is_nil(theirs())
		t.run = "theirs later"
		assert.equal("ours", t.run)
		assert.equal("theirs later", theirs())
		t.other = 2
		t.added = 3
		assert.equal(2, t.other)
		assert.equal(3, rawget(t, "added"))
		assert.is_nil(t.missing)
	end)

	it("keeps a metatable the table already had", function()
		local written: {string: any} = {}
		local t = setmetatable({} as {string: any}, {
			__index = function(_: {string: any}, k: string): any
				return "default " .. k
			end,
			__newindex = function(_: {string: any}, k: string, v: any)
				written[k] = v
			end,
		})
		local theirs = takeover.field(t, "run", "ours")
		assert.equal("ours", t.run)
		assert.equal("default x", t.x)
		t.y = 1
		assert.equal(1, written.y)
		t.run = "theirs"
		assert.equal("theirs", theirs())
	end)

	it("reads through an __index table", function()
		local t = setmetatable({} as {string: any}, { __index = { x = "from the table" } })
		takeover.field(t, "run", "ours")
		assert.equal("from the table", t.x)
	end)
end)
