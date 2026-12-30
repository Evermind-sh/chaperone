-- Screenshot comparison against golden images, over a plain pixel interface so it runs headless in specs (the driver
-- adapts love's ImageData to it).
local record snapshot
	-- The colour masks paint (r, g, b, a).
	MASK_COLOR: {number}

	-- Read access to an image; channels are 0..1 as in LÖVE.
	record Pixels
		width: integer
		height: integer
		get: function(x: integer, y: integer): number, number, number, number
	end

	-- A rectangle in screen-canvas pixels.
	record Rect
		x: number
		y: number
		w: number
		h: number
	end

	record Options
		-- Largest per-channel difference (0..1) that still counts as the same pixel; 2/255 when not given.
		-- @optional
		threshold: number
		-- How many differing pixels are allowed before the comparison fails.
		-- @optional
		max_diff_pixels: integer
		-- Parts of the screen to leave out: rectangles, or the names of UI marks (config.marks), each matching every
		-- mark of that kind or with that text. They are painted magenta in the screenshot and in the golden it
		-- records, and whatever the golden has painted is left out too, so a masked element may move.
		-- @optional
		mask: {Rect | string}
		-- Lets a differing pixel match when each image has the other's colour within one pixel of it: an
		-- anti-aliased edge one GPU blends a pixel further along than another. A dot on a flat area still differs.
		-- @optional
		anti_aliasing: boolean
		-- Keep this golden per system (config.platform_snapshots, which this overrides for one screenshot).
		-- @optional
		platform: boolean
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
		-- With `anti_aliasing`, the pixels that differed but matched a neighbour.
		-- @optional
		aliased: integer
	end

	-- A UI mark, as config.Mark has it: its kind, rectangle and text.
	record Mark
		k: string
		x: number
		y: number
		w: number
		h: number
		s: string
	end

	-- Pixel write access, for diff images.
	type Put = function(x: integer, y: integer, r: number, g: number, b: number, a: number)
end

-- GPUs round blended colours differently: Mesa's llvmpipe in CI can be off from a desktop GPU by 1/255 in a channel
-- there. Two steps of 255 absorbs that while anything drawn differently still fails.
local DEFAULT_THRESHOLD = 2 / 255

local function close(
	threshold: number,
	r1: number,
	g1: number,
	b1: number,
	a1: number,
	r2: number,
	g2: number,
	b2: number,
	a2: number
): boolean
	return math.max(math.abs(r1 - r2), math.abs(g1 - g2), math.abs(b1 - b2), math.abs(a1 - a2)) <= threshold
end

-- Whether pixel x, y of `a` has the colour of a pixel around x, y in `b` (its eight neighbours).
local function near(a: snapshot.Pixels, b: snapshot.Pixels, x: integer, y: integer, threshold: number): boolean
	local r1, g1, b1, a1 = a.get(x, y)
	for ny = math.max(0, y - 1), math.min(b.height - 1, y + 1) do
		for nx = math.max(0, x - 1), math.min(b.width - 1, x + 1) do
			if (nx ~= x or ny ~= y) and close(threshold, r1, g1, b1, a1, b.get(nx, ny)) then
				return true
			end
		end
	end
	return false
end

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
	local aliased = 0
	-- with a mask, what the golden has painted is masked too: a masked element that moved left its paint there
	local m = o.mask and snapshot.MASK_COLOR
	for y = 0, actual.height - 1 do
		for x = 0, actual.width - 1 do
			local r1, g1, b1, a1 = actual.get(x, y)
			local r2, g2, b2, a2 = expected.get(x, y)
			if m and r2 == m[1] and g2 == m[2] and b2 == m[3] and a2 == m[4] then
				-- skipped
			elseif not close(threshold, r1, g1, b1, a1, r2, g2, b2, a2) then
				if o.anti_aliasing
					and near(actual, expected, x, y, threshold)
					and near(expected, actual, x, y, threshold) then
					aliased = aliased + 1
				else
					at[#at + 1] = x + y * actual.width
				end
			end
		end
	end
	local ok = #at <= allowed
	local reason: string
	if not ok then
		reason = ("%d pixels differ (%d allowed)"):format(#at, allowed)
	end
	return { ok = ok, pixels = #at, reason = reason, at = at, aliased = o.anti_aliasing and aliased or nil }
end

-- What masks paint: magenta, which a game rarely draws.
snapshot.MASK_COLOR = { 1, 0, 1, 1 }

-- The rectangles `mask` covers, given the UI marks of the frame (nil: none were taken); and the names that matched no
-- mark, which a screenshot reports rather than comparing what it meant to hide.
function snapshot.mask_rects(mask: {snapshot.Rect | string}, marks?: {snapshot.Mark}): {snapshot.Rect}, {string}
	local rects: {snapshot.Rect} = {}
	local missing: {string} = {}
	for _, m in ipairs(mask or {}) do
		if m is string then
			local found = false
			for _, mark in ipairs(marks or {}) do
				if mark.k == m or mark.s == m then
					rects[#rects + 1] = { x = mark.x, y = mark.y, w = mark.w, h = mark.h }
					found = true
				end
			end
			if not found then
				missing[#missing + 1] = m
			end
		else
			rects[#rects + 1] = m
		end
	end
	return rects, missing
end

-- Whether a mask names a UI mark, so the frame's marks must be taken.
function snapshot.needs_marks(mask: {snapshot.Rect | string}): boolean
	for _, m in ipairs(mask or {}) do
		if m is string then
			return true
		end
	end
	return false
end

-- Whether pixel x, y lies in one of `rects` (a rectangle covers the pixels its area touches).
function snapshot.covered(rects: {snapshot.Rect}, x: integer, y: integer): boolean
	for _, r in ipairs(rects) do
		if x >= math.floor(r.x) and x < math.ceil(r.x + r.w) and y >= math.floor(r.y) and y < math.ceil(r.y + r.h) then
			return true
		end
	end
	return false
end

-- `p` with `rects` painted in the mask colour.
function snapshot.masked(p: snapshot.Pixels, rects: {snapshot.Rect}): snapshot.Pixels
	if #rects == 0 then
		return p
	end
	local c = snapshot.MASK_COLOR
	return {
		width = p.width,
		height = p.height,
		get = function(x: integer, y: integer): number, number, number, number
			if snapshot.covered(rects, x, y) then
				return c[1], c[2], c[3], c[4]
			end
			return p.get(x, y)
		end,
	}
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

-- The folder name of the system LÖVE reports (love.system.getOS): "macos", "linux", "windows", or the name made safe.
function snapshot.platform(os_name: string): string
	local known: {string: string} = { ["OS X"] = "macos", Linux = "linux", Windows = "windows" }
	return known[os_name] or snapshot.slug(os_name)
end

-- Where a golden is written, and where it is looked for in order, for `file` in a spec's goldens folder `dir`
-- (`<snapshots>/<spec>`). With a `platform`, goldens go in `<snapshots>/<platform>/<spec>/`, and a missing one falls
-- back to the shared golden.
function snapshot.places(dir: string, file: string, platform?: string): string, {string}
	local shared = dir .. "/" .. file
	if not platform then
		return shared, { shared }
	end
	local parent, spec = dir:match("^(.*)/([^/]+)$")
	local own = (parent or ".") .. "/" .. platform .. "/" .. (spec or dir) .. "/" .. file
	return own, { own, shared }
end

return snapshot
