local assert = require("luassert")
local config_file = require("chaperone.cli.config_file")

describe("chaperone.config.lua", function()
	it("is the nearest one from where chaperone runs, up to the repository's root", function()
		local function finder(present: {string}): function(string): boolean
			local set: {string: boolean} = {}
			for _, p in ipairs(present) do
				set[p] = true
			end
			return function(path: string): boolean
				return set[path] == true
			end
		end
		local exists = finder({ "/repo/.git", "/repo/chaperone.config.lua", "/chaperone.config.lua" })
		assert.are.equal("/repo/chaperone.config.lua", config_file.find("/repo/game/e2e/", exists))
		assert.are.equal("/repo/chaperone.config.lua", config_file.find("/repo", exists))
		-- the repository's root stops the search: a file above it belongs to something else
		assert.is_nil(config_file.find("/work/repo/game", finder({ "/work/repo/.git", "/work/chaperone.config.lua" })))
		-- with no repository, the top of the disk
		assert.are.equal("/chaperone.config.lua", config_file.find("/a/b", finder({ "/chaperone.config.lua" })))
		assert.are.equal("C:/chaperone.config.lua", config_file.find("C:/a", finder({ "C:/chaperone.config.lua" })))
		assert.is_nil(config_file.find("/a/b", finder({})))
	end)

	it("is a Lua table of plain values", function()
		local values = config_file.load([[
local root = "game"
return {
	game = root,
	only = { "menu", "online" },
	workers = 2 * 2,
	headed = false,
}]], "c.lua")
		assert.are.same({ game = "game", only = { "menu", "online" }, workers = 4, headed = false }, values)
	end)

	it("can reach nothing: no globals, no string methods, no bytecode and no endless loop", function()
		local function refused(text: string, pattern: string)
			local values, why = config_file.load(text, "c.lua")
			assert.is_nil(values)
			assert.matches(pattern, why)
		end
		refused("return { out = os.getenv('HOME') }", "c.lua:1: attempt to index global 'os'")
		refused("return { grep = ('x'):rep(3) }", "c.lua:1: attempt to index a string value")
		refused("return { love = require('x') }", "attempt to call global 'require'")
		refused(string.dump(function(): {string: any}
			return {}
		end), "c.lua: a config file is Lua source, not bytecode")
		refused("while true do end", "c.lua: ran too long for a table of options")
		refused("return {", "c.lua:1: .*expected")
		refused("return 'run'", "c.lua: must return a table of options, not string")
		refused("return", "c.lua: must return a table of options, not nil")
		-- string methods are back afterward
		assert.are.equal("xx", ("x"):rep(2))
	end)

	it("is read from disk", function()
		local path = os.tmpname()
		local f = io.open(path, "wb")
		assert.is_not_nil(f)
		f:write("return { seed = 7 }")
		f:close()
		assert.are.same({ seed = 7 }, config_file.read(path))
		os.remove(path)
		local values, why = config_file.read(path)
		assert.is_nil(values)
		assert.are.equal("no config file at " .. path, why)
	end)
end)
