-- chaperone.audio: Sources on a virtual clock that make no sound, and the log of every sound started.
local assert = require("luassert")
local audio = require("chaperone.audio")

-- A mixer on a clock the spec moves, where "long.ogg" is 2 seconds at 100 samples a second, stereo, and anything
-- else unknown.
local function new_mixer(): audio.Mixer, function(number)
	local now = 0.0
	local m = audio.mixer(function(): number
		return now
	end, function(what: any): audio.Info
		if what == "sfx/long.ogg" then
			return { duration = 2, rate = 100, channels = 2 }
		end
		return nil
	end)
	return m, function(seconds: number)
		now = now + seconds
	end
end

describe("audio sources", function()
	it("play on the clock, stop at their end, and loop when asked", function()
		local m, wait = new_mixer()
		local s = m:source("sfx/long.ogg", "static")
		assert.equal("sfx/long.ogg", s.name)
		assert.is_false(s:isPlaying())
		assert.is_true(s:play())
		assert.is_true(s:play())
		wait(0.5)
		assert.equal(0.5, s:tell())
		assert.equal(50, s:tell("samples"))
		wait(2)
		assert.is_false(s:isPlaying())
		assert.equal(0, s:tell())
		s:setLooping(true)
		assert.is_true(s:isLooping())
		s:play()
		wait(2.5)
		assert.is_true(s:isPlaying())
		assert.equal(0.5, s:tell())
		-- turning looping off mid-play keeps its place, then runs to the end
		s:setLooping(false)
		wait(1.4)
		assert.is_true(s:isPlaying())
		wait(0.2)
		assert.is_false(s:isPlaying())
		assert.equal(2, #m.plays)
	end)

	it("pause, resume where they were, seek and change pitch", function()
		local m, wait = new_mixer()
		local s = m:source("sfx/long.ogg", "stream")
		s:play()
		wait(0.5)
		s:pause()
		s:pause()
		wait(5)
		assert.equal(0.5, s:tell())
		s:play()
		assert.is_true(m.plays[2].resumed)
		s:setPitch(2)
		assert.equal(2, s:getPitch())
		wait(0.25)
		assert.equal(1, s:tell())
		s:seek(10, "samples")
		assert.equal(0.1, s:tell())
		s:seek(0.3)
		assert.equal(0.3, s:tell())
		s:setPitch(1)
		s:stop()
		assert.equal(0, s:tell())
		s:setPitch(1)
		assert.equal("stream", s:getType())
	end)

	it("report what they were made of, and what is unknown", function()
		local m = new_mixer()
		local s = m:source("sfx/long.ogg", "static")
		assert.equal(2, s:getDuration())
		assert.equal(200, s:getDuration("samples"))
		assert.equal(2, s:getChannelCount())
		local unknown = m:source({}, "static")
		assert.is_nil(unknown.name)
		assert.equal(-1, unknown:getDuration())
		assert.equal(1, unknown:getChannelCount())
		unknown:play()
		assert.is_true(unknown:isPlaying())
		assert.equal(44100, unknown:tell("samples") + 44100)
	end)

	it("take a file's name from a File or FileData", function()
		local m = new_mixer()
		local file = {
			getFilename = function(): string
				return "music/theme.ogg"
			end,
		}
		local nameless = {
			getFilename = function(): string
				return ""
			end,
		}
		local broken = {
			getFilename = function(): string
				error("released")
			end,
		}
		assert.equal("music/theme.ogg", m:source(file, "stream").name)
		assert.is_nil(m:source(nameless, "stream").name)
		assert.is_nil(m:source(broken, "stream").name)
		assert.is_nil(m:source(42, "static").name)
	end)

	it("keep volume, settings for every other setter, and clone them", function()
		local m = new_mixer()
		local s = m:source("sfx/long.ogg", "static")
		s:setVolume(0.5)
		assert.equal(0.5, s:getVolume())
		local raw = s as {string: function(...: any): any...}
		raw.setPosition(s, 1, 2, 3)
		assert.same({ 1, 2, 3 }, { raw.getPosition(s) })
		assert.same({}, { raw.getVelocity(s) })
		raw.setRelative(s, true)
		assert.is_true((raw.isRelative(s)) as boolean)
		assert.is_nil((s as {any: any})[1])
		assert.is_nil((s as {string: any}).unknown)
		s:setLooping(true)
		local c = s:clone()
		assert.equal(0.5, c:getVolume())
		assert.is_true(c:isLooping())
		assert.same({ 1, 2, 3 }, { (c as {string: function(...: any): any...}).getPosition(c) })
		assert.is_false(c:isPlaying())
		assert.is_true(s:queue("data"))
		assert.equal(8, s:getFreeBufferCount())
		assert.equal("Source", s:type())
		assert.is_true(s:typeOf("Source"))
		assert.is_true(s:typeOf("Object"))
		assert.is_false(s:typeOf("Image"))
		s:play()
		assert.is_true(s:release())
		assert.is_false(s:isPlaying())
	end)
end)

describe("audio mixer", function()
	it("plays, stops and pauses Sources given alone or in lists, and counts the active", function()
		local m = new_mixer()
		local logged: {audio.Play} = {}
		m.on_play = function(p: audio.Play)
			logged[#logged + 1] = p
		end
		local a = m:source("a.ogg", "static")
		local b = m:source("b.ogg", "static")
		local c = m:source("c.ogg", "static")
		m.volume = 0.5
		a:setVolume(0.5)
		assert.is_true(m:play(a, { b, c }, "not a source"))
		assert.equal(3, m:active())
		assert.equal(0.25, logged[1].volume)
		assert.equal(3, #logged)
		m:stop(a)
		assert.equal(2, m:active())
		assert.same({ b }, m:pause({ b }))
		assert.same({ c }, m:pause())
		assert.equal(0, m:active())
		m:play(a)
		m:stop()
		assert.equal(0, m:active())
	end)

	it("matches a play by its Source or its file's name, and names it for a message", function()
		local m = new_mixer()
		local named = m:source("sfx/chime.ogg", "static")
		local made = m:source({}, "static")
		named:play()
		made:play()
		local p, q = m.plays[1], m.plays[2]
		assert.is_true(audio.matches(p, named))
		assert.is_true(audio.matches(p, "sfx/chime.ogg"))
		assert.is_true(audio.matches(p, "chime.ogg"))
		assert.is_true(audio.matches(p, "chime"))
		assert.is_false(audio.matches(p, "click"))
		assert.is_false(audio.matches(p, made))
		assert.is_false(audio.matches(q, "chime"))
		assert.is_true(audio.matches(q, made))
		assert.equal("sfx/chime.ogg", audio.describe(p, m))
		assert.equal("source #2", audio.describe(q, m))
		local other = new_mixer()
		assert.equal("a source", audio.describe(q, other))
	end)
end)
