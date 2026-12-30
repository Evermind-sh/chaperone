-- Nectar Drift, a small game made up to put every part of chaperone to work: a moth drifts around a garden drinking
-- nectar before the round's 30 seconds run out. A menu, a round and a results screen; keyboard, gamepad, mouse and
-- touch; a save file; flowers laid out from a seed; a sky that follows the wall clock, with a stencilled lantern at
-- night; generated sounds and music; a daily garden fetched over HTTP that falls back to the date offline; and its own
-- fixed-step main loop (loop.lua).
local found, chaperone = pcall(require, "chaperone")
if found then
	chaperone.attach(arg)
end
local function expose(name, value)
	if found then
		chaperone.expose(name, value)
	end
end

local garden = require("garden")
local loop = require("loop")
local marks = require("marks")
local online = require("online")
local save = require("save")
local sky = require("sky")
local sound = require("sound")

local game = {}
expose("game", game)
expose("marks", marks)
expose("sound", sound)
expose("loop", loop)

local MENU = { "play", "daily", "quit" }
local LABELS = { play = "Play", daily = "Daily garden", quit = "Quit" }
local CONTINUE = { x = 150, y = 262, w = 180, h = 30 }
local MUTE = { x = 440, y = 6, w = 32, h = 26 }
local DEADZONE = 0.25

local function menu_button(i)
	return { x = 150, y = 120 + (i - 1) * 42, w = 180, h = 30 }
end

local function inside(r, x, y)
	return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

function love.load()
	game.data = save.read()
	game.screen = "menu"
	game.selected = 1
	game.round = nil
	game.daily = nil
	game.entry = nil
	game.new_best = false
	game.paused = false
	game.status = ""
	game.time = 0
	game.font = game.font or love.graphics.newFont(16)
	game.big = game.big or love.graphics.newFont(32)
	sound.load()
	sound.log = {}
	sound.set_muted(game.data.muted)
	sound.music(true)
end

local function start(daily)
	local seed
	if daily then
		local date = os.date("%Y-%m-%d")
		local from_server
		seed, game.status, from_server = online.daily(date)
		game.daily = { date = date, online = from_server }
		if not from_server then
			game.status = "Offline: today's garden grows from the date"
		end
	else
		game.daily = nil
		game.status = ""
		seed = love.math.random(1, 2 ^ 30)
	end
	game.round = garden.new(seed)
	game.screen = "play"
	game.paused = false
	game.data.plays = game.data.plays + 1
	sound.play("click")
	sound.music(false)
end

local function finish()
	local score = game.round.score
	game.screen = "results"
	game.new_best = score > game.data.best
	if game.new_best then
		game.data.best = score
		game.entry = ""
	end
	save.write(game.data)
	sound.music(true)
end

-- Leaves the results: a daily score goes to the server, then back to the menu.
local function close_results()
	if game.daily then
		game.daily.sent = online.submit(game.daily.date, game.data.name, game.round.score)
		game.status = game.daily.sent and "Score sent" or "Offline: score not sent"
	end
	game.screen = "menu"
	sound.play("click")
end

local function choose(i)
	game.selected = i
	local item = MENU[i]
	if item == "quit" then
		love.event.quit()
	else
		start(item == "daily")
	end
end

-- What every input becomes: up, down, confirm, back or mute.
local function act(action)
	if action == "mute" then
		game.data.muted = not game.data.muted
		sound.set_muted(game.data.muted)
		sound.music(game.screen ~= "play")
		save.write(game.data)
	elseif game.screen == "menu" then
		if action == "up" or action == "down" then
			game.selected = (game.selected - 1 + (action == "up" and -1 or 1)) % #MENU + 1
			sound.play("click")
		elseif action == "confirm" then
			choose(game.selected)
		end
	elseif game.screen == "play" then
		if action == "back" and game.paused then
			game.screen = "menu"
			sound.music(true)
		elseif action == "back" then
			game.paused = true
		elseif action == "confirm" and game.paused then
			game.paused = false
		end
	elseif game.screen == "results" then
		if game.entry then
			if action == "confirm" and #game.entry > 0 then
				game.data.name = game.entry
				game.entry = nil
				save.write(game.data)
			end
		elseif action == "confirm" then
			close_results()
		end
	end
end

local KEYS = {
	up = "up",
	w = "up",
	down = "down",
	s = "down",
	["return"] = "confirm",
	kpenter = "confirm",
	space = "confirm",
	escape = "back",
	m = "mute",
}

function love.keypressed(key)
	if game.entry then
		-- typing initials: letters are text, not commands
		if key == "backspace" then
			game.entry = game.entry:sub(1, -2)
		elseif key == "return" or key == "kpenter" then
			act("confirm")
		end
		return
	end
	if key == "f5" then
		-- starts the game over from its first line, as a player who changed a setting that needs it would
		love.event.quit("restart")
	elseif KEYS[key] then
		act(KEYS[key])
	end
end

