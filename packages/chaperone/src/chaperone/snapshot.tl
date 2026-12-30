-- Screenshot comparison against golden images, over a plain pixel interface so it runs headless in specs (the driver
-- adapts love's ImageData to it).
local record snapshot
	-- Read access to an image; channels are 0..1 as in LÖVE.
	record Pixels
		width: integer
		height: integer
		get: function(x: integer, y: integer): number, number, number, number
	end

	record Options
		-- Largest per-channel difference (0..1) that still counts as the same pixel; 2/255 when not given.
		-- @optional
		threshold: number
		-- How many differing pixels are allowed before the comparison fails.
		-- @optional
		max_diff_pixels: integer
	end

	record Diff
		-- True when the images match within the options.
		ok: boolean
		-- Number of differing pixels (every pixel when the sizes differ).
		pixels: integer
		-- @optional
		reason: string
		-- The differing coordinates as x + y * width, for drawing a diff image (empty when the sizes differ).
		at: {integer}
	end

	-- Pixel write access, for diff images.
	type Put = function(x: integer, y: integer, r: number, g: number, b: number, a: number)
end

-- GPUs round blended colours differently: Mesa's llvmpipe in CI can be off from a desktop GPU by 1/255 in a channel
-- there. Two steps of 255 absorbs that while anything drawn differently still fails.
local DEFAULT_THRESHOLD = 2 / 255

-- Compares `actual` against `expected`.
function snapshot.compare(actual: snapshot.Pixels, expected: snapshot.Pixels, opts?: snapshot.Options): snapshot.Diff
	local o = opts or {}
	local threshold = o.threshold or DEFAULT_THRESHOLD
	local allowed = o.max_diff_pixels or 0
	if actual.width ~= expected.width or actual.height ~= expected.height then
		local reason = ("size %dx%d differs from the golden %dx%d"):format(
			actual.width,
			actual.height,
			expected.width,
			expected.height
		)
		return { ok = false, pixels = actual.width * actual.height, reason = reason, at = {} }
	end
	local at: {integer} = {}
	for y = 0, actual.height - 1 do
		for x = 0, actual.width - 1 do
			local r1, g1, b1, a1 = actual.get(x, y)
			local r2, g2, b2, a2 = expected.get(x, y)
			local d = math.max(math.abs(r1 - r2), math.abs(g1 - g2), math.abs(b1 - b2), math.abs(a1 - a2))
			if d > threshold then
				at[#at + 1] = x + y * actual.width
			end
		end
	end
	local ok = #at <= allowed
	local reason: string
	if not ok then
		reason = ("%d pixels differ (%d allowed)"):format(#at, allowed)
	end
	return { ok = ok, pixels = #at, reason = reason, at = at }
end

-- Draws a diff image through `put`: the actual image faded to a quarter, with differing pixels in solid magenta.
function snapshot.draw_diff(actual: snapshot.Pixels, diff: snapshot.Diff, put: snapshot.Put)
	for y = 0, actual.height - 1 do
		for x = 0, actual.width - 1 do
			local r, g, b = actual.get(x, y)
			put(x, y, 0.75 + r * 0.25, 0.75 + g * 0.25, 0.75 + b * 0.25, 1)
		end
	end
	for _, i in ipairs(diff.at) do
		put(i % actual.width, math.floor(i / actual.width), 1, 0, 1, 1)
	end
end

-- A file-name-safe version of a snapshot name.
function snapshot.slug(name: string): string
	local s = name:lower():gsub("[^%w%-_.]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
	assert(s ~= "", "a snapshot needs a name with letters or digits")
	return s
end

return snapshot
