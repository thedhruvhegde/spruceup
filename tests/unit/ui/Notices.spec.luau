--!strict
-- Every Notice code the server can send has friendly text in data/ui.json
-- (otherwise players see the generic "Something happened.").
local Format = require("../../../src/shared/UI/Format")
local fs = require("@lune/fs")
local serde = require("@lune/serde")

local ui = serde.decode("json", fs.readFile("data/ui.json"))

local function walk(dir: string, out: { string })
	for _, n in fs.readDir(dir) do
		local p = dir .. "/" .. n
		if fs.isDir(p) then
			walk(p, out)
		elseif string.sub(n, -5) == ".luau" then
			table.insert(out, p)
		end
	end
end

-- Codes passed with Net.fire / fireAll / fireList("Notice", ...): the code
-- literal sits within a few lines after the remote name.
local function noticeCodes(): { [string]: string }
	local files = {}
	walk("src/server", files)
	local out: { [string]: string } = {}
	for _, f in files do
		local lines = {}
		for line in string.gmatch(fs.readFile(f), "[^\n]*") do
			table.insert(lines, line)
		end
		for i, line in lines do
			if string.find(line, '"Notice"', 1, true) and not string.find(line, "^%s*%-%-") then
				for j = i, math.min(#lines, i + 6) do
					for code in string.gmatch(lines[j], 'code%s*=%s*"([%w_]+)"') do
						out[code] = `{f}:{j}`
					end
				end
			end
		end
	end
	return out
end

return function(T)
	T.describe("UI notices", function()
		T.it("every server Notice code has friendly text", function()
			local codes = noticeCodes()
			local n = 0
			for code, where in codes do
				n += 1
				if ui.notices[code] == nil then
					print(`    missing notice text: {code} ({where})`)
				end
				T.expect(ui.notices[code] ~= nil).toBe(true)
			end
			T.expect(n >= 3).toBe(true) -- the scan really finds the server's codes
		end)
		T.it("notice texts are friendly sentences without leftover placeholders after filling", function()
			for code, text in ui.notices do
				T.expect(type(text)).toBe("string")
				-- positional {1} plus named placeholders in one argument table
				local args: { [any]: any } = { coins = 50, day = 3, key = "Neon lights" }
				args[1] = 5
				local filled = Format.template(text, args)
				T.expect(string.find(filled, "{", 1, true)).toBe(nil)
				T.expect(#filled > 0).toBe(true)
				local _ = code
			end
		end)
		T.it("templates fill positional and named placeholders", function()
			T.expect(Format.template("{1}/{2}", { 3, 4 })).toBe("3/4")
			T.expect(Format.template("Day {day}: {coins} coins", { day = 2, coins = 40 }))
				.toBe("Day 2: 40 coins")
			T.expect(Format.template("Hi {name}", {})).toBe("Hi ")
		end)
		T.it("chip labels dedupe case-insensitively and cap with a remainder", function()
			local shown, more =
				Format.uniqueCapped({ "Fantasy", "Cozy", "fantasy", "Glow", "", "A", "B", "C", "D" }, 6)
			T.expect(#shown).toBe(6)
			T.expect(shown[1]).toBe("Fantasy")
			T.expect(shown[3]).toBe("Glow")
			T.expect(more).toBe(1)
			local s2, m2 = Format.uniqueCapped({ "x", "X" }, 6)
			T.expect(#s2).toBe(1)
			T.expect(m2).toBe(0)
		end)
	end)
end
