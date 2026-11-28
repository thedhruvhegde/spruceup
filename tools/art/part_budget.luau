--!nocheck
-- Lists procedural families whose part count exceeds a budget at their largest tested size.
--   ~/.cargo/bin/lune run tools/art/part_budget.luau [budget]
local process = require("@lune/process")
local Shapes = require("../../src/shared/Catalog/Shapes")
local Families = require("../../src/shared/Catalog/Procedural/Families")
local budget = tonumber(process.args[1]) or 110
local rows = {}
for key, fam in Families.families do
	local w, d = math.round(fam.fp[1] * 1.3 * 2) / 2, math.round(fam.fp[2] * 1.25 * 2) / 2
	local h = if fam.h < 0.5 then fam.h else math.round(fam.h * 1.2 * 4) / 4
	local n = #Shapes.build(Families.sampleDef(key, w, d, h)).parts
	local n1 = #Shapes.build(Families.sampleDef(key)).parts
	table.insert(rows, { key, n1, n })
end
table.sort(rows, function(a, b)
	return a[3] > b[3]
end)
for _, r in rows do
	if r[3] > budget * 0.8 then
		print(`{r[1]}  ref {r[2]}  large {r[3]}{if r[3] > budget then "  OVER" else ""}`)
	end
end
