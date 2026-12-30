function love.conf(t)
	t.identity = "nectar-drift"
	t.window.title = "Nectar Drift"
	t.window.width, t.window.height = 480, 320
	-- the night lantern is cut out of the dark with a stencil; the depth buffer is unused, there for a spec to check
	-- that an e2e run's screen has one too
	t.window.stencil = true
	t.window.depth = 16
	t.modules.physics = false
	t.modules.video = false
	local found, chaperone = pcall(require, "chaperone")
	if found then
		chaperone.window(arg, t.window)
	end
end
