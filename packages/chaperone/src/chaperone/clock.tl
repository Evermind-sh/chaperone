-- The virtual clocks a test controls: the wall clock (seconds since the epoch, what `os.time()` and `os.date()` read)
-- and the monotonic clock (`love.timer.getTime()`). Each frame advances both by `dt`; `set` and `advance` jump only
-- the wall clock, the way a device closed overnight sees it, so the game catches up on its own.
--
-- A run's machine is in UTC whatever its timezone: date tables convert as UTC (`clock.utc`) and `os.date` formats in
-- UTC, so a spec sees the same seconds and the same hours on every machine, in CI and on a handheld.
local record clock
	record Clock
		-- Seconds since the epoch.
		wall: number
		-- Seconds since the run started.
		mono: number
		set: function(self: Clock, when: number | os.DateTable)
		advance: function(self: Clock, seconds: number)
		tick: function(self: Clock, dt: number)
	end
end

-- Days from 1970-01-01 to civil date `year`-`month`-`day` (proleptic Gregorian, month 1–12; Howard Hinnant's
-- days_from_civil, counting years from March so the leap day ends one).
local function days_from_civil(year: integer, month: integer, day: integer): integer
	local y = month <= 2 and year - 1 or year
	local era = math.floor(y / 400)
	local year_of_era = y - era * 400
	local day_of_year = math.floor((153 * ((month + 9) % 12) + 2) / 5) + day - 1
	local day_of_era = year_of_era * 365 + math.floor(year_of_era / 4) - math.floor(year_of_era / 100) + day_of_year
	return era * 146097 + day_of_era - 719468
end

-- Seconds since the epoch for date table `t` read as UTC, the way `os.time` reads one as local time: `hour` defaults to
-- 12, `min` and `sec` to 0, and a field out of its range carries over (month 13 is next January, day 0 the last day of
-- the month before).
function clock.utc(t: os.DateTable): integer
	assert(t.year and t.month and t.day, "a date table needs year, month and day")
	local month0 = t.month - 1
	local days = days_from_civil(t.year + math.floor(month0 / 12), month0 % 12 + 1, 1) + t.day - 1
	return days * 86400 + (t.hour or 12) * 3600 + (t.min or 0) * 60 + (t.sec or 0)
end

-- A clock starting at `epoch`: seconds since the epoch, or a date table read as UTC.
function clock.new(epoch: number | os.DateTable): clock.Clock
	local c: clock.Clock = { wall = 0, mono = 0 }
	-- `when` is seconds since the epoch, or a date table as os.time takes ({year=, month=, day=, hour=, ...}), read
	-- as UTC.
	function c:set(when: number | os.DateTable)
		if when is number then
			self.wall = when
		else
			self.wall = clock.utc(when)
		end
	end
	function c:advance(seconds: number)
		assert(seconds >= 0, "the clock only moves forward; use set to go back")
		self.wall = self.wall + seconds
	end
	function c:tick(dt: number)
		self.wall = self.wall + dt
		self.mono = self.mono + dt
	end
	c:set(epoch)
	return c
end

-- `os.time` reading `c` when called without a table, and converting a table as UTC (`clock.utc`).
function clock.os_time(c: clock.Clock): function(t?: os.DateTable): integer
	return function(t?: os.DateTable): integer
		if t then
			return clock.utc(t)
		end
		return math.floor(c.wall)
	end
end

-- `os.date` defaulting its time to `c` and formatting in UTC: a format without `!` gets one.
function clock.os_date(c: clock.Clock, real: function(string, number): any): function(format?: string, t?: number): any
	return function(format?: string, t?: number): any
		local f = format or "%c"
		if f:sub(1, 1) ~= "!" then
			f = "!" .. f
		end
		return real(f, t or math.floor(c.wall))
	end
end

return clock
