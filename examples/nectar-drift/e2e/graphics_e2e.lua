-- Graphics: the screen has the window's stencil and depth buffers, a frame that raised leaves nothing behind, and
-- screenshots can mask what changes from run to run.
local chaperone = require("chaperone")

-- The title's large text: Mesa on Linux blends three of its edge pixels to colours a Mac's GPU draws nowhere near them
local TEXT = { max_diff_pixels = 4 }

local NIGHT = { year = 2026, month = 5, day = 20, hour = 23 }

-- Replaces love.draw with `draw(real)` for one frame, as a game's bug would, and puts it back.
local function with_draw(t, draw)
	local real = love.draw
	love.draw = function()
		draw(real)
	end
	local ok, err = pcall(t.frames, t, 1)
	love.draw = real
	return ok, err
end

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("the night garden cuts its lantern out of the dark with a stencil", function(t)
		t.clock:set(NIGHT)
		t.keyboard:press("return")
		t:frames(1)
		t:screenshot("lantern")
	end)

	s:test("a golden kept per system, for drawing that differs between them", function(t)
		t.clock:set(NIGHT)
		t.keyboard:press("return")
		t:frames(1)
		-- __snapshots__/<macos|linux|windows>/graphics_e2e/lantern-here.png
		t:screenshot("lantern here", { platform = true })
	end)

	s:test("a game that keeps getCanvas() and sets it back still has the stencil", function(t)
		t.clock:set(NIGHT)
		t.keyboard:press("return")
		local own = love.graphics.newCanvas(8, 8)
		local seen
		local ok, err = with_draw(t, function(real)
			seen = love.graphics.getCanvas()
			love.graphics.setCanvas({ own, stencil = true })
			love.graphics.stencil(function()
				love.graphics.rectangle("fill", 0, 0, 4, 4)
			end)
			love.graphics.setCanvas(seen)
			real()
		end)
		t:expect(err):to_be_nil()
		t:expect(ok):to_be(true)
		t:expect(seen):to_be_nil()
		t:screenshot("lantern")
	end)

	s:test("the screen has a depth buffer when love.conf asks for one", function(t)
		local ok, err = with_draw(t, function(real)
			real()
			love.graphics.setDepthMode("less", true)
			love.graphics.rectangle("fill", 0, 0, 1, 1)
			love.graphics.setDepthMode()
		end)
		t:expect(err):to_be_nil()
		t:expect(ok):to_be(true)
	end)

	s:test("an error inside love.draw leaves no state behind", function(t)
		t:frames(1)
		t:screenshot("menu", TEXT)
		local own = love.graphics.newCanvas(16, 16)
		local ok = with_draw(t, function(real)
			love.graphics.push("all")
			love.graphics.push()
			love.graphics.setColor(1, 0, 0)
			love.graphics.setScissor(0, 0, 40, 40)
			love.graphics.translate(100, 100)
			love.graphics.setCanvas(own)
			error("a bug in the game's drawing")
		end)
		t:expect(ok):to_be(false)
		t:frames(1)
		t:expect(love.graphics.getStackDepth()):to_be(0)
		t:screenshot("menu", TEXT)
	end)

	s:test("the next test draws as usual after one that raised in love.update", function(t)
		local real = love.update
		love.update = function()
			love.graphics.setCanvas(love.graphics.newCanvas(4, 4))
			love.graphics.setColor(0, 0, 1)
			love.graphics.push()
			error("a bug while baking a canvas")
		end
		local ok = pcall(t.frames, t, 1)
		love.update = real
		t:expect(ok):to_be(false)
		t:frames(1)
		t:screenshot("menu", TEXT)
	end)

	s:test("masks hide what moves: rectangles and UI marks", function(t)
		-- daytime, as the config starts: at night the lantern would move with the moth
		t.clock:set({ year = 2026, month = 5, day = 20, hour = 10 })
		t.keyboard:press("return")
		local game = t:get("game")
		-- the moth and the clock change between the two; everything else stays
		local opts = { mask = { "moth", { x = 350, y = 0, w = 80, h = 38 } }, anti_aliasing = true }
		t:screenshot("masked", opts)
		t.keyboard:hold("left", 0.5)
		t:advance(2)
		t:expect(game.round.moth.x):to_be_close_to(170, 0.01)
		t:screenshot("masked", opts)
	end)

	s:test("a mask naming no mark on the frame fails the screenshot", function(t)
		t:frames(1)
		local ok, err = pcall(t.screenshot, t, "nothing", { mask = { "dragon" } })
		t:expect(ok):to_be(false)
		t:expect(err.message):to_match("masks dragon, which the frame drew no mark of")
	end)
end)
