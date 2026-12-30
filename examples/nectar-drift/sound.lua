-- Every sound is made at load from a few sine waves, so the game ships no audio files: a chime for nectar, a click
-- for the menu and a short looping tune.
local sound = { muted = false, log = {} }

local RATE = 22050

-- `seconds` of sound, `voice(t)` giving each sample from -1 to 1.
local function make(seconds, voice)
	local n = math.floor(seconds * RATE)
	local data = love.sound.newSoundData(n, RATE, 16, 1)
	for i = 0, n - 1 do
		data:setSample(i, voice(i / RATE))
	end
	return data
end

local function tone(freq, t, length)
	local fade = math.max(0, 1 - t / length)
	return math.sin(2 * math.pi * freq * t) * fade * fade
end

function sound.load()
	if sound.sources then
		return
	end
	local chime = make(0.25, function(t)
		return 0.5 * tone(1320, t, 0.25) + 0.25 * tone(1980, t, 0.2)
	end)
	local click = make(0.05, function(t)
		return 0.4 * tone(660, t, 0.05)
	end)
	-- four notes, half a second each, looped
	local notes = { 392, 494, 587, 494 }
	local tune = make(2, function(t)
		local i = math.floor(t / 0.5)
		return 0.2 * tone(notes[i + 1], t - i * 0.5, 0.5)
	end)
	sound.sources = {
		chime = love.audio.newSource(chime),
		click = love.audio.newSource(click),
		tune = love.audio.newSource(tune),
	}
	sound.sources.tune:setLooping(true)
	sound.sources.tune:setVolume(0.6)
end

-- Plays a one-shot sound by name, from its start.
function sound.play(name)
	sound.log[#sound.log + 1] = name
	if sound.muted then
		return
	end
	local s = sound.sources[name]
	s:stop()
	s:play()
end

function sound.music(on)
	local tune = sound.sources.tune
	if on and not sound.muted then
		if not tune:isPlaying() then
			tune:play()
		end
	else
		tune:pause()
	end
end

function sound.set_muted(muted)
	sound.muted = muted
	if muted then
		love.audio.stop()
	end
end

return sound
