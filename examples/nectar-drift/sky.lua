-- The sky follows the wall clock: day from 06:00, dusk from 17:00, night from 20:00 until morning.
local sky = {}

function sky.phase(hour)
	if hour >= 6 and hour < 17 then
		return "day"
	elseif hour >= 17 and hour < 20 then
		return "dusk"
	end
	return "night"
end

-- The current phase, read from os.date (which an e2e run's virtual clock drives).
function sky.now()
	return sky.phase(tonumber(os.date("%H")))
end

sky.colors = {
	day = { 0.55, 0.78, 0.62 },
	dusk = { 0.62, 0.45, 0.52 },
	night = { 0.08, 0.1, 0.2 },
}

sky.greetings = {
	day = "The garden is awake",
	dusk = "The garden is closing",
	night = "The garden sleeps",
}

return sky
