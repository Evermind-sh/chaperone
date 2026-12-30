-- Virtual keyboard and gamepad. They keep what is held (for `love.keyboard.isDown` and the virtual joystick the
-- driver installs) and send events to a Sink (the game's love callbacks). Actions that need the game to see a key held
-- for a while step frames through the `step` function they are given, so this module never touches love.* and runs in
-- specs with a fake stepper.
local record input
	-- Where events go (the driver forwards each to the matching love callback, if the game defines it).
	record Sink
		keypressed: function(key: string, scancode: string, isrepeat: boolean)
		keyreleased: function(key: string, scancode: string)
		textinput: function(text: string)
		gamepadpressed: function(button: string)
		gamepadreleased: function(button: string)
		gamepadaxis: function(axis: string, value: number)
	end

	-- Advances the game `n` frames.
	type Step = function(n: integer)

	record Keyboard
		held: {string: boolean}
		down: function(self: Keyboard, key: string)
		up: function(self: Keyboard, key: string)
		-- Down for one frame, then up.
		press: function(self: Keyboard, key: string)
		-- Down for `seconds` of game time (at least one frame), then up.
		hold: function(self: Keyboard, key: string, seconds: number)
		-- One `textinput` per character, a frame after each.
		type: function(self: Keyboard, text: string)
		-- One `textinput` of all of `text`, stepping nothing (a replayed event).
		input: function(self: Keyboard, text: string)
		is_down: function(self: Keyboard, ...: string): boolean
		-- Releases everything held (between tests).
		release_all: function(self: Keyboard)
	end

	record Gamepad
		held: {string: boolean}
		axes: {string: number}
		down: function(self: Gamepad, button: string)
		up: function(self: Gamepad, button: string)
		press: function(self: Gamepad, button: string)
		hold: function(self: Gamepad, button: string, seconds: number)
		-- Sets an axis (leftx, lefty, rightx, righty, triggerleft, triggerright) to -1..1; it stays until changed.
		axis: function(self: Gamepad, name: string, value: number)
		is_down: function(self: Gamepad, ...: string): boolean
		get_axis: function(self: Gamepad, name: string): number
		release_all: function(self: Gamepad)
	end
end

local function frames_for(seconds: number, dt: number): integer
	return math.max(1, math.floor(seconds / dt + 0.5))
end

local function any_held(held: {string: boolean}, ...: string): boolean
	for i = 1, select("#", ...) do
		if held[(select(i, ...))] then
			return true
		end
	end
	return false
end

-- A keyboard sending to `sink`, stepping with `step` at `dt` seconds a frame.
function input.keyboard(sink: input.Sink, step: input.Step, dt: number): input.Keyboard
	local k: input.Keyboard = { held = {} }
	function k:down(key: string)
		local isrepeat = self.held[key] == true
		self.held[key] = true
		sink.keypressed(key, key, isrepeat)
	end
	function k:up(key: string)
		if self.held[key] then
			self.held[key] = nil
			sink.keyreleased(key, key)
		end
	end
	function k:press(key: string)
		self:down(key)
		step(1)
		self:up(key)
	end
	function k:hold(key: string, seconds: number)
		self:down(key)
		step(frames_for(seconds, dt))
		self:up(key)
	end
	function k:type(text: string)
		for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
			sink.textinput(ch)
			step(1)
		end
	end
	function k:input(text: string)
		sink.textinput(text)
	end
	function k:is_down(...: string): boolean
		return any_held(self.held, ...)
	end
	function k:release_all()
		local keys: {string} = {}
		for key in pairs(self.held) do
			keys[#keys + 1] = key
		end
		table.sort(keys)
		for _, key in ipairs(keys) do
			self:up(key)
		end
	end
	return k
end

-- A gamepad sending to `sink`, stepping with `step` at `dt` seconds a frame.
function input.gamepad(sink: input.Sink, step: input.Step, dt: number): input.Gamepad
	local g: input.Gamepad = { held = {}, axes = {} }
	function g:down(button: string)
		if not self.held[button] then
			self.held[button] = true
			sink.gamepadpressed(button)
		end
	end
	function g:up(button: string)
		if self.held[button] then
			self.held[button] = nil
			sink.gamepadreleased(button)
		end
	end
	function g:press(button: string)
		self:down(button)
		step(1)
		self:up(button)
	end
	function g:hold(button: string, seconds: number)
		self:down(button)
		step(frames_for(seconds, dt))
		self:up(button)
	end
	function g:axis(name: string, value: number)
		local v = math.max(-1, math.min(1, value))
		if (self.axes[name] or 0) ~= v then
			self.axes[name] = v ~= 0 and v or nil
			sink.gamepadaxis(name, v)
		end
	end
	function g:is_down(...: string): boolean
		return any_held(self.held, ...)
	end
	function g:get_axis(name: string): number
		return self.axes[name] or 0
	end
	function g:release_all()
		local buttons: {string} = {}
		for b in pairs(self.held) do
			buttons[#buttons + 1] = b
		end
		table.sort(buttons)
		for _, b in ipairs(buttons) do
			self:up(b)
		end
		local axes: {string} = {}
		for a in pairs(self.axes) do
			axes[#axes + 1] = a
		end
		table.sort(axes)
		for _, a in ipairs(axes) do
			self:axis(a, 0)
		end
	end
	return g
end

return input
