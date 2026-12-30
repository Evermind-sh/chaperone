local assert = require("luassert")
local json = require("chaperone.json")

local function decode_error(text: string): string
	local ok, err = pcall(json.decode, text)
	assert.is_false(ok)
	return tostring(err)
end

describe("json decode", function()
	it("decodes objects, arrays and literals", function()
		assert.are.same(
			{ a = { 1, 2.5, -3e2 }, b = true, c = false, d = {}, e = {} },
			json.decode(' { "a" : [1, 2.5, -3e2], "b": true, "c": false, "d": {}, "e": [ ], "f": null } ')
		)
	end)

	it("decodes escapes", function()
		assert.are.equal('q"b\\s/\b\f\n\r\t', json.decode('"q\\"b\\\\s\\/\\b\\f\\n\\r\\t"'))
	end)

	it("decodes \\u escapes of one to four UTF-8 bytes and surrogate pairs", function()
		assert.are.equal("A\xC3\xA9\xE2\x82\xAC\xF0\x9F\x98\x80", json.decode('"\\u0041\\u00e9\\u20AC\\ud83d\\ude00"'))
		-- a high surrogate with no low one after it keeps the next escape as its own character
		assert.are.equal("\xED\xA0\xBDA", json.decode('"\\ud83d\\u0041"'))
	end)

	it("reports where the text is malformed", function()
		assert.are.equal("json: unterminated string at byte 1", decode_error('"abc'))
		assert.are.equal("json: bad \\u escape at byte 2", decode_error('"\\u12"'))
		assert.are.equal("json: bad escape at byte 2", decode_error('"\\x"'))
		assert.are.equal("json: expected , or ] at byte 4", decode_error("[1 2]"))
		assert.are.equal("json: expected a key at byte 2", decode_error("{1:2}"))
		assert.are.equal("json: expected : at byte 6", decode_error('{"a" 2}'))
		assert.are.equal("json: expected , or } at byte 8", decode_error('{"a": 1]'))
		assert.are.equal("json: unexpected character at byte 1", decode_error("nope"))
		assert.are.equal("json: trailing data at byte 3", decode_error("1 2"))
		assert.are.equal("json: bad number at byte 2", decode_error("[1-2]"))
		assert.are.equal("json: bad number at byte 1", decode_error("1e"))
	end)
end)

describe("json encode", function()
	it("writes a list as an array, and an empty one as [] only when it is marked", function()
		-- a table can't say whether it is a list or a map, so an empty one is an object unless json.array marks it
		assert.are.equal("{}", json.encode({}))
		assert.are.equal("[]", json.encode(json.array({})))
		assert.are.equal("[1,2]", json.encode(json.array({ 1, 2 })))
		-- the mark keeps the element type, so a record field can hold it
		local a: {string} = json.array({})
		assert.are.equal(0, #a)
	end)

	it("encodes objects with sorted keys, arrays, numbers and booleans", function()
		assert.are.equal(
			'{"a":[1,0.5,-2],"b":{"x":true,"y":false},"z":"hi"}',
			json.encode({ z = "hi", b = { y = false, x = true }, a = { 1, 0.5, -2 } })
		)
	end)

	it("escapes quotes, backslashes and control characters", function()
		assert.are.equal('"a\\"b\\\\c\\nd\\te\\u0001"', json.encode('a"b\\c\nd\te\1'))
		-- a return by name, as the e2e report always wrote it, and the same text from json.string on its own
		assert.are.equal('"a\\rb\\u001f"', json.encode("a\rb\31"))
		assert.are.equal(json.encode("x\r\"y"), json.string("x\r\"y"))
	end)

	it("round-trips its own output", function()
		local value = { name = "Marla's \"line\"", ids = { 3, 1, 4 }, nested = { ok = true } }
		assert.are.same(value, json.decode(json.encode(value)))
	end)

	it("refuses values JSON cannot hold", function()
		assert.has_error(function()
			json.encode(0 / 0)
		end)
		assert.has_error(function()
			json.encode(math.huge)
		end)
		assert.has_error(function()
			json.encode(print)
		end)
		-- an object keyed by anything but strings
		assert.has_error(function()
			json.encode({ [2] = "x" })
		end)
		assert.has_error(function()
			json.encode({ [true] = 1 })
		end)
	end)
end)
