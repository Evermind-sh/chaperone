function love.conf(t)
	t.identity = "chaperone-example"
	t.window.title = "chaperone example"
	t.window.width, t.window.height = 640, 480
	-- An e2e run's window is moved far offscreen unless --headed. chaperone is only found when the runner put it on
	-- LUA_PATH, so a release build, which leaves it out, never loads it.
	local found, chaperone = pcall(require, "chaperone")
	if found then
		chaperone.window(arg, t.window)
	end
end
