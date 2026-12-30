-- A small game for chaperone's own e2e specs and README: move the dot with the arrow keys or the d-pad, pick up the
-- coin, and the score is saved when the game closes. The greeting follows the hour of the wall clock.
local marks = require("marks")

-- chaperone takes over love.run when the command line has --e2e. It is found only when the chaperone runner put it on
-- LUA_PATH, so a build without it runs as it always does.
local found, chaperone = pcall(require, "chaperone")
if found then
	chaperone.attach(arg)
end
local function expose(name, value)
	if found then
		chaperone.expose(name, value)
	end
end

local SPEED = 120
local SAVE = "save.txt"

local game = {}
expose("game", game)
expose("marks", marks)
if found then
	require("agent").expose(expose, game)
end

local function place_coin()
	game.coin = { x = love.math.random(40, 600), y = love.math.random(80, 440) }
end

function love.load()
	game.x, game.y = 320, 240
	game.score = tonumber(love.filesystem.read(SAVE) or "") or 0
	game.loads = (game.loads or 0) + 1
	place_coin()
	game.font = game.font or love.graphics.newFont(20)
end

local function pressed(key, button)
	if love.keyboard.isDown(key) then
		return true
	end
	local pad = love.joystick.getJoysticks()[1]
	return pad ~= nil and pad:isGamepadDown(button)
end

function love.update(dt)
	local dx, dy = 0, 0
	if pressed("left", "dpleft") then dx = dx - 1 end
	if pressed("right", "dpright") then dx = dx + 1 end
	if pressed("up", "dpup") then dy = dy - 1 end
	if pressed("down", "dpdown") then dy = dy + 1 end
	game.x = math.max(10, math.min(630, game.x + dx * SPEED * dt))
	game.y = math.max(50, math.min(470, game.y + dy * SPEED * dt))
	if (game.x - game.coin.x) ^ 2 + (game.y - game.coin.y) ^ 2 < 20 ^ 2 then
		game.score = game.score + 1
		place_coin()
	end
end

function love.keypressed(key)
	if key == "space" then
		game.score = 0
	end
end

-- "Good morning" before noon, "Good afternoon" until six, "Good evening" after: from the wall clock, which a spec sets.
function game.greeting()
	local hour = tonumber(os.date("%H"))
	return hour < 12 and "Good morning" or hour < 18 and "Good afternoon" or "Good evening"
end

function love.draw()
	love.graphics.clear(0.1, 0.12, 0.16)
	love.graphics.setFont(game.font)
	love.graphics.setColor(1, 1, 1)
	local text = ("%s · score %d"):format(game.greeting(), game.score)
	love.graphics.print(text, 12, 10)
	marks.add("text", 12, 10, game.font:getWidth(text), game.font:getHeight(), text)
	love.graphics.setColor(1, 0.8, 0.2)
	love.graphics.circle("fill", game.coin.x, game.coin.y, 8)
	marks.add("coin", game.coin.x - 8, game.coin.y - 8, 16, 16)
	love.graphics.setColor(0.4, 0.8, 1)
	love.graphics.circle("fill", game.x, game.y, 10)
	marks.add("player", game.x - 10, game.y - 10, 20, 20)
end

function love.quit()
	love.filesystem.write(SAVE, tostring(game.score))
end
