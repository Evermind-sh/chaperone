-- The virtual world an e2e run puts over LÖVE, for a host (chaperone.host): love.timer, os.time and os.date read the
-- virtual clocks, the game's key and gamepad callbacks are fed by the virtual keyboard and pad (what a spec presses),
-- love.keyboard.isDown and love.joystick report them, and love.graphics.setCanvas() with no canvas means the screen
-- canvas (with a stencil, like the window's), so the game draws offscreen. Real input is dropped. With `--record`, each
-- input the game receives is also an event on the recording's timeline. LÖVE glue, covered by the example game's e2e
-- specs (examples/basic/e2e/).
local clock = require("chaperone.clock")
local graphics = require("chaperone.graphics")
local host = require("chaperone.host")
local input = require("chaperone.input")

local record virtual
end

local type KeyConstant = love.keyboard.KeyConstant
local type Scancode = love.keyboard.Scancode
local type GamepadButton = love.joystick.GamepadButton
local type GamepadAxis = love.joystick.GamepadAxis
local type Joystick = love.joystick.Joystick

-- A joystick that reports the virtual gamepad.
local function virtual_joystick(pad: input.Gamepad): Joystick
	local j = {
		getName = function(): string
			return "e2e gamepad"
		end,
		getID = function(): integer, integer
			return 1, 1
		end,
		isConnected = function(): boolean
			return true
		end,
		isGamepad = function(): boolean
			return true
		end,
		isGamepadDown = function(_: any, ...: string): boolean
			return pad:is_down(...)
		end,
		getGamepadAxis = function(_: any, axis: string): number
			return pad:get_axis(axis)
		end,
		getAxisCount = function(): integer
			return 0
		end,
		getButtonCount = function(): integer
			return 0
		end,
		isDown = function(): boolean
			return false
		end,
		isVibrationSupported = function(): boolean
			return false
		end,
		setVibration = function(): boolean
			return false
		end,
	}
	return j as Joystick
end

-- What the virtual keyboard and pad send the game: its own callbacks, when it has them.
local function input_sink(h: host.Host): input.Sink
	return {
		keypressed = function(key: string, scancode: string, isrepeat: boolean)
			if love.keypressed then
				love.keypressed(key as KeyConstant, scancode as Scancode, isrepeat)
			end
		end,
		keyreleased = function(key: string, scancode: string)
			if love.keyreleased then
				love.keyreleased(key as KeyConstant, scancode as Scancode)
			end
		end,
		textinput = function(text: string)
			if love.textinput then
				love.textinput(text)
			end
		end,
		gamepadpressed = function(button: string)
			if love.gamepadpressed then
				love.gamepadpressed(h.joystick, button as GamepadButton)
			end
		end,
		gamepadreleased = function(button: string)
			if love.gamepadreleased then
				love.gamepadreleased(h.joystick, button as GamepadButton)
			end
		end,
		gamepadaxis = function(axis: string, value: number)
			if love.gamepadaxis then
				love.gamepadaxis(h.joystick, axis as GamepadAxis, value)
			end
		end,
	}
end

-- Wraps each of `sink`'s functions so what reaches the game is also an event on the recording (once it has started).
local function record_inputs(h: host.Host, sink: input.Sink)
	local raw_sink = sink as {string: function(...: any)}
	local KINDS: {string: string} = {
		keypressed = "key",
		keyreleased = "key_up",
		textinput = "text",
		gamepadpressed = "button",
		gamepadreleased = "button_up",
		gamepadaxis = "axis",
	}
	for name, kind in pairs(KINDS) do
		local real = raw_sink[name]
		raw_sink[name] = function(a: any, b: any, ...: any)
			local rec = h.rec
			if rec then
				if kind == "axis" then
					rec:event(kind, { axis = a, value = b })
				else
					rec:event(kind, { key = a })
				end
			end
			real(a, b, ...)
		end
	end
end

-- love.timer, os.time and os.date on the host's virtual clocks.
local function install_clocks(h: host.Host)
	local c = h.clock
	local dt = h.dt
	local timer = love.timer as {string: any}
	timer.getTime = function(): number
		return c.mono
	end
	timer.getDelta = function(): number
		return h.frame_dt
	end
	timer.getFPS = function(): number
		return 1 / dt
	end
	timer.step = function(): number
		return dt
	end
	timer.sleep = function() end
	local os_ = os as {string: any}
	os_.time = clock.os_time(c)
	os_.date = clock.os_date(c, h.real_date)
end

-- Puts the virtual world over LÖVE and sets the host's `keyboard`, `pad` and `joystick`.
function virtual.install(h: host.Host)
	install_clocks(h)

	local sink = input_sink(h)
	if h.o.record then
		record_inputs(h, sink)
	end
	-- input steps frames through the host's loop
	local function step(n: integer)
		host.frames(h, n)
	end
	h.keyboard = input.keyboard(sink, step, h.dt)
	h.pad = input.gamepad(sink, step, h.dt)
	h.joystick = virtual_joystick(h.pad)

	local keyboard, joystick = h.keyboard, h.joystick
	local kb = love.keyboard as {string: any}
	kb.isDown = function(...: string): boolean
		return keyboard:is_down(...)
	end
	kb.isScancodeDown = function(...: string): boolean
		return keyboard:is_down(...)
	end
	local js = love.joystick as {string: any}
	js.getJoysticks = function(): {Joystick}
		return { joystick }
	end
	js.getJoystickCount = function(): integer
		return 1
	end

	-- love.graphics.setCanvas() means the screen canvas, with its stencil and depth; a canvas of the game's own, in
	-- any of setCanvas's forms, passes straight through. getCanvas answers nil for the screen, as LÖVE does.
	local real_set_canvas, real_get_canvas = h.real_set_canvas, h.real_get_canvas
	local gfx = love.graphics as {string: any}
	gfx.setCanvas = function(...: any)
		if h.direct then
			real_set_canvas(...)
		elseif graphics.means_screen(h.screen, ...) then
			real_set_canvas(h.screen_target)
		else
			real_set_canvas(...)
		end
	end
	gfx.getCanvas = function(...: any): any...
		if h.direct then
			return real_get_canvas()
		end
		if graphics.is_screen(h.screen, real_get_canvas()) then
			return nil
		end
		return (real_get_canvas as function(...: any): any...)(...)
	end
end

return virtual
