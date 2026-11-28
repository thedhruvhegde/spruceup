--!strict
--[[
	Decor/Detail — level-of-detail helpers shared by the Decor specs (wave 4,
	docs/WAVE4.md §1). Detail names follow WAVE4 ("low" | "med" | "high"); the
	Visuals quality tier name "medium" is accepted as "med".

	  Detail.level(detail?) -> 1 | 2 | 3        unknown / nil -> 2 (med)
	  Detail.name(detail?) -> "low" | "med" | "high"
	  Detail.keep(lod?, detail?) -> boolean    lod 1 = always, 2 = med and up, 3 = high only
	  Detail.budget(tbl, detail?) -> number    tbl = { low, med, high }
	  Detail.filter(parts, detail?) -> parts   drops parts whose `lod` is above the level
]]

local Detail = {}

Detail.NAMES = { "low", "med", "high" }

function Detail.level(detail: string?): number
	if detail == "low" then
		return 1
	elseif detail == "high" then
		return 3
	end
	return 2 -- "med", "medium", nil
end

function Detail.name(detail: string?): string
	return Detail.NAMES[Detail.level(detail)]
end

function Detail.keep(lod: number?, detail: string?): boolean
	return (lod or 1) <= Detail.level(detail)
end

function Detail.budget(tbl: any, detail: string?): number
	if type(tbl) ~= "table" then
		return math.huge
	end
	return tbl[Detail.name(detail)] or tbl.med or math.huge
end

function Detail.filter<T>(parts: { T }, detail: string?): { T }
	local out: { T } = {}
	local lvl = Detail.level(detail)
	for _, p in parts do
		local lod = (p :: any).lod
		if (lod or 1) <= lvl then
			table.insert(out, p)
		end
	end
	return out
end

return Detail
