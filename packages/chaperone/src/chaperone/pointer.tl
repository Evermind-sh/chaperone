-- The virtual mouse and touchscreen. Like chaperone.input's keyboard and gamepad, they keep what is held and where
-- (for love.mouse and love.touch, which the driver answers from them) and send events to a Sink, the game's own
-- callbacks with the arguments LÖVE 11.5 passes. Anything that has to last frames steps through the `step` function
-- they are given, so this module never touches love.* and busted runs it with a fake stepper.
--
-- As SDL does on a desktop, the first finger on the touchscreen also moves and presses the mouse's left button, with
-- `istouch` true, so a game that only reads the mouse can be tapped. A game that handles touches itself ignores mouse
-- events whose `istouch` is set.
local record pointer
	-- Where events go: love.mousemoved, love.mousepressed and the rest, when the game defines them.
	record Sink
		mousemoved: function(x: number, y: number, dx: number, dy: number, istouch: boolean)
		mousepressed: function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
		mousereleased: function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
		wheelmoved: function(x: number, y: number)
		touchpressed: function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
		touchmoved: function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
		touchreleased: function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
	end

	-- Advances the game `n` frames.
	type Step = function(n: integer)

	record Mouse
		-- Where the pointer is, in window pixels.
		x: number
		y: number
		-- Buttons held, 1 the left, 2 the right, 3 the middle.
		held: {integer: boolean}
		-- love.mouse.setRelativeMode: the pointer stays put and motion arrives only as dx, dy.
		relative: boolean
		-- love.mouse.setVisible and setGrabbed, kept so the game reads back what it set.
		visible: boolean
		grabbed: boolean
		-- The last press, for counting a double click's `presses`.
		last_press: Press
		-- Set while the touchscreen's first finger drives the mouse: its events carry `istouch`.
		touch: boolean

		-- Moves the pointer to x, y (love.mousemoved, unless it is there already).
		move: function(self: Mouse, x: number, y: number)
		-- Moves it by dx, dy: in relative mode only the motion is reported, and the pointer stays put.
		move_by: function(self: Mouse, dx: number, dy: number)
		-- One motion event exactly as given, the pointer ending at x, y (a replayed event).
		motion: function(self: Mouse, x: number, y: number, dx: number, dy: number)
		-- Presses `button` (default 1) where the pointer is; `presses` overrides the double-click count.
		down: function(self: Mouse, button?: integer, presses?: integer)
		up: function(self: Mouse, button?: integer, presses?: integer)
		-- Moves to x, y, presses `button` for one frame and lets go.
		click: function(self: Mouse, x: number, y: number, button?: integer)
		-- Moves to x1, y1, presses `button`, moves to x2, y2 over `seconds` of game time (default 0.25), lets go.
		drag: function(self: Mouse, x1: number, y1: number, x2: number, y2: number, seconds?: number, button?: integer)
		-- Turns the wheel: y up (positive) or down, x right or left.
		wheel: function(self: Mouse, dx: number, dy: number)
		is_down: function(self: Mouse, ...: integer): boolean
		release_all: function(self: Mouse)
	end

	record Press
		button: integer
		at: number
		x: number
		y: number
		count: integer
	end

	-- One finger on the touchscreen.
	record Touch
		id: any
		x: number
		y: number
		pressure: number
	end

	record Touchscreen
		-- Fingers down, in the order they went down (love.touch.getTouches).
		touches: {Touch}
		-- Whether the first finger also drives the mouse, as SDL does (default true).
		mouse_events: boolean

		down: function(self: Touchscreen, id: any, x: number, y: number, pressure?: number)
		move: function(self: Touchscreen, id: any, x: number, y: number, pressure?: number)
		up: function(self: Touchscreen, id: any)
		-- A finger down at x, y for one frame, then up.
		tap: function(self: Touchscreen, x: number, y: number)
		-- The finger `id`, or nil.
		find: function(self: Touchscreen, id: any): Touch
		release_all: function(self: Touchscreen)
	end
end

-- SDL's double click: the same button again within half a second and 32 pixels.
local DOUBLE_TIME = 0.5
local DOUBLE_RADIUS = 32

local function frames_for(seconds: number, dt: number): integer
	return math.max(1, math.floor(seconds / dt + 0.5))
end

