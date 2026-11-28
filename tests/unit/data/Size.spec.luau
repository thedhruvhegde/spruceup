--!strict
local serde = require("@lune/serde")
local Size = require("../../../src/shared/Data/Size")
local Schema = require("../../../src/shared/Data/Schema")

return function(T)
	T.describe("Data.Size", function()
		T.it("matches the real JSON length for a typical profile", function()
			local p: any = Schema.new(1_700_000_000)
			p.coins = 1234
			p.owned.sofa = true
			p.gallery[1] = {
				id = "r1",
				name = 'quote " and \\ slash',
				encoded = string.rep("abc", 100),
				savedAt = 1,
				likes = 0,
			}
			p.settings.textScale = 1.25
			local est = Size.estimate(p)
			local real = #serde.encode("json", p)
			T.expect(math.abs(est - real) <= real * 0.05).toBe(true)
		end)
		T.it("reports over_budget with the byte count", function()
			local ok, bytes, err = Size.check({ s = string.rep("x", 2000) }, 1000)
			T.expect(ok).toBe(false)
			T.expect(err).toBe("over_budget")
			T.expect(bytes > 2000).toBe(true)
		end)
		T.it("passes within budget", function()
			local ok, _, err = Size.check({ a = 1 }, 1000)
			T.expect(ok).toBe(true)
			T.expect(err).toBe(nil)
		end)
		T.it("rejects shapes that can't be stored", function()
			T.expect(select(3, Size.check({ f = function() end }, 1e9))).toBe("unserializable")
			T.expect(select(3, Size.check({ [1] = "a", x = "b" }, 1e9))).toBe("unserializable")
			T.expect(select(3, Size.check({ n = 0 / 0 }, 1e9))).toBe("unserializable")
			T.expect(select(3, Size.check(setmetatable({}, {}), 1e9))).toBe("unserializable")
		end)
		T.it("a full 60-slot gallery of 20 KB rooms stays under 4 MiB but over a tight budget", function()
			local p: any = Schema.new(0)
			for i = 1, 60 do
				p.gallery[i] =
					{ id = "r" .. i, name = "Room", encoded = string.rep("z", 20480), savedAt = 0, likes = 0 }
			end
			T.expect((Size.check(p, 4_000_000))).toBe(true)
			T.expect((Size.check(p, 1_000_000))).toBe(false)
		end)
	end)
end
