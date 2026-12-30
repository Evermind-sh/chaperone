-- Where the UI drew each frame, for recordings (chaperone's config.marks): the game's own module, so nothing of
-- chaperone ships with the game. Off unless a recording turns it on, so a normal frame pays one test per element.
local marks = { on = false }
local rects = {}

function marks.transform(x, y)
	return x, y
end

-- Notes that a `kind` element covered x, y, w, h in the current drawing coordinates.
function marks.add(kind, x, y, w, h, text)
	if not marks.on then
		return
	end
	local x0, y0 = marks.transform(x, y)
	local x1, y1 = marks.transform(x + w, y + h)
	rects[#rects + 1] = { k = kind, x = math.min(x0, x1), y = math.min(y0, y1), w = math.abs(x1 - x0), h = math.abs(y1 - y0), s = text }
end

-- This frame's marks, and starts the next frame's.
function marks.take()
	local out = rects
	rects = {}
	return out
end

return marks
