-- One round: the moth drifts around a garden of flowers laid out from a seed and drinks their nectar before time runs
-- out. Pure logic over a fixed step, with no drawing or input of its own.
local garden = { WIDTH = 480, HEIGHT = 320, TOP = 40, SPEED = 140, ROUND = 30, FLOWERS = 7, REACH = 18 }

-- A garden laid out from `seed`: the same seed gives the same flowers.
function garden.new(seed)
	local rng = love.math.newRandomGenerator(seed)
	local g = { seed = seed, moth = { x = 240, y = 180 }, flowers = {}, score = 0, time_left = garden.ROUND }
	for i = 1, garden.FLOWERS do
		g.flowers[i] = {
			x = rng:random(30, garden.WIDTH - 30),
			y = rng:random(garden.TOP + 30, garden.HEIGHT - 30),
			hue = rng:random(1, 3),
			nectar = 3,
			rest = 0,
		}
	end
	return g
end

-- Moves the moth by the direction `dx`, `dy` (each -1..1) or towards the point `to` (the pointer), drinks from any
-- flower in reach and counts the time down. `on_drink` is called for each sip. Returns true once the round is over.
function garden.update(g, dt, dx, dy, to, on_drink)
	if g.time_left <= 0 then
		return true
	end
	local m = g.moth
	if to then
		dx, dy = to.x - m.x, to.y - m.y
		if dx * dx + dy * dy < 4 then
			dx, dy = 0, 0
		end
	end
	local length = math.sqrt(dx * dx + dy * dy)
	if length > 0 then
		-- never past the pointer it follows
		local step = to and math.min(garden.SPEED * dt, length) or garden.SPEED * dt
		m.x = math.max(10, math.min(garden.WIDTH - 10, m.x + dx / length * step))
		m.y = math.max(garden.TOP + 10, math.min(garden.HEIGHT - 10, m.y + dy / length * step))
	end
	for _, f in ipairs(g.flowers) do
		f.rest = math.max(0, f.rest - dt)
		if f.nectar > 0 and f.rest == 0 and (f.x - m.x) ^ 2 + (f.y - m.y) ^ 2 < garden.REACH ^ 2 then
			f.nectar = f.nectar - 1
			f.rest = 0.5
			g.score = g.score + 1
			if on_drink then
				on_drink(f)
			end
		end
	end
	g.time_left = math.max(0, g.time_left - dt)
	return g.time_left <= 0
end

return garden
