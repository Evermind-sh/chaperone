local assert = require("luassert")
local config = require("chaperone.config")

describe("e2e config", function()
	it("gives each worker its own save identity", function()
		assert.are.equal("my-game-e2e-2", config.identity({}, "my-game", 2))
		local custom: config.Config = {
			identity = function(base: string, worker: integer): string
				return ("%s_w%d"):format(base, worker)
			end,
		}
		assert.are.equal("game_w4", config.identity(custom, "game", 4, "/a/dist/e2e/game"))
	end)

	it("reads a relative output folder under the working folder, so checkouts never share a save", function()
		assert.are.equal("/a/dist/e2e/game", config.absolute("dist/e2e/game", "/a"))
		assert.are.equal("/a/dist/e2e/game", config.absolute("./dist/e2e/game", "/a/"))
		assert.are.equal("/b/out", config.absolute("/b/out", "/a"))
		assert.are.equal("C:/b/out", config.absolute("C:/b/out", "C:/a"))
		assert.are_not.equal(
			config.place(config.absolute("dist/e2e/game", "/a")),
			config.place(config.absolute("dist/e2e/game", "/b"))
		)
	end)

	it("puts the run's output folder in the identity, so checkouts don't share a save", function()
		-- djb2 of "/a" mod 2^24: ((5381 * 33 + 47) * 33 + 97) % 16777216 = 5861557 = 0x5970b5
		assert.are.equal("5970b5", config.place("/a"))
		assert.are.equal("my-game-e2e-5970b5-2", config.identity({}, "my-game", 2, "/a"))
		assert.are_not.equal(config.place("/a/dist/e2e/game"), config.place("/b/dist/e2e/game"))
	end)
end)
