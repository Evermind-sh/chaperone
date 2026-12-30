-- Screenshots for e2e runs: the screen canvas as pixels (for `chaperone.snapshot`'s comparison) and as PNG bytes, and
-- `t:screenshot` itself, which compares the screen with its golden, writes it as the new golden, or saves it for
-- review. LÖVE glue (it reads the screen canvas and decodes goldens), covered by the example game's e2e specs
-- (examples/basic/e2e/).
local expect = require("chaperone.expect")
local files = require("chaperone.files")
local host = require("chaperone.host")
local snapshot = require("chaperone.snapshot")

local record shots
end

local type ImageData = love.image.ImageData

-- ImageData:encode's overloads include encode(outFile), which a format string would match first
local type Encode = function(self: ImageData, format: love.image.ImageFormat): love.filesystem.FileData

-- `img` for snapshot.compare.
function shots.pixels(img: ImageData): snapshot.Pixels
	return {
		width = math.floor(img:getWidth()),
		height = math.floor(img:getHeight()),
		get = function(x: integer, y: integer): number, number, number, number
			return img:getPixel(x, y)
		end,
	}
end

-- `img` as PNG bytes.
function shots.png(img: ImageData): string
	return (img.encode as Encode)(img, "png"):getString()
end

-- Paints `rects` into `img` in the mask colour, so a golden holds no trace of what a mask hides.
local function paint(img: ImageData, rects: {snapshot.Rect})
	local c = snapshot.MASK_COLOR
	local w, h = math.floor(img:getWidth()), math.floor(img:getHeight())
	for _, r in ipairs(rects) do
		for y = math.max(0, math.floor(r.y)), math.min(h, math.ceil(r.y + r.h)) - 1 do
			for x = math.max(0, math.floor(r.x)), math.min(w, math.ceil(r.x + r.w)) - 1 do
				img:setPixel(x, y, c[1], c[2], c[3], c[4])
			end
		end
	end
end

-- The UI marks the current frame draws (config.marks), for `what` (to name in the error when the config has none):
-- the frame is drawn again with marks on, which changes no game state, and its marks are taken.
function shots.frame_marks(h: host.Host, what: string): {snapshot.Mark}
	local m = h.cfg.marks
	if not m then
		expect.fail(what .. " needs UI marks, and the config names no marks module")
	end
	local on, transform = m.on, m.transform
	m.on, m.transform = true, love.graphics.transformPoint
	m.take()
	host.render(h)
	local marks = m.take() as {snapshot.Mark}
	m.on, m.transform = on, transform
	return marks
end

-- The rectangles `mask` covers on the current frame.
local function mask_rects(h: host.Host, name: string, mask: {snapshot.Rect | string}): {snapshot.Rect}
	if not mask then
		return {}
	end
	local marks: {snapshot.Mark}
	if snapshot.needs_marks(mask) then
		marks = shots.frame_marks(h, ("screenshot %q masks UI marks, which"):format(name))
	end
	local rects, missing = snapshot.mask_rects(mask, marks)
	if #missing > 0 then
		expect.fail(
			("screenshot %q masks %s, which the frame drew no mark of"):format(name, table.concat(missing, ", "))
		)
	end
	return rects
end

-- `t:screenshot(name, opts)`: compares the screen with the golden `<name>.png`, or writes it (`--update-snapshots`).
function shots.take(h: host.Host, name: string, opts?: snapshot.Options)
	local o = h.o
	if h.rec then
		h.rec:event("screenshot", { name = name })
	end
	assert(o.snapshots and o.out, "screenshots need --snapshots and --out")
	-- with `--skip-draw` the screen still holds the frame before this one, so draw it now: the same state every
	-- frame drawn would have captured
	if not h.drawn then
		host.draw(h)
	end
	local rects = mask_rects(h, name, opts and opts.mask)
	local file = snapshot.slug(name) .. ".png"
	local per_platform = h.cfg.platform_snapshots
	if opts and opts.platform ~= nil then
		per_platform = opts.platform
	end
	local platform = per_platform and snapshot.platform(love.system.getOS()) or nil
	local write_to, read_from = snapshot.places(o.snapshots, file, platform)
	local img = h.screen:newImageData()
	paint(img, rects)
	if o.update_snapshots then
		files.mkdir((write_to:match("^(.*)/[^/]*$")))
		files.write(write_to, shots.png(img))
		return
	end
	local prefix = o.out .. "/" .. snapshot.slug(o.spec) .. "-" .. snapshot.slug(name)
	-- with --save-screenshots the frame is kept for review and compared with nothing: another GPU differs from the
	-- goldens by a few pixels, so only the machine that records them judges pixels
	if o.save_screenshots then
		files.write(prefix .. ".png", shots.png(img))
		return
	end
	local bytes: string
	local golden: string
	for _, path in ipairs(read_from) do
		bytes = files.read(path)
		if bytes then
			golden = path
			break
		end
	end
	if not bytes then
		files.write(prefix .. "-actual.png", shots.png(img))
		expect.fail(("no golden %s yet; run with --update-snapshots to record it"):format(write_to))
	end
	local expected = love.image.newImageData(love.filesystem.newFileData(bytes, file))
	-- the golden is painted again, so a mask added after it was recorded still hides what it covers
	local d = snapshot.compare(shots.pixels(img), snapshot.masked(shots.pixels(expected), rects), opts)
	if not d.ok then
		files.write(prefix .. "-actual.png", shots.png(img))
		if #d.at > 0 then
			local out = love.image.newImageData(img:getWidth(), img:getHeight())
			snapshot.draw_diff(
				shots.pixels(img),
				d,
				function(x: integer, y: integer, r: number, g: number, b: number, a: number)
					out:setPixel(x, y, r, g, b, a)
				end
			)
			files.write(prefix .. "-diff.png", shots.png(out))
		end
		expect.fail(("screenshot %q: %s against %s (see %s-*.png)"):format(name, d.reason, golden, prefix))
	end
end

return shots
