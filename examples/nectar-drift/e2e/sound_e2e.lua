-- Sound on chaperone's virtual love.audio: silent, on the virtual clock, and logged for t:sounds() and
-- t:expect_sound().
local chaperone = require("chaperone")

-- What a failed call raised: a failed expectation's message, or the error itself.
local function message(err)
	return type(err) == "table" and err.message or tostring(err)
end

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("the tune starts with the menu, looping and quieter than the rest", function(t)
		local tune = t:get("sound").sources.tune
		local play = t:expect_sound(tune)
		t:expect(play.looping):to_be(true)
		t:expect(play.volume):to_be(0.6)
		-- two seconds long, so three seconds in it is a second into its second time through
		t:advance(3)
		t:expect(tune:isPlaying()):to_be(true)
		t:expect(tune:tell()):to_be_close_to(1, 0.05)
	end)

	s:test("a click plays when the selection moves, and stops on its own", function(t)
		local click = t:get("sound").sources.click
		t.keyboard:press("down")
		t:expect_sound(click)
		t:expect(click:getDuration()):to_be_close_to(0.05, 0.001)
		t:frames(4)
		t:expect(click:isPlaying()):to_be(false)
	end)

	s:test("starting a round pauses the tune", function(t)
		local sources = t:get("sound").sources
		t.keyboard:press("return")
		t:expect(sources.tune:isPlaying()):to_be(false)
		local sounds = t:sounds()
		t:expect(#sounds):to_be(2)
		t:expect(sounds[1].source):to_be(sources.tune)
		t:expect(sounds[2].source):to_be(sources.click)
	end)

	s:test("muting stops every sound", function(t)
		t.keyboard:press("m")
		t:expect(love.audio.getActiveSourceCount()):to_be(0)
	end)

	s:test("expect_sound fails naming the sounds that did play", function(t)
		local ok, err = pcall(t.expect_sound, t, "fanfare", 0.1)
		t:expect(ok):to_be(false)
		t:expect(message(err)):to_match('no sound "fanfare" played within 0%.1%d* s %(played: source #3%)')
	end)
end)
