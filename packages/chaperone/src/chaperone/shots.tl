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
	local file = snapshot.slug(name) .. ".png"
	local golden = o.snapshots .. "/" .. file
	local img = h.screen:newImageData()
	if o.update_snapshots then
		files.write(golden, shots.png(img))
		return
	end
	local prefix = o.out .. "/" .. snapshot.slug(o.spec) .. "-" .. snapshot.slug(name)
	-- with --save-screenshots the frame is kept for review and compared with nothing: another GPU differs from the
	-- goldens by a few pixels, so only the machine that records them judges pixels
	if o.save_screenshots then
		files.write(prefix .. ".png", shots.png(img))
		return
	end
	local bytes = files.read(golden)
	if not bytes then
		files.write(prefix .. "-actual.png", shots.png(img))
		expect.fail(("no golden %s yet; run with --update-snapshots to record it"):format(golden))
	end
	local expected = love.image.newImageData(love.filesystem.newFileData(bytes, file))
	local d = snapshot.compare(shots.pixels(img), shots.pixels(expected), opts)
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
		expect.fail(("screenshot %q: %s (see %s-*.png)"):format(name, d.reason, prefix))
	end
end

return shots
