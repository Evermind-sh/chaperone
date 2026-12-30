-- The virtual world an e2e run puts over LÖVE, for a host (chaperone.host): love.timer, os.time and os.date read the
-- virtual clocks, the game's key and gamepad callbacks are fed by the virtual keyboard and pad (what a spec presses),
-- love.keyboard.isDown and love.joystick report them, and love.graphics.setCanvas() with no canvas means the screen
-- canvas (with a stencil, like the window's), so the game draws offscreen. love.mouse and love.touch report the
-- virtual mouse and touchscreen (chaperone.pointer). Real input is dropped. With `--record`, each
-- input the game receives is also an event on the recording's timeline. LÖVE glue, covered by the example game's e2e
-- specs (examples/basic/e2e/).
local audio = require("chaperone.audio")
local clock = require("chaperone.clock")
local events = require("chaperone.events")
local graphics = require("chaperone.graphics")
local host = require("chaperone.host")
local input = require("chaperone.input")
local network = require("chaperone.network")
local pointer = require("chaperone.pointer")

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

-- What the virtual mouse and touchscreen send the game: its own callbacks, when it has them, with LÖVE 11.5's
-- arguments.
local function pointer_sink(): pointer.Sink
	return {
		mousemoved = function(x: number, y: number, dx: number, dy: number, istouch: boolean)
			if love.mousemoved then
				love.mousemoved(x, y, dx, dy, istouch)
			end
		end,
		mousepressed = function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
			if love.mousepressed then
				love.mousepressed(x, y, button, istouch, presses)
			end
		end,
		mousereleased = function(x: number, y: number, button: integer, istouch: boolean, presses: integer)
			if love.mousereleased then
				love.mousereleased(x, y, button, istouch, presses)
			end
		end,
		wheelmoved = function(x: number, y: number)
			if love.wheelmoved then
				love.wheelmoved(x, y)
			end
		end,
		touchpressed = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
			if love.touchpressed then
				love.touchpressed(id, x, y, dx, dy, pressure)
			end
		end,
		touchmoved = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
			if love.touchmoved then
				love.touchmoved(id, x, y, dx, dy, pressure)
			end
		end,
		touchreleased = function(id: any, x: number, y: number, dx: number, dy: number, pressure: number)
			if love.touchreleased then
				love.touchreleased(id, x, y, dx, dy, pressure)
			end
		end,
	}
end

-- The mouse and touchscreen's events on the recording's timeline, as each reaches the game.
local function record_pointer(h: host.Host, sink: pointer.Sink)
	local raw = sink as {string: function(...: any)}
	local KINDS: {string: {string}} = {
		mousemoved = { "mouse_move", "x", "y", "dx", "dy", "touch" },
		mousepressed = { "mouse_down", "x", "y", "button", "touch", "presses" },
		mousereleased = { "mouse_up", "x", "y", "button", "touch", "presses" },
		wheelmoved = { "wheel", "x", "y" },
		touchpressed = { "touch_down", "id", "x", "y", "dx", "dy", "pressure" },
		touchmoved = { "touch_move", "id", "x", "y", "dx", "dy", "pressure" },
		touchreleased = { "touch_up", "id", "x", "y", "dx", "dy", "pressure" },
	}
	for name, fields in pairs(KINDS) do
		local real = raw[name]
		raw[name] = function(...: any)
			local rec = h.rec
			if rec then
				local event: {string: any} = {}
				for i = 2, #fields do
					local v = select(i - 1, ...)
					event[fields[i]] = fields[i] == "id" and tostring(v) or v
				end
				rec:event(fields[1], event)
			end
			real(...)
		end
	end
end

-- love.mouse and love.touch, answered from the virtual mouse and touchscreen.
local function install_pointer(h: host.Host)
	local m, touch = h.mouse, h.touch
	local mouse = love.mouse as {string: any}
	mouse.getPosition = function(): number, number
		return m.x, m.y
	end
	mouse.getX = function(): number
		return m.x
	end
	mouse.getY = function(): number
		return m.y
	end
	-- moving the pointer from the game reports the motion, as SDL's warp does
	mouse.setPosition = function(x: number, y: number)
		m:move(x, y)
	end
	mouse.setX = function(x: number)
		m:move(x, m.y)
	end
	mouse.setY = function(y: number)
		m:move(m.x, y)
	end
	mouse.isDown = function(...: integer): boolean
		return m:is_down(...)
	end
	mouse.getRelativeMode = function(): boolean
		return m.relative
	end
	mouse.setRelativeMode = function(on: boolean)
		m.relative = on
	end
	mouse.isVisible = function(): boolean
		return m.visible
	end
	mouse.setVisible = function(on: boolean)
		m.visible = on
	end
	mouse.isGrabbed = function(): boolean
		return m.grabbed
	end
	mouse.setGrabbed = function(on: boolean)
		m.grabbed = on
	end
	local lt = love.touch as {string: any}
	lt.getTouches = function(): {any}
		local ids: {any} = {}
		for i, t in ipairs(touch.touches) do
			ids[i] = t.id
		end
		return ids
	end
	lt.getPosition = function(id: any): number, number
		local t = touch:find(id)
		if not t then
			error("Invalid active touch ID: " .. tostring(id), 2)
		end
		return t.x, t.y
	end
	lt.getPressure = function(id: any): number
		local t = touch:find(id)
		if not t then
			error("Invalid active touch ID: " .. tostring(id), 2)
		end
		return t.pressure
	end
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
	-- the frame's dt, as LÖVE's step returns the time since the last: a game's own loop reads it there
	timer.step = function(): number
		return h.frame_dt
	end
	timer.sleep = function() end
	local os_ = os as {string: any}
	os_.time = clock.os_time(c)
	os_.date = clock.os_date(c, h.real_date)
end

-- love.event on the game's own queue (chaperone.events): what the game pushes, and its quit, reach it on the next
-- frame.
local function install_events(h: host.Host)
	local ev = love.event as {string: any}
	for name, f in pairs(events.functions(h.events)) do
		ev[name] = f
	end
end

-- love.audio on a virtual mixer (chaperone.audio): Sources play on the virtual clock, silently, and every sound the
-- game starts is logged (and on the recording's timeline).
local function install_audio(h: host.Host)
	local c = h.clock
	local mixer = audio.mixer(function(): number
		return c.mono
	end, function(what: any): audio.Info
		local data = what as love.sound.SoundData
		if type(what) ~= "string" and (what as {string: any}).getSampleRate then
			-- a SoundData or Decoder knows its own length
			return {
				duration = data:getDuration(),
				rate = data:getSampleRate(),
				channels = math.floor(data:getChannelCount()),
			}
		end
		local ok, decoder = pcall(love.sound.newDecoder, what as string)
		if not ok then
			return {}
		end
		local d = decoder as love.sound.Decoder
		local info: audio.Info = {
			duration = d:getDuration(),
			rate = d:getSampleRate(),
			channels = math.floor(d:getChannelCount()),
		}
		d:release()
		return info
	end)
	mixer.on_play = function(p: audio.Play)
		if h.rec then
			h.rec:event("sound", { name = audio.describe(p, mixer), looping = p.looping, volume = p.volume })
		end
	end
	h.mixer = mixer
	local la = love.audio as {string: any}
	la.newSource = function(what: any, kind?: string): audio.Source
		return mixer:source(what, kind or "static")
	end
	la.newQueueableSource = function(): audio.Source
		return mixer:source(nil, "queue")
	end
	la.play = function(...: any): boolean
		return mixer:play(...)
	end
	la.stop = function(...: any)
		mixer:stop(...)
	end
	la.pause = function(...: any): {audio.Source}
		return mixer:pause(...)
	end
	la.getActiveSourceCount = function(): integer
		return mixer:active()
	end
	la.setVolume = function(v: number)
		mixer.volume = v
	end
	la.getVolume = function(): number
		return mixer.volume
	end
end

-- Puts the virtual world over LÖVE and sets the host's `keyboard`, `pad` and `joystick`.
function virtual.install(h: host.Host)
	install_clocks(h)
	install_events(h)
	if h.cfg.audio ~= false then
		install_audio(h)
	end
	local routes = h.cfg.network
	if routes ~= false then
		local c = h.clock
		local given: {string: network.Route} = {}
		if routes is {string: network.Route} then
			given = routes
		end
		h.net = network.install(package.loaded as {string: any}, given, function(): number
			return c.wall
		end)
	end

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
	local psink = pointer_sink()
	if h.o.record then
		record_pointer(h, psink)
	end
	h.mouse = pointer.mouse(psink, step, h.dt, function(): number
		return h.clock.mono
	end)
	h.touch = pointer.touchscreen(psink, step, h.mouse)
	install_pointer(h)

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
	-- the game's own loop presents each frame it draws: that ends the frame on the screen canvas (chaperone.host)
	local real_present = h.real_present
	gfx.present = function()
		if h.stepping then
			host.presented(h)
		else
			real_present()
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
