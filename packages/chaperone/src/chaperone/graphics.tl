-- The graphics state chaperone looks after for the game, over a plain table of love.graphics' functions so busted
-- runs it with a fake:
--
-- - How the screen canvas is made, so it has what the window has: a stencil buffer, a depth buffer when love.conf asks
--   for one (`t.window.depth`), and the window's multisampling.
-- - The state an error leaves behind. A game that raises inside love.draw (or love.update, if it draws into canvases
--   there) leaves its pushes on the stack and its colour, scissor, shader, stencil test and canvas set. The next frame
--   would start from that, so every later test drew differently. After each frame that finished, the state is kept;
--   after one that raised, the stack is unwound and the kept state put back.
local record graphics
	-- The love.graphics functions this module calls, by name (each a getter or setter of the same name).
	type Functions = {string: function(...: any): any...}

	-- One getter's values, kept to hand back to its setter.
	record Value
		n: integer
		values: {any}
	end

	-- The state kept after a frame: each getter's values by setter name.
	type State = {string: Value}

	-- How to make the screen canvas.
	record Screen
		-- The depth/stencil canvas's format, or nil for none.
		depthstencil: string
		-- Samples per pixel (0 or 1: none).
		msaa: integer
	end

	-- The window's flags (love.window.getMode's third value) that matter here.
	record WindowFlags
		stencil: boolean
		depth: number
		msaa: number
	end
end

-- Getter, setter: the state a frame's drawing can leave set and the next frame inherits.
local PAIRS: {{string}} = {
	{ "getColor", "setColor" },
	{ "getBackgroundColor", "setBackgroundColor" },
	{ "getFont", "setFont" },
	{ "getLineWidth", "setLineWidth" },
	{ "getLineStyle", "setLineStyle" },
	{ "getLineJoin", "setLineJoin" },
	{ "getPointSize", "setPointSize" },
	{ "getBlendMode", "setBlendMode" },
	{ "getColorMask", "setColorMask" },
	{ "getShader", "setShader" },
	{ "getScissor", "setScissor" },
	{ "getStencilTest", "setStencilTest" },
	{ "getDepthMode", "setDepthMode" },
	{ "getFrontFaceWinding", "setFrontFaceWinding" },
	{ "getMeshCullMode", "setMeshCullMode" },
	{ "isWireframe", "setWireframe" },
	{ "getDefaultFilter", "setDefaultFilter" },
	{ "getDefaultMipmapFilter", "setDefaultMipmapFilter" },
}

-- Lua 5.1's global unpack: LuaJIT without its 5.2 extensions (LÖVE's) has no table.unpack.
local unpack = (_G as {string: any}).unpack as function({any}, integer, integer): any...

local function pack(...: any): graphics.Value
	return { n = select("#", ...), values = { ... } }
end

-- What `g`'s getters say now. A getter the system lacks (wireframe on OpenGL ES) is left out.
function graphics.capture(g: graphics.Functions): graphics.State
	local s: graphics.State = {}
	for _, pair in ipairs(PAIRS) do
		local get = g[pair[1]]
		if get and g[pair[2]] then
			s[pair[2]] = pack(get())
		end
	end
	return s
end

-- Puts back state `s` (graphics.capture's), or love.graphics.reset's defaults when there is none.
function graphics.restore(g: graphics.Functions, s: graphics.State)
	if not s then
		g.reset()
		return
	end
	for _, pair in ipairs(PAIRS) do
		local v = s[pair[2]]
		if v then
			-- a nil scissor or shader comes back as setScissor() or setShader(): off
			g[pair[2]](unpack(v.values, 1, v.n))
		end
	end
end

-- Pops every push a frame that raised left on the stack, then puts the screen back as the target and the kept state.
-- `set_screen` is chaperone's own setCanvas with no canvas.
function graphics.recover(g: graphics.Functions, kept: graphics.State, set_screen: function())
	while (g.getStackDepth() as integer) > 0 do
		g.pop()
	end
	set_screen()
	graphics.restore(g, kept)
end

-- How to make the screen canvas for a window with `flags`, given the canvas formats the system supports.
function graphics.screen(flags: graphics.WindowFlags, formats: {string: boolean}): graphics.Screen
	local msaa = math.floor(flags.msaa or 0)
	local depth = flags.depth or 0
	local format: string
	if depth > 24 and formats.depth32fstencil8 then
		format = "depth32fstencil8"
	elseif depth > 0 then
		format = "depth24stencil8"
	elseif flags.stencil ~= false then
		-- some drivers lack a stencil-only format; the combined one always holds a stencil
		format = formats.stencil8 and "stencil8" or "depth24stencil8"
	end
	return { depthstencil = format, msaa = msaa > 1 and msaa or 0 }
end

-- Whether a call of the game's setCanvas with `...` means the screen: no canvas, nil, or the screen canvas itself (a
-- game that kept what getCanvas answered and set it back).
function graphics.means_screen(screen: any, ...: any): boolean
	local first = (select(1, ...))
	return select("#", ...) == 0 or first == nil or first == screen
end

-- Whether what getCanvas answered is the screen: the screen canvas, or the setup chaperone set it with, which LÖVE
-- hands back as `{ {canvas, mipmap = 1}, depthstencil = ... }`.
function graphics.is_screen(screen: any, current: any): boolean
	if current == screen then
		return true
	end
	if current is table then
		local first = (current as {any})[1]
		return first == screen or (first is table and (first as {any})[1] == screen)
	end
	return false
end

return graphics
