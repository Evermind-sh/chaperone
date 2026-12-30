-- chaperone.pointer: the virtual mouse and touchscreen, with a sink that writes down every event and a stepper that
-- writes down every frame.
local assert = require("luassert")
local pointer = require("chaperone.pointer")

local record Rig
	log: {string}
	mouse: pointer.Mouse
	touch: pointer.Touchscreen
	now: number
end

local function rig(): Rig
	local r: Rig = { log = {}, now = 0 }
	local function add(s: string)
		r.log[#r.log + 1] = s
	end
	local function flag(istouch: boolean): string
		return istouch and " touch" or ""
	end
	local sink: pointer.Sink = {
		mousemoved = function(x: number, y: number, dx: number, dy: number, istouch: boolean)
			add(("moved %g %g %g %g%s"):format(x, y, dx, dy, flag(istouch)))
		end,
		mousepressed = function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
			add(("pressed %g %g %d x%d%s"):format(x, y, button, presses, flag(istouch)))
		end,
		mousereleased = function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
			add(("released %g %g %d x%d%s"):format(x, y, button, presses, flag(istouch)))
		end,
		wheelmoved = function(x: number, y: number)
			add(("wheel %g %g"):format(x, y))
		end,
		touchpressed = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
			add(("touch %s %g %g %g %g %g"):format(tostring(id), x, y, dx, dy, pressure))
		end,
		touchmoved = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
			add(("touchmoved %s %g %g %g %g %g"):format(tostring(id), x, y, dx, dy, pressure))
		end,
		touchreleased = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
			add(("lift %s %g %g %g %g %g"):format(tostring(id), x, y, dx, dy, pressure))
		end,
	}
	local function step(n: integer)
		for _ = 1, n do
			r.now = r.now + 0.25
			add("frame")
		end
	end
	r.mouse = pointer.mouse(sink, step, 0.25, function(): number
		return r.now
	end)
	r.touch = pointer.touchscreen(sink, step, r.mouse)
	return r
end

describe("pointer.mouse", function()
	it("moves, clicks and reports what is held", function()
		local r = rig()
		r.mouse:click(10, 20)
		r.mouse:click(10, 20, 2)
		r.mouse:move(10, 20)
		assert.is_false(r.mouse:is_down(1, 2))
		r.mouse:down(3)
		r.mouse:down(3)
		assert.is_true(r.mouse:is_down(1, 3))
		r.mouse:up(2)
		assert.are.same({
			"moved 10 20 10 20",
			"pressed 10 20 1 x1",
			"frame",
			"released 10 20 1 x1",
			"pressed 10 20 2 x1",
			"frame",
			"released 10 20 2 x1",
			"pressed 10 20 3 x1",
		}, r.log)
	end)

	it("counts a double click within half a second and 32 pixels", function()
		local r = rig()
		r.mouse:click(0, 0)
		r.mouse:click(30, 0)
		r.mouse:click(100, 0)
		r.now = r.now + 1
		r.mouse:click(100, 0)
		r.mouse:down(1, 5)
		r.mouse:up(1, 7)
		local presses: {string} = {}
		for _, line in ipairs(r.log) do
			presses[#presses + 1] = line:match("^pressed .* (x%d+)") or line:match("^released .* (x%d+)")
		end
		assert.are.same({ "x1", "x1", "x2", "x2", "x1", "x1", "x1", "x1", "x5", "x7" }, presses)
	end)

	it("drags over the frames that cover its time", function()
		local r = rig()
		r.mouse:drag(0, 0, 40, 20, 0.5)
		assert.are.same({
			-- already at 0, 0: no motion
			"pressed 0 0 1 x1",
			"frame",
			"moved 20 10 20 10",
			"frame",
			"moved 40 20 20 10",
			"frame",
			"released 40 20 1 x1",
		}, r.log)
		local quick = rig()
		quick.mouse:drag(0, 0, 8, 0, nil, 2)
		assert.are.same("pressed 0 0 2 x1", quick.log[1])
	end)

	it("reports motion only, the pointer staying put, in relative mode", function()
		local r = rig()
		r.mouse:move_by(3, 4)
		r.mouse.relative = true
		r.mouse:move_by(5, -1)
		r.mouse:motion(1, 2, 0.5, 0.5)
		assert.are.same({ "moved 3 4 3 4", "moved 3 4 5 -1", "moved 1 2 0.5 0.5" }, r.log)
	end)

	it("turns the wheel and lets go of everything", function()
		local r = rig()
		r.mouse:wheel(0, 1)
		r.mouse:down(2)
		r.mouse:down(1)
		r.mouse:release_all()
		assert.are.same(
			{ "wheel 0 1", "pressed 0 0 2 x1", "pressed 0 0 1 x1", "released 0 0 1 x1", "released 0 0 2 x1" },
			r.log
		)
		assert.is_false(r.mouse:is_down(1, 2))
	end)
end)

describe("pointer.touchscreen", function()
	it("tracks fingers in order, with their pressure, and drives the mouse with the first", function()
		local r = rig()
		r.touch:down("a", 10, 10, 0.5)
		r.touch:down("b", 50, 50)
		r.touch:move("b", 60, 55)
		r.touch:move("a", 12, 10, 0.75)
		assert.are.same({ "a", "b" }, { r.touch.touches[1].id, r.touch.touches[2].id })
		assert.are.equal(0.75, r.touch:find("a").pressure)
		assert.is_nil(r.touch:find("c"))
		r.touch:up("a")
		r.touch:up("b")
		assert.are.same({
			"touch a 10 10 0 0 0.5",
			"moved 10 10 10 10 touch",
			"pressed 10 10 1 x1 touch",
			"touch b 50 50 0 0 1",
			"touchmoved b 60 55 10 5 1",
			"touchmoved a 12 10 2 0 0.75",
			"moved 12 10 2 0 touch",
			"lift a 12 10 0 0 0.75",
			"released 12 10 1 x1 touch",
			"lift b 60 55 0 0 1",
		}, r.log)
		-- the mouse's own events after a touch are no longer flagged
		r.mouse:move(0, 0)
		assert.are.equal("moved 0 0 -12 -10", r.log[#r.log])
	end)

	it("taps for one frame, each tap a new finger", function()
		local r = rig()
		r.touch.mouse_events = false
		r.touch:tap(5, 5)
		r.touch:tap(5, 5)
		assert.are.same({
			"touch tap1 5 5 0 0 1",
			"frame",
			"lift tap1 5 5 0 0 1",
			"touch tap2 5 5 0 0 1",
			"frame",
			"lift tap2 5 5 0 0 1",
		}, r.log)
	end)

	it("refuses a finger twice, one that isn't down, and one without an id", function()
		local r = rig()
		r.touch:down(1, 0, 0)
		assert.has_error(function()
			r.touch:down(1, 0, 0)
		end, "touch 1 is already down")
		assert.has_error(function()
			r.touch:move(2, 0, 0)
		end, "no touch 2 is down")
		assert.has_error(function()
			r.touch:up(2)
		end, "no touch 2 is down")
		assert.has_error(function()
			r.touch:down(nil, 0, 0)
		end, "a touch needs an id")
	end)

	it("lifts every finger", function()
		local r = rig()
		r.touch:down(1, 0, 0)
		r.touch:down(2, 1, 1)
		r.touch:release_all()
		assert.are.same({}, r.touch.touches)
		assert.is_false(r.mouse:is_down(1))
	end)
end)