function love.textinput(text)
	if game.entry and #game.entry < 3 and text:match("^%a$") then
		game.entry = game.entry .. text:upper()
	end
end

local BUTTONS = { dpup = "up", dpdown = "down", a = "confirm", start = "confirm", b = "back", back = "back", y = "mute" }

function love.gamepadpressed(_, button)
	if BUTTONS[button] then
		act(BUTTONS[button])
	end
end

-- A click or a tap at x, y.
local function point(x, y)
	if inside(MUTE, x, y) then
		act("mute")
	elseif game.screen == "menu" then
		for i = 1, #MENU do
			if inside(menu_button(i), x, y) then
				choose(i)
				return
			end
		end
	elseif game.screen == "results" and not game.entry and inside(CONTINUE, x, y) then
		act("confirm")
	elseif game.screen == "play" and game.paused then
		act("confirm")
	end
end

function love.mousepressed(x, y, button, istouch)
	-- a touch also arrives as love.touchpressed
	if button == 1 and not istouch then
		point(x, y)
	end
end

function love.touchpressed(_, x, y)
	point(x, y)
end

function love.mousemoved(x, y)
	if game.screen == "menu" then
		for i = 1, #MENU do
			if inside(menu_button(i), x, y) then
				game.selected = i
			end
		end
	end
end

function love.wheelmoved(_, y)
	if game.screen == "menu" and y ~= 0 then
		act(y > 0 and "up" or "down")
	end
end

function love.focus(focused)
	if not focused and game.screen == "play" then
		game.paused = true
	end
end

-- The direction the keys, the d-pad and the left stick push the moth, and the point a held mouse button or finger
-- pulls it to.
local function steering()
	local dx, dy = 0, 0
	local kb = love.keyboard
	if kb.isDown("left", "a") then dx = dx - 1 end
	if kb.isDown("right", "d") then dx = dx + 1 end
	if kb.isDown("up", "w") then dy = dy - 1 end
	if kb.isDown("down", "s") then dy = dy + 1 end
	local pad = love.joystick.getJoysticks()[1]
	if pad and pad:isGamepad() then
		if pad:isGamepadDown("dpleft") then dx = dx - 1 end
		if pad:isGamepadDown("dpright") then dx = dx + 1 end
		if pad:isGamepadDown("dpup") then dy = dy - 1 end
		if pad:isGamepadDown("dpdown") then dy = dy + 1 end
		local sx, sy = pad:getGamepadAxis("leftx"), pad:getGamepadAxis("lefty")
		if math.abs(sx) > DEADZONE then dx = dx + sx end
		if math.abs(sy) > DEADZONE then dy = dy + sy end
	end
	local touches = love.touch.getTouches()
	if #touches > 0 then
		local x, y = love.touch.getPosition(touches[1])
		return dx, dy, { x = x, y = y }
	elseif love.mouse.isDown(1) then
		local x, y = love.mouse.getPosition()
		return dx, dy, { x = x, y = y }
	end
	return dx, dy, nil
end

function love.update(dt)
	game.time = game.time + dt
	if game.screen ~= "play" or game.paused then
		return
	end
	local dx, dy, to = steering()
	if garden.update(game.round, dt, dx, dy, to, function()
		sound.play("chime")
	end) then
		finish()
	end
end

local PETALS = {
	{ 0.95, 0.55, 0.7 },
	{ 0.98, 0.85, 0.35 },
	{ 0.65, 0.6, 0.95 },
}

local function centered(text, y, font)
	font = font or game.font
	love.graphics.setFont(font)
	local x = math.floor((480 - font:getWidth(text)) / 2)
	love.graphics.print(text, x, y)
	marks.add("text", x, y, font:getWidth(text), font:getHeight(), text)
end

local function button(r, label, lit)
	love.graphics.setColor(lit and { 1, 0.95, 0.75 } or { 0.95, 0.95, 0.9, 0.7 })
	love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 6)
	love.graphics.setColor(0.2, 0.15, 0.25)
	love.graphics.setFont(game.font)
	love.graphics.print(label, r.x + math.floor((r.w - game.font:getWidth(label)) / 2), r.y + 6)
	marks.add("button", r.x, r.y, r.w, r.h, label)
end

local function draw_flower(f)
	local petal = PETALS[f.hue]
	local fade = f.nectar > 0 and 1 or 0.35
	love.graphics.setColor(petal[1], petal[2], petal[3], fade)
	for i = 0, 4 do
		local a = i * math.pi * 2 / 5
		love.graphics.circle("fill", f.x + math.cos(a) * 7, f.y + math.sin(a) * 7, 6)
	end
	love.graphics.setColor(0.95, 0.75, 0.2, fade)
	love.graphics.circle("fill", f.x, f.y, 4 + f.nectar)
	marks.add("flower", f.x - 13, f.y - 13, 26, 26)
end