-- A mouse sending to `sink`, stepping with `step` at `dt` seconds a frame; `now` is the game's time, for double
-- clicks.
function pointer.mouse(sink: pointer.Sink, step: pointer.Step, dt: number, now: function(): number): pointer.Mouse
	local m: pointer.Mouse = {
		x = 0,
		y = 0,
		held = {},
		relative = false,
		visible = true,
		grabbed = false,
		touch = false,
	}
	function m:motion(x: number, y: number, dx: number, dy: number)
		self.x, self.y = x, y
		sink.mousemoved(x, y, dx, dy, self.touch)
	end
	function m:move(x: number, y: number)
		if x ~= self.x or y ~= self.y then
			self:motion(x, y, x - self.x, y - self.y)
		end
	end
	function m:move_by(dx: number, dy: number)
		if self.relative then
			sink.mousemoved(self.x, self.y, dx, dy, self.touch)
		else
			self:motion(self.x + dx, self.y + dy, dx, dy)
		end
	end
	function m:down(button?: integer, presses?: integer)
		local b = button or 1
		if self.held[b] then
			return
		end
		local last = self.last_press
		local count = 1
		local t = now()
		if last
			and last.button == b
			and t - last.at <= DOUBLE_TIME
			and math.abs(self.x - last.x) <= DOUBLE_RADIUS
			and math.abs(self.y - last.y) <= DOUBLE_RADIUS then
			count = last.count + 1
		end
		count = presses or count
		self.last_press = { button = b, at = t, x = self.x, y = self.y, count = count }
		self.held[b] = true
		sink.mousepressed(self.x, self.y, b, self.touch, count)
	end
	function m:up(button?: integer, presses?: integer)
		local b = button or 1
		if not self.held[b] then
			return
		end
		self.held[b] = nil
		local last = self.last_press
		sink.mousereleased(self.x, self.y, b, self.touch, presses or (last and last.button == b and last.count or 1))
	end
	function m:click(x: number, y: number, button?: integer)
		self:move(x, y)
		self:down(button)
		step(1)
		self:up(button)
	end
	function m:drag(x1: number, y1: number, x2: number, y2: number, seconds?: number, button?: integer)
		self:move(x1, y1)
		self:down(button)
		local n = frames_for(seconds or 0.25, dt)
		for i = 1, n do
			step(1)
			self:move(x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n)
		end
		step(1)
		self:up(button)
	end
	function m:wheel(dx: number, dy: number)
		sink.wheelmoved(dx, dy)
	end
	function m:is_down(...: integer): boolean
		for i = 1, select("#", ...) do
			if self.held[(select(i, ...))] then
				return true
			end
		end
		return false
	end
	function m:release_all()
		local buttons: {integer} = {}
		for b in pairs(self.held) do
			buttons[#buttons + 1] = b
		end
		table.sort(buttons)
		for _, b in ipairs(buttons) do
			self:up(b)
		end
	end
	return m
end

-- A touchscreen sending to `sink`, stepping with `step`; its first finger also drives `mouse` (pointer.mouse).
function pointer.touchscreen(sink: pointer.Sink, step: pointer.Step, mouse: pointer.Mouse): pointer.Touchscreen
	local s: pointer.Touchscreen = { touches = {}, mouse_events = true }
	local function primary(self: pointer.Touchscreen, f: function(m: pointer.Mouse))
		if self.mouse_events then
			mouse.touch = true
			f(mouse)
			mouse.touch = false
		end
	end
	function s:find(id: any): pointer.Touch
		for _, t in ipairs(self.touches) do
			if t.id == id then
				return t
			end
		end
		return nil
	end
	function s:down(id: any, x: number, y: number, pressure?: number)
		assert(id ~= nil, "a touch needs an id")
		assert(not self:find(id), "touch " .. tostring(id) .. " is already down")
		local t: pointer.Touch = { id = id, x = x, y = y, pressure = pressure or 1 }
		self.touches[#self.touches + 1] = t
		sink.touchpressed(id, x, y, 0, 0, t.pressure)
		if #self.touches == 1 then
			primary(self, function(m: pointer.Mouse)
				m:move(x, y)
				m:down(1)
			end)
		end
	end
	function s:move(id: any, x: number, y: number, pressure?: number)
		local t = assert(self:find(id), "no touch " .. tostring(id) .. " is down")
		local dx, dy = x - t.x, y - t.y
		t.x, t.y, t.pressure = x, y, pressure or t.pressure
		sink.touchmoved(id, x, y, dx, dy, t.pressure)
		if self.touches[1] == t then
			primary(self, function(m: pointer.Mouse)
				m:move(x, y)
			end)
		end
	end
	function s:up(id: any)
		local t = assert(self:find(id), "no touch " .. tostring(id) .. " is down")
		local first = self.touches[1] == t
		for i, other in ipairs(self.touches) do
			if other == t then
				table.remove(self.touches, i)
				break
			end
		end
		sink.touchreleased(id, t.x, t.y, 0, 0, t.pressure)
		if first then
			primary(self, function(m: pointer.Mouse)
				m:up(1)
			end)
		end
	end
	local taps = 0
	function s:tap(x: number, y: number)
		taps = taps + 1
		local id = "tap" .. taps
		self:down(id, x, y)
		step(1)
		self:up(id)
	end
	function s:release_all()
		while #self.touches > 0 do
			self:up(self.touches[#self.touches].id)
		end
	end
	return s
end

return pointer
