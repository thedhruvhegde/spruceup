--!strict
-- Registry: builder key (ItemDef.asset.fallback) -> pure geometry builder.
local Kit = require("@self/Kit")
local Furniture = require("@self/Furniture")
local Lighting = require("@self/Lighting")
local Decor = require("@self/Decor")
local Objects = require("@self/Objects")
local Furnishings = require("@self/Furnishings")
local Playthings = require("@self/Playthings")
local VarietyWall = require("@self/VarietyWall")
local VarietyProps = require("@self/VarietyProps")
local Families = require("@self/Families")

export type PartSpec = Kit.PartSpec
export type Builder = Kit.Builder

local builders: { [string]: Kit.Builder } = {}
for _, group in { Furniture, Lighting, Decor, Objects, Furnishings, Playthings, VarietyWall, VarietyProps } do
	for key, fn in group do
		assert(builders[key] == nil, "duplicate procedural builder " .. key)
		builders[key] = fn
	end
end

return {
	Kit = Kit,
	builders = builders,
	Families = Families,
}
