--!nocheck
-- Part counts per family at low / med / high detail against the WAVE4 budgets
-- (before the Shapes safety-net trim). Lists families that need trimming.
--   ~/.cargo/bin/lune run tools/art/lod_report.luau [all]
local process = require("@lune/process")
local Shapes = require("../../src/shared/Catalog/Shapes")
local Procedural = require("../../src/shared/Catalog/Procedural")
local Families = Procedural.Families
local all = process.args[1] == "all"
local rows, over = {}, 0
for key, fam in Families.families do
	local def = Families.sampleDef(key)
	local raw = {}
	for _, lv in { "low", "med", "high" } do
		local k = Procedural.Kit.new(fam.fp[1], fam.fp[2], fam.h, lv, {})
		Procedural.builders[key](k)
		raw[lv] = #k.parts
	end
	local cls = Families.budgetClass(key, fam.fp[1], fam.fp[2], fam.h)
	local b = Shapes.BUDGET[cls]
	local flag = raw.low > b.low or raw.med > b.med or raw.high > b.high
	if flag then
		over += 1
	end
	if flag or all then
		table.insert(
			rows,
			string.format(
				"%-22s %-8s low %3d/%3d  med %3d/%3d  high %3d/%3d%s",
				key,
				cls,
				raw.low,
				b.low,
				raw.med,
				b.med,
				raw.high,
				b.high,
				if flag then "  OVER" else ""
			)
		)
	end
	local _ = def
end
table.sort(rows)
for _, r in rows do
	print(r)
end
print(`lod_report: {over} families over budget before trimming`)
