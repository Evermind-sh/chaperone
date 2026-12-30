local assert = require("luassert")
local report = require("chaperone.report")

describe("e2e report", function()
	it("writes a progress line with the error indented under it", function()
		assert.are.equal(
			"ok   boot › idles (0.50 s)",
			report.line({ path = { "boot" }, title = "idles", status = "passed", duration = 0.5 })
		)
		assert.are.equal("FAIL loads (1.25 s)\n     line one\n     line two", report.line({
			path = {},
			title = "loads",
			status = "failed",
			error = "line one\nline two",
			duration = 1.25,
		}))
	end)

	it("encodes JSON with sorted keys and escaped strings (an empty table is a list)", function()
		assert.are.equal(
			'{"a":[1,2.5,true],"b":"say \\"hi\\"\\n\\u0001","c":[]}',
			report.json({ b = 'say "hi"\n\1', a = { 1, 2.5, true }, c = {} })
		)
		assert.are.equal("null", report.json(nil))
		assert.has_error(function()
			report.json(0 / 0)
		end)
		assert.has_error(function()
			report.json({ [true] = 1 })
		end)
	end)

	it("encodes a run with its summary", function()
		local json = report.encode("e2e.boot_e2e", 2, {
			{ path = {}, title = "a", status = "passed", duration = 1 },
			{ path = { "g" }, title = "b", status = "failed", error = "x", duration = 0 },
		})
		assert.are.equal(
			'{"spec":"e2e.boot_e2e","summary":{"failed":1,"passed":1,"skipped":0},"tests":['
				.. '{"duration":1,"path":[],"status":"passed","title":"a"},'
				.. '{"duration":0,"error":"x","path":["g"],"status":"failed","title":"b"}],"worker":2}',
			json
		)
	end)
end)
