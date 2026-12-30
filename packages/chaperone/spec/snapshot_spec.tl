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

	it("with anti_aliasing, lets a pixel match when each image has the other's colour beside it", function()
		-- an edge one pixel further along: 0.0 | 1.0 against 0.0 0.0 | 1.0
		local golden = image(4, 1, 0, { ["2,0"] = 1, ["3,0"] = 1 })
		local shifted = image(4, 1, 0, { ["1,0"] = 1, ["2,0"] = 1, ["3,0"] = 1 })
		assert.are.equal(1, snapshot.compare(shifted, golden).pixels)
		local d = snapshot.compare(shifted, golden, { anti_aliasing = true })
		assert.is_true(d.ok)
		assert.are.equal(1, d.aliased)
		-- the other way round: the golden's pixel has a neighbour of the screenshot's colour
		assert.is_true(snapshot.compare(golden, shifted, { anti_aliasing = true }).ok)
		-- a colour neither image has nearby still differs
		local odd = image(4, 1, 0, { ["0,0"] = 0.5 })
		assert.are.equal(1, snapshot.compare(odd, image(4, 1, 0), { anti_aliasing = true }).pixels)
		-- and without the option nothing is counted as aliased
		assert.is_nil(snapshot.compare(shifted, golden).aliased)
	end)

	it("turns a mask's rectangles and mark names into rectangles", function()
		local marks: {snapshot.Mark} = {
			{ k = "button", x = 1, y = 2, w = 3, h = 4, s = "Play" },
			{ k = "moth", x = 10, y = 10, w = 5, h = 5 },
			{ k = "button", x = 0, y = 0, w = 1, h = 1, s = "Quit" },
		}
		local rects, missing = snapshot.mask_rects({ { x = 0, y = 0, w = 2, h = 2 }, "moth", "Play", "gone" }, marks)
		assert.are.same({
			{ x = 0, y = 0, w = 2, h = 2 },
			{ x = 10, y = 10, w = 5, h = 5 },
			{ x = 1, y = 2, w = 3, h = 4 },
		}, rects)
		assert.are.same({ "gone" }, missing)
		assert.are.equal(2, #snapshot.mask_rects({ "button" }, marks))
		local none, unknown = snapshot.mask_rects(nil)
		assert.are.same({}, none)
		assert.are.same({}, unknown)
		local _, alone = snapshot.mask_rects({ "x" })
		assert.are.same({ "x" }, alone)
	end)

	it("knows when a mask needs the frame's marks", function()
		assert.is_true(snapshot.needs_marks({ { x = 0, y = 0, w = 1, h = 1 }, "moth" }))
		assert.is_false(snapshot.needs_marks({ { x = 0, y = 0, w = 1, h = 1 } }))
		assert.is_false(snapshot.needs_marks(nil))
	end)

	it("paints masked pixels magenta in both images, so they always match", function()
		local rects: {snapshot.Rect} = { { x = 0.5, y = 0, w = 1, h = 1 } }
		-- a rectangle covers every pixel its area touches: x 0.5..1.5 is pixels 0 and 1
		assert.is_true(snapshot.covered(rects, 0, 0))
		assert.is_true(snapshot.covered(rects, 1, 0))
		assert.is_false(snapshot.covered(rects, 2, 0))
		assert.is_false(snapshot.covered(rects, 0, 1))
		local a = snapshot.masked(image(3, 2, 0, { ["0,0"] = 1 }), rects)
		local b = snapshot.masked(image(3, 2, 0, { ["1,0"] = 1 }), rects)
		assert.are.same({ 1, 0, 1, 1 }, { a.get(0, 0) })
		assert.are.same({ 0, 0, 0, 1 }, { a.get(2, 1) })
		assert.is_true(snapshot.compare(a, b).ok)
		-- what a golden has painted is left out too, when the screenshot masks anything: the element moved
		local painted: snapshot.Pixels = {
			width = 2,
			height = 1,
			get = function(x: integer): number, number, number, number
				if x == 0 then
					return 1, 0, 1, 1
				end
				return 0, 0, 0, 1
			end,
		}
		assert.is_true(snapshot.compare(image(2, 1, 0.5, { ["1,0"] = 0 }), painted, { mask = {} }).ok)
		assert.are.equal(1, snapshot.compare(image(2, 1, 0.5, { ["1,0"] = 0 }), painted).pixels)
		local plain = image(1, 1, 0)
		assert.are.equal(plain, snapshot.masked(plain, {}))
	end)

	it("names platforms and finds per-platform goldens", function()
		assert.are.equal("macos", snapshot.platform("OS X"))
		assert.are.equal("linux", snapshot.platform("Linux"))
		assert.are.equal("windows", snapshot.platform("Windows"))
		assert.are.equal("ios", snapshot.platform("iOS"))
		local write, read = snapshot.places("/g/e2e/__snapshots__/menu_e2e", "start.png")
		assert.are.equal("/g/e2e/__snapshots__/menu_e2e/start.png", write)
		assert.are.same({ write }, read)
		write, read = snapshot.places("/g/e2e/__snapshots__/menu_e2e", "start.png", "linux")
		assert.are.equal("/g/e2e/__snapshots__/linux/menu_e2e/start.png", write)
		assert.are.same({ write, "/g/e2e/__snapshots__/menu_e2e/start.png" }, read)
		assert.are.equal("./linux/shots/a.png", (snapshot.places("shots", "a.png", "linux")))
	end)
end)