local function draw_moth(m)
	local flap = math.abs(math.sin(game.time * 10)) * 6 + 4
	love.graphics.setColor(0.92, 0.9, 0.82)
	love.graphics.ellipse("fill", m.x - 7, m.y, flap, 8)
	love.graphics.ellipse("fill", m.x + 7, m.y, flap, 8)
	love.graphics.setColor(0.45, 0.35, 0.3)
	love.graphics.ellipse("fill", m.x, m.y, 3, 7)
	marks.add("moth", m.x - 14, m.y - 9, 28, 18)
end

-- At night only a circle of lantern light around the moth shows the garden: the dark is drawn everywhere the stencil
-- (the circle) is not.
local function draw_lantern(m)
	love.graphics.stencil(function()
		love.graphics.circle("fill", m.x, m.y, 56)
	end, "replace", 1)
	love.graphics.setStencilTest("equal", 0)
	love.graphics.setColor(0.02, 0.02, 0.06, 0.9)
	love.graphics.rectangle("fill", 0, 0, 480, 320)
	love.graphics.setStencilTest()
end

local function draw_menu(phase)
	love.graphics.setColor(0.2, 0.15, 0.25)
	if phase == "night" then
		love.graphics.setColor(0.9, 0.9, 1)
	end
	centered("Nectar Drift", 24, game.big)
	centered(sky.greetings[phase], 70)
	for i, item in ipairs(MENU) do
		button(menu_button(i), LABELS[item], i == game.selected)
	end
	love.graphics.setColor(0.2, 0.15, 0.25)
	if phase == "night" then
		love.graphics.setColor(0.9, 0.9, 1)
	end
	love.graphics.setFont(game.font)
	love.graphics.print(("Best %d"):format(game.data.best), 12, 292)
	if game.status ~= "" then
		centered(game.status, 254)
	end
end

local function draw_play(phase)
	local r = game.round
	for _, f in ipairs(r.flowers) do
		draw_flower(f)
	end
	draw_moth(r.moth)
	if phase == "night" then
		draw_lantern(r.moth)
	end
	love.graphics.setColor(0.1, 0.08, 0.12, 0.6)
	love.graphics.rectangle("fill", 0, 0, 480, 38)
	love.graphics.setColor(1, 1, 1)
	love.graphics.setFont(game.font)
	love.graphics.print(("Nectar %d"):format(r.score), 12, 10)
	local clock = ("%d s"):format(math.ceil(r.time_left))
	love.graphics.print(clock, 400 - game.font:getWidth(clock), 10)
	marks.add("score", 12, 10, 100, game.font:getHeight(), tostring(r.score))
	if game.paused then
		love.graphics.setColor(0, 0, 0, 0.6)
		love.graphics.rectangle("fill", 0, 0, 480, 320)
		love.graphics.setColor(1, 1, 1)
		centered("Paused", 120, game.big)
		centered("Return to go on, escape for the menu", 170)
	end
end

local function draw_results()
	love.graphics.setColor(0.2, 0.15, 0.25)
	centered("Round over", 40, game.big)
	centered(("Nectar %d   Best %d"):format(game.round.score, game.data.best), 100)
	if game.entry then
		centered("A new best! Type your initials", 160)
		centered(game.entry .. ("_"):rep(3 - #game.entry), 190, game.big)
	else
		if game.data.name ~= "" then
			centered("Best by " .. game.data.name, 160)
		end
		button(CONTINUE, "Continue", true)
	end
end

local function draw_mute()
	local r = MUTE
	love.graphics.setColor(0.1, 0.08, 0.12, 0.5)
	love.graphics.rectangle("fill", r.x, r.y, r.w, r.h, 4)
	love.graphics.setColor(1, 1, 1)
	love.graphics.polygon("fill", r.x + 6, r.y + 10, r.x + 11, r.y + 10, r.x + 17, r.y + 5, r.x + 17, r.y + 21,
		r.x + 11, r.y + 16, r.x + 6, r.y + 16)
	if game.data.muted then
		love.graphics.setLineWidth(2)
		love.graphics.line(r.x + 20, r.y + 9, r.x + 27, r.y + 17)
		love.graphics.line(r.x + 27, r.y + 9, r.x + 20, r.y + 17)
	else
		love.graphics.arc("line", "open", r.x + 18, r.y + 13, 7, -0.9, 0.9)
	end
	marks.add("button", r.x, r.y, r.w, r.h, game.data.muted and "unmute" or "mute")
end

function love.draw()
	local phase = sky.now()
	love.graphics.clear(sky.colors[phase])
	if game.screen == "menu" then
		draw_menu(phase)
	elseif game.screen == "play" then
		draw_play(phase)
	else
		draw_results()
	end
	draw_mute()
end

-- Closing the window mid-round pauses it rather than losing it: the quit is aborted, and closing again quits.
function love.quit()
	if game.screen == "play" and not game.paused then
		game.paused = true
		return true
	end
	save.write(game.data)
	return false
end

-- The game steps on its own fixed-step loop, unless the command line says --variable-step. An e2e run steps this loop
-- too, a frame at a time on its virtual clock.
if not loop.variable(arg) then
	love.run = loop.run
end
