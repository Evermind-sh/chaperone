local assert = require("luassert")
local files = require("chaperone.files")
local shell = require("chaperone.shell")

describe("e2e files", function()
	local dir: string

	before_each(function()
		dir = os.tmpname()
		os.remove(dir)
		files.mkdir(dir)
	end)

	after_each(function()
		os.execute(("rm -rf '%s'"):format(dir))
	end)

	it("writes a whole file, bytes included, and reads it back", function()
		local bytes = "a\0b\r\n\255"
		files.write(dir .. "/x.bin", bytes)
		assert.are.equal(bytes, files.read(dir .. "/x.bin"))
		files.write(dir .. "/x.bin", "shorter")
		assert.are.equal("shorter", files.read(dir .. "/x.bin"))
	end)

	it("reads nil from a file that isn't there, and raises writing where it can't", function()
		assert.is_nil(files.read(dir .. "/missing"))
		assert.has_error(function()
			files.write(dir .. "/no/such/folder/x", "x")
		end)
	end)

	it("makes nested folders, one that exists already, and a name with a quote in it", function()
		files.mkdir(dir .. "/a/b")
		files.mkdir(dir .. "/a/b")
		files.write(dir .. "/a/b/x", "deep")
		assert.are.equal("deep", files.read(dir .. "/a/b/x"))
		files.mkdir(dir .. "/it's")
		files.write(dir .. "/it's/x", "quoted")
		assert.are.equal("quoted", files.read(dir .. "/it's/x"))
	end)

	it("makes folders with cmd's mkdir on Windows", function()
		local os_ = os as {string: any}
		local execute = os_.execute
		local ran: string
		os_.execute = function(command: string): boolean
			ran = command
			return true
		end
		local was = shell.windows
		shell.windows = true
		files.mkdir("C:/out/my perf")
		shell.windows = was
		os_.execute = execute
		assert.are.equal('if not exist "C:\\out\\my perf" mkdir "C:\\out\\my perf"', ran)
	end)
end)
