local assert = require("luassert")
local snapshot = require("chaperone.snapshot")

-- A w×h image of grey `v`, with pixel overrides keyed "x,y".
local function image(w: integer, h: integer, v: number, overrides?: {string: number}): snapshot.Pixels
	return {
		width = w,
		height = h,
		get = function(x: integer, y: integer): number, number, number, number
			local c = overrides and overrides[x .. "," .. y] or v
			return c, c, c, 1
		end,
	}
end

describe("e2e snapshot", function()
	it("matches identical images and finds the pixels that differ", function()
		assert.are.same({ ok = true, pixels = 0, at = {} }, snapshot.compare(image(4, 3, 0.5), image(4, 3, 0.5)))
		local d = snapshot.compare(image(4, 3, 0.5, { ["1,0"] = 1, ["3,2"] = 0 }), image(4, 3, 0.5))
		assert.are.same({ ok = false, pixels = 2, reason = "2 pixels differ (0 allowed)", at = { 1, 11 } }, d)
	end)

	it("allows a channel threshold and a number of differing pixels", function()
		local actual = image(2, 2, 0.5, { ["0,0"] = 0.52, ["1,1"] = 0.9 })
		assert.are.equal(2, snapshot.compare(actual, image(2, 2, 0.5)).pixels)
		assert.are.equal(1, snapshot.compare(actual, image(2, 2, 0.5), { threshold = 0.05 }).pixels)
		assert.is_true(snapshot.compare(actual, image(2, 2, 0.5), { threshold = 0.05, max_diff_pixels = 1 }).ok)
	end)

	it("takes a GPU's 1/255 rounding as the same pixel unless the threshold is 0", function()
		local golden = image(2, 1, 100 / 255)
		local rounded = image(2, 1, 100 / 255, { ["0,0"] = 101 / 255, ["1,0"] = 99 / 255 })
		local stepped = image(2, 1, 100 / 255, { ["0,0"] = 103 / 255 })
		assert.is_true(snapshot.compare(rounded, golden).ok)
		assert.are.equal(1, snapshot.compare(stepped, golden).pixels)
		assert.are.equal(2, snapshot.compare(rounded, golden, { threshold = 0 }).pixels)
	end)

	it("fails a size change outright", function()
		local d = snapshot.compare(image(3, 2, 0), image(2, 2, 0))
		assert.is_false(d.ok)
		assert.are.equal("size 3x2 differs from the golden 2x2", d.reason)
	end)

	it("draws a faded diff with the differing pixels in magenta", function()
		local actual = image(2, 1, 0, { ["1,0"] = 1 })
		local out: {string: {number}} = {}
		snapshot.draw_diff(
			actual,
			snapshot.compare(actual, image(2, 1, 0)),
			function(x: integer, y: integer, r: number, g: number, b: number, a: number)
				out[x .. "," .. y] = { r, g, b, a }
			end
		)
		assert.are.same({ ["0,0"] = { 0.75, 0.75, 0.75, 1 }, ["1,0"] = { 1, 0, 1, 1 } }, out)
	end)

	it("makes file-name-safe names", function()
		assert.are.equal("title-screen-dusk_2", snapshot.slug("Title screen: Dusk_2!"))
		assert.has_error(function()
			snapshot.slug("!!")
		end)
	end)
end)
