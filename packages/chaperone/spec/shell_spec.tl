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

describe("shell.quote on Windows", function()
	it("leaves a plain word bare and quotes the rest as the C runtime reads them", function()
		assert.are.equal("plain", shell.quote_windows("plain"))
		assert.are.equal('""', shell.quote_windows(""))
		assert.are.equal('"a b"', shell.quote_windows("a b"))
		assert.are.equal('"say \\"hi\\""', shell.quote_windows('say "hi"'))
		assert.are.equal('"x\\\\\\"y"', shell.quote_windows('x\\"y'))
		assert.are.equal('"end dir\\\\"', shell.quote_windows("end dir\\"))
		local was = shell.windows
		shell.windows = true
		assert.are.equal('"a b"', shell.quote("a b"))
		shell.windows = false
		assert.are.equal("'a b'", shell.quote("a b"))
		shell.windows = was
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
