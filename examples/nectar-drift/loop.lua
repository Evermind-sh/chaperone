-- The game's own main loop, in place of LÖVE's default: the garden steps at a fixed 1/120 s however fast frames come,
-- with the time left over carried into the next frame. Drawing happens once a frame. `--variable-step` on the command
-- line keeps LÖVE's default loop instead.
local loop = { STEP = 1 / 120, steps = 0, frames = 0 }

function loop.run()
	if love.load then
		love.load(love.arg.parseGameArguments(arg), arg)
	end
	if love.timer then
		love.timer.step()
	end
	local carried = 0
	return function()
		if love.event then
			love.event.pump()
			for name, a, b, c, d, e, f in love.event.poll() do
				if name == "quit" then
					if not love.quit or not love.quit() then
						return a or 0
					end
				end
				love.handlers[name](a, b, c, d, e, f)
			end
		end
		-- a frame longer than a quarter second (a breakpoint, a dragged window) is not caught up on
		carried = math.min(carried + (love.timer and love.timer.step() or 0), 0.25)
		while carried >= loop.STEP do
			if love.update then
				love.update(loop.STEP)
			end
			carried = carried - loop.STEP
			loop.steps = loop.steps + 1
		end
		loop.frames = loop.frames + 1
		if love.graphics and love.graphics.isActive() then
			love.graphics.origin()
			love.graphics.clear(love.graphics.getBackgroundColor())
			if love.draw then
				love.draw()
			end
			love.graphics.present()
		end
		if love.timer then
			love.timer.sleep(0.001)
		end
	end
end

-- Whether the command line `argv` asks for LÖVE's default loop.
function loop.variable(argv)
	for _, a in ipairs(argv or {}) do
		if a == "--variable-step" then
			return true
		end
	end
	return false
end

return loop
