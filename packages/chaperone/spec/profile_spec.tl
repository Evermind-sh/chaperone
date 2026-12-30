local assert = require("luassert")
local profile = require("chaperone.profile")

describe("e2e profile", function()
	it("reads CHAPERONE_PROFILE as a threshold in milliseconds, and nothing else as one", function()
		assert.equal(15, profile.wanted("15"))
		assert.equal(2.5, profile.wanted("2.5"))
		assert.is_nil(profile.wanted(nil))
		assert.is_nil(profile.wanted(""))
		assert.is_nil(profile.wanted("0"))
		assert.is_nil(profile.wanted("-3"))
		assert.is_nil(profile.wanted("yes"))
	end)

	it("counts allocations only for CHAPERONE_ALLOC=1, and refuses it with a paced collector", function()
		assert.is_true(profile.alloc_wanted("1", nil))
		assert.is_false(profile.alloc_wanted(nil, nil))
		assert.is_false(profile.alloc_wanted("0", 16))
		assert.is_false(profile.alloc_wanted("yes", nil))
		local ok, err = pcall(profile.alloc_wanted, "1", 16) as (boolean, string)
		assert.is_false(ok)
		assert.matches("CHAPERONE_GC_STEP", err)
	end)

	it("keeps only the samples of updates slower than the threshold", function()
		local r = profile.new(10)
		-- a quick update: its samples are dropped
		profile.sample(r, "a;b", 3)
		assert.is_false(profile.finish(r, 0.004))
		-- a slow one: kept, and the same stack seen twice adds up
		profile.sample(r, "a;c", 2)
		profile.sample(r, "a;b", 1)
		profile.sample(r, "a;c", 4)
		assert.is_true(profile.finish(r, 0.012))
		-- exactly the threshold is not slower than it
		profile.sample(r, "a;d", 9)
		assert.is_false(profile.finish(r, 0.010))
		assert.same({ ["a;c"] = 6, ["a;b"] = 1 }, r.totals)
		assert.equal(1, r.kept)
		assert.equal(7, r.samples)
		-- nothing is left pending after an update ends
		assert.same({}, r.pending)
		assert.same({}, r.pending_order)
	end)

	it("reports the most sampled stacks first, with their share, ties in stack order", function()
		local r = profile.new(5)
		profile.sample(r, "z", 2)
		profile.sample(r, "main;slow", 6)
		profile.sample(r, "a", 2)
		profile.finish(r, 0.02)
		profile.sample(r, "main;slow", 2)
		profile.sample(r, "other;slow;", 2)
		profile.finish(r, 0.006)
		assert.equal(
			"harvest: 2 updates over 5.0 ms, 14 samples\n"
				.. "self:\n"
				.. " 71.4%    10  slow\n"
				.. " 14.3%     2  a\n"
				.. "stacks:\n"
				.. " 57.1%     8  main;slow\n"
				.. " 14.3%     2  a\n",
			-- `slow` is innermost in two stacks, a trailing separator or not: 8 + 2
			profile.report(r, "harvest", 2)
		)
		assert.equal(
			"idle: 0 updates over 5.0 ms, 0 samples\nself:\nstacks:\n",
			profile.report(profile.new(5), "idle", 10)
		)
	end)
end)
