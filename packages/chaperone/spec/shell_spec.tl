-- chaperone.shell: shell quoting and the never-raise wrapper.
local assert = require("luassert")
local shell = require("chaperone.shell")

describe("shell.quote", function()
	it("makes one argument of text with spaces or quotes in it", function()
		assert.are.equal("'a b'", shell.quote("a b"))
		assert.are.equal("'it'\\''s'", shell.quote("it's"))
		assert.are.equal("''", shell.quote(""))
	end)

	it("survives the shell: what echo prints is the text", function()
		local text = "Bob's \"Wi-Fi\" $HOME `x`"
		local p = io.popen("printf %s " .. shell.quote(text))
		local out = p:read("*a")
		p:close()
		assert.are.equal(text, out)
	end)
end)

describe("shell.quiet", function()
	it("answers what the call returns", function()
		assert.are.equal(3, shell.quiet(0, function(): integer
			return 3
		end))
	end)

	it("answers the fallback when the call raises", function()
		assert.are.equal(0, shell.quiet(0, function(): integer
			error("Interrupted system call")
		end))
	end)
end)
