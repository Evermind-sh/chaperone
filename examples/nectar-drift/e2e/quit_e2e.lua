-- Quitting: the menu's Quit, F5's restart, and closing the window, which love.quit can turn down mid-round.
local chaperone = require("chaperone")

-- What a failed call raised: a failed expectation's message, or the error itself.
local function message(err)
	return type(err) == "table" and err.message or tostring(err)
end

-- The menu's Quit, chosen with the keys: up from Play wraps round to it.
local function choose_quit(t)
	t.keyboard:press("up")
	t.keyboard:press("return")
end

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset()
	end)

	s:test("Quit in the menu quits with exit status 0, saving first", function(t)
		t:expect(t:read_save("save.txt")):to_be_nil()
		choose_quit(t)
		t:expect_quit(0)
		t:expect(t:read_save("save.txt")):to_match("plays=0")
	end)

	s:test("F5 restarts the game", function(t)
		t.keyboard:press("f5")
		t:expect_quit("restart")
	end)

	s:test("closing the window mid-round pauses it first, and closing it again quits", function(t)
		t.keyboard:press("return")
		local game = t:get("game")
		t:expect(game.screen):to_be("play")
		t:expect(t:quit()):to_be(false)
		t:expect(game.paused):to_be(true)
		t:expect(t:quit()):to_be(true)
		t:expect(t:read_save("save.txt")):to_match("plays=1")
	end)

	s:test("a quit the test didn't expect fails it, saying so", function(t)
		choose_quit(t)
		local ok, err = pcall(t.frames, t, 1)
		t:expect(ok):to_be(false)
		t:expect(message(err)):to_match("the game quit %(exit status 0%) and the test didn't expect it")
		-- expected after all, so this test passes
		t:expect_quit()
	end)

	s:test("once quit, the game steps no more frames until it loads again", function(t)
		choose_quit(t)
		t:expect_quit()
		local ok, err = pcall(t.frames, t, 1)
		t:expect(ok):to_be(false)
		t:expect(message(err)):to_match("the game has quit")
		t:reload()
		t:frames(1)
		t:expect(t:get("game").screen):to_be("menu")
	end)

	s:test("expect_quit fails when the game doesn't quit, or quits another way", function(t)
		local ok, err = pcall(t.expect_quit, t, nil, 0.1)
		t:expect(ok):to_be(false)
		t:expect(message(err)):to_match("the game didn't quit within 0%.1")
		t.keyboard:press("f5")
		ok, err = pcall(t.expect_quit, t, 0)
		t:expect(ok):to_be(false)
		t:expect(message(err)):to_match("the game quit with exit status restart, not 0")
	end)
end)
