-- chaperone.graphics: the screen canvas's setup and putting the graphics state back after a frame that raised.
local assert = require("luassert")
local graphics = require("chaperone.graphics")

-- A love.graphics with every getter and setter the module uses, recording each setter's call.
local function fake(): graphics.Functions, {string}, {string: {any}}
	local calls: {string} = {}
	local now: {string: {any}} = {
		Color = { 1, 1, 1, 1 },
		BackgroundColor = { 0, 0, 0, 1 },
		Font = { "font" },
		LineWidth = { 1 },
		LineStyle = { "smooth" },
		LineJoin = { "miter" },
		PointSize = { 1 },
		BlendMode = { "alpha", "alphamultiply" },
		ColorMask = { true, true, true, true },
		Shader = {},
		Scissor = {},
		StencilTest = { "always", 0 },
		DepthMode = { "always", false },
		FrontFaceWinding = { "ccw" },
		MeshCullMode = { "none" },
		Wireframe = { false },
		DefaultFilter = { "linear", "linear", 1 },
		DefaultMipmapFilter = { "linear", 0 },
	}
	local g: graphics.Functions = {}
	local depth = 2
	for name in pairs(now) do
		local getter = name == "Wireframe" and "isWireframe" or "get" .. name
		g[getter] = function(): any...
			return table.unpack(now[name])
		end
		g["set" .. name] = function(...: any)
			calls[#calls + 1] = "set" .. name
			now[name] = { ... }
		end
	end
	g.getStackDepth = function(): integer
		return depth
	end
	g.pop = function()
		calls[#calls + 1] = "pop"
		depth = depth - 1
	end
	g.reset = function()
		calls[#calls + 1] = "reset"
	end
	return g, calls, now
end

describe("graphics.capture and restore", function()
	it("puts back what every getter said, nil scissors and shaders included", function()
		local g, _, now = fake()
		local kept = graphics.capture(g)
		now.Color = { 1, 0, 0, 1 }
		now.Scissor = { 0, 0, 10, 10 }
		now.StencilTest = { "equal", 1 }
		graphics.restore(g, kept)
		assert.are.same({ 1, 1, 1, 1 }, now.Color)
		assert.are.same({}, now.Scissor)
		assert.are.same({ "always", 0 }, now.StencilTest)
	end)

	it("leaves out what the system lacks", function()
		local g, calls = fake()
		g.isWireframe = nil
		local kept = graphics.capture(g)
		assert.is_nil(kept.setWireframe)
		graphics.restore(g, kept)
		for _, c in ipairs(calls) do
			assert.are_not.equal("setWireframe", c)
		end
	end)

	it("resets to LÖVE's defaults when nothing was kept", function()
		local g, calls = fake()
		graphics.restore(g, nil)
		assert.are.same({ "reset" }, calls)
	end)
end)

describe("graphics.recover", function()
	it("pops every push, puts the target back, then the kept state", function()
		local g, calls, now = fake()
		local kept = graphics.capture(g)
		now.Color = { 0, 1, 0, 1 }
		local target = false
		graphics.recover(g, kept, function()
			target = true
			calls[#calls + 1] = "target"
		end)
		assert.is_true(target)
		assert.are.same({ "pop", "pop", "target" }, { calls[1], calls[2], calls[3] })
		assert.are.same({ 1, 1, 1, 1 }, now.Color)
	end)
end)

describe("graphics.screen", function()
	local all: {string: boolean} = { stencil8 = true, depth24stencil8 = true, depth32fstencil8 = true }

	it("gives the screen a stencil, as the window has", function()
		assert.are.same({ depthstencil = "stencil8", msaa = 0 }, graphics.screen({ stencil = true, depth = 0 }, all))
		assert.are.same({ depthstencil = "stencil8", msaa = 0 }, graphics.screen({}, all))
		assert.are.same(
			{ depthstencil = "depth24stencil8", msaa = 0 },
			graphics.screen({ stencil = true }, { depth24stencil8 = true })
		)
	end)

	it("adds depth when love.conf asks for it", function()
		assert.are.equal("depth24stencil8", graphics.screen({ depth = 16 }, all).depthstencil)
		assert.are.equal("depth32fstencil8", graphics.screen({ depth = 32 }, all).depthstencil)
		assert.are.equal("depth24stencil8", graphics.screen({ depth = 32 }, { depth24stencil8 = true }).depthstencil)
	end)

	it("has none when the window has neither", function()
		assert.is_nil(graphics.screen({ stencil = false, depth = 0 }, all).depthstencil)
	end)

	it("multisamples as the window does", function()
		assert.are.equal(4, graphics.screen({ msaa = 4 }, all).msaa)
		assert.are.equal(0, graphics.screen({ msaa = 1 }, all).msaa)
	end)
end)

describe("graphics.means_screen", function()
	it("is true for no canvas, nil and the screen canvas itself", function()
		local screen = {}
		assert.is_true(graphics.means_screen(screen))
		assert.is_true(graphics.means_screen(screen, nil))
		assert.is_true(graphics.means_screen(screen, screen))
		assert.is_false(graphics.means_screen(screen, {}))
		assert.is_false(graphics.means_screen(screen, { {}, stencil = true }))
	end)
end)

describe("graphics.is_screen", function()
	it("knows the screen in each form getCanvas answers", function()
		local screen = {}
		assert.is_true(graphics.is_screen(screen, screen))
		assert.is_true(graphics.is_screen(screen, { screen }))
		assert.is_true(graphics.is_screen(screen, { { screen, mipmap = 1 }, depthstencil = {} }))
		assert.is_false(graphics.is_screen(screen, nil))
		assert.is_false(graphics.is_screen(screen, {}))
		assert.is_false(graphics.is_screen(screen, { { {} } }))
		assert.is_false(graphics.is_screen(screen, "canvas"))
	end)
end)
