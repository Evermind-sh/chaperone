local assert = require("luassert")
local clock = require("chaperone.clock")

-- Epoch seconds from `TZ=UTC date -j -f '%Y-%m-%d %H:%M:%S' '<date>' +%s`, independent of the machine's timezone.
local JAN_8_10AM = 1767866400 -- 2026-01-08 10:00:00 UTC
local XMAS_9AM = 1798189200 -- 2026-12-25 09:00:00 UTC

describe("e2e clock", function()
	it("ticks both clocks but jumps only the wall clock", function()
		local c = clock.new(1000)
		c:tick(0.5)
		c:advance(3600)
		assert.are.equal(4600.5, c.wall)
		assert.are.equal(0.5, c.mono)
		assert.has_error(function()
			c:advance(-1)
		end, "the clock only moves forward; use set to go back")
	end)

	it("reads a date table as UTC on any machine, so a spec's start is the same instant everywhere", function()
		local c = clock.new(0)
		c:set({ year = 2026, month = 12, day = 25, hour = 9 })
		assert.are.equal(XMAS_9AM, c.wall)
		assert.are.equal(JAN_8_10AM, clock.new({ year = 2026, month = 1, day = 8, hour = 10 }).wall)
	end)

	it("converts date tables the way os.time does, in UTC", function()
		-- hour defaults to noon
		assert.are.equal(1709208000, clock.utc({ year = 2024, month = 2, day = 29 }))
		-- out-of-range fields carry over: month 13 is next January, day 0 the month before's last
		assert.are.equal(1798804800, clock.utc({ year = 2026, month = 13, day = 1 }))
		assert.are.equal(1772280000, clock.utc({ year = 2026, month = 3, day = 0 }))
		-- the century rules and the years before 1970
		assert.are.equal(951868800, clock.utc({ year = 2000, month = 3, day = 1, hour = 0 }))
		assert.are.equal(-2203891200, clock.utc({ year = 1900, month = 3, day = 1, hour = 0 }))
		assert.are.equal(-1, clock.utc({ year = 1969, month = 12, day = 31, hour = 23, min = 59, sec = 59 }))
		assert.has_error(function()
			clock.utc({ year = 2026, month = 1 } as os.DateTable)
		end, "a date table needs year, month and day")
	end)

	it("sets the wall clock to a time in seconds", function()
		local c = clock.new(0)
		c:tick(2)
		c:set(5000)
		assert.are.equal(5000, c.wall)
		assert.are.equal(2, c.mono)
	end)

	it("makes os.time and os.date read the virtual wall clock, in UTC", function()
		local c = clock.new({ year = 2026, month = 3, day = 1, hour = 6, min = 30 })
		local time = clock.os_time(c)
		local date = clock.os_date(c, os.date as function(string, number): any)
		assert.are.equal(c.wall, time())
		assert.are.equal("2026-03-01 06:30", date("%Y-%m-%d %H:%M"))
		assert.are.equal(6, (date("*t") as os.DateTable).hour)
		-- a format that already asks for UTC is left alone
		assert.are.equal("06", date("!%H"))
		-- with arguments: a table converts as UTC, a time formats in UTC
		assert.are.equal(JAN_8_10AM, time({ year = 2026, month = 1, day = 8, hour = 10 }))
		assert.are.equal("1970-01-01 00:00", date("%Y-%m-%d %H:%M", 0))
		-- round trip: the hours os.date shows are the hours os.time reads back
		assert.are.equal(XMAS_9AM, time(date("*t", XMAS_9AM) as os.DateTable))
	end)
end)
