--!strict
local Config = require("../../../src/shared/Config")

return function(T)
	T.describe("Config (Lune source)", function()
		T.it("loads scoring and items from data/", function()
			Config.setSource(nil)
			local s = Config.get("scoring")
			T.expect(s.weights.peer).toBe(0.6)
			T.expect(Config.items().sofa_round_cozy ~= nil).toBe(true)
		end)
		T.it("require() errors loudly on a missing key", function()
			local ok = pcall(Config.require, { a = { b = 1 } }, "a.c")
			T.expect(ok).toBe(false)
			T.expect(Config.require({ a = { b = 1 } }, "a.b")).toBe(1)
		end)
	end)
end
