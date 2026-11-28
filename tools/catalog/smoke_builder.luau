--!nocheck
-- Smoke test for the Roblox-facing Builder/Materials under Lune's @lune/roblox
-- (real Instance/Vector3/CFrame/Color3 with reflection-checked properties).
--   ~/.cargo/bin/lune run tools/catalog/smoke_builder.luau
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local process = require("@lune/process")

local Config = require("../../src/shared/Config")
local Shapes = require("../../src/shared/Catalog/Shapes")
local MaterialMap = require("../../src/shared/Catalog/MaterialMap")

local Instance = roblox.Instance
local game = Instance.new("DataModel")
local services = {}
local function svc(name)
	if services[name] == nil then
		local ok, inst = pcall(function()
			return game:GetService(name)
		end)
		services[name] = if ok then inst else Instance.new("Folder")
	end
	return services[name]
end
local rs = svc("ReplicatedStorage")
local fakeRun = {
	IsServer = function()
		return true
	end,
}

local Patterns = require("../../src/shared/Catalog/Patterns")
local modules = { Config = Config, Shapes = Shapes, MaterialMap = MaterialMap, Patterns = Patterns }
local function fakeChild(name)
	return { Name = name }
end
local shared = {
	WaitForChild = function(_, n)
		return fakeChild(n)
	end,
}

local env = setmetatable({
	game = {
		GetService = function(_, name)
			if name == "RunService" then
				return fakeRun
			end
			if name == "ReplicatedStorage" then
				return setmetatable({}, {
					__index = function(_, k)
						if k == "WaitForChild" then
							return function(_, n)
								return if n == "Shared" then shared else rs:WaitForChild(n)
							end
						elseif k == "FindFirstChild" then
							return function(_, n)
								return rs:FindFirstChild(n)
							end
						end
						return rs[k]
					end,
				})
			end
			return svc(name)
		end,
	},
	script = { Parent = shared },
	require = function(m)
		return modules[m.Name] or error("no module " .. tostring(m.Name))
	end,
	Instance = Instance,
	Vector3 = roblox.Vector3,
	CFrame = roblox.CFrame,
	Color3 = roblox.Color3,
	Enum = roblox.Enum,
	warn = function(...)
		print("warn:", ...)
	end,
}, {
	-- selene: allow(global_usage)
	__index = _G,
})

local function load(name)
	local src = fs.readFile("src/shared/Catalog/" .. name .. ".luau")
	local fn = luau.load(src, { debugName = name, environment = env })
	modules[name] = fn()
end
load("Materials")
load("Builder")
local Builder = modules.Builder
local Materials = modules.Materials

local created = Materials.ensureVariants()
-- wave 4: variants exist only once a PBR colour map is uploaded (all assetIds are 0)
assert(
	created == #modules.MaterialMap.variantPlan(Config.get("materials")),
	"variants vs plan, got " .. created
)
assert(Materials.ensureVariants() == 0, "ensureVariants must be idempotent")

local count, parts = 0, 0
for _, def in Config.items() do
	local placed = {
		uid = 7,
		colors = { [def.colorSlots[1]] = "#123456" },
		materials = { [def.colorSlots[1]] = { material = "wood", wood = "walnut" } },
		light = if def.light then { color = "#FFFFFF", brightness = 0, range = 8 } else nil,
	}
	for _, usePlaced in { false, true } do
		local p = if usePlaced then placed else nil
		local model = Builder.build(def, p)
		assert(model.PrimaryPart and model.PrimaryPart.Name == "Root", def.id .. " root")
		assert(model:GetAttribute("ItemId") == def.id, def.id .. " ItemId")
		for _, slot in def.colorSlots do
			local child = model:FindFirstChild(slot)
			assert(child, def.id .. " missing slot child " .. slot)
		end
		if def.light then
			assert(model.PrimaryPart:FindFirstChild("LightAnchor"), def.id .. " light anchor")
			local anyNeon = false
			for _, d in model:GetDescendants() do
				if
					d:IsA("BasePart")
					and d:GetAttribute("Emissive")
					and d:GetAttribute("Lit")
					and (d.Material == roblox.Enum.Material.Neon or d:GetAttribute("SoftGlow"))
				then
					anyNeon = true
				end
			end
			assert(anyNeon == (p == nil), def.id .. " neon state (light on=" .. tostring(p == nil) .. ")")
		end
		if p then
			local first = model:FindFirstChild(def.colorSlots[1])
			local bp = if first:IsA("BasePart") then first else first:FindFirstChildWhichIsA("BasePart")
			if bp:GetAttribute("FixedColor") == nil and not bp:GetAttribute("Emissive") then
				assert(bp.Color:ToHex():upper() == "123456", def.id .. " recolor " .. bp.Color:ToHex())
			end
		end
		-- world AABB of each slot part must match the pure spec's AABB (rotation conversion check)
		if p == nil then
			local spec = Shapes.build(def, nil, { detail = Builder.getDefaultDetail() })
			local i = 0
			local bps = {}
			for _, d in model:GetDescendants() do
				if d:IsA("BasePart") and d.Name ~= "Root" then
					table.insert(bps, d)
				end
			end
			assert(#bps == #spec.parts, def.id .. " part count")
			local sums = { 0, 0, 0 }
			for _, bp in bps do
				local cf, sz = bp.CFrame, bp.Size
				local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
				local ax = math.abs(r.X) * sz.X + math.abs(u.X) * sz.Y + math.abs(l.X) * sz.Z
				local ay = math.abs(r.Y) * sz.X + math.abs(u.Y) * sz.Y + math.abs(l.Y) * sz.Z
				local az = math.abs(r.Z) * sz.X + math.abs(u.Z) * sz.Y + math.abs(l.Z) * sz.Z
				sums[1] += ax
				sums[2] += ay
				sums[3] += az
				i += 1
			end
			local want = { 0, 0, 0 }
			for _, sp in spec.parts do
				for k = 1, 3 do
					want[k] += sp.size[k]
				end
			end
			for k = 1, 3 do
				assert(math.abs(sums[k] - want[k]) < 1e-2, def.id .. " AABB axis " .. k)
			end
		end
		parts += #model:GetDescendants()
		count += 1
	end
end
-- wave 3: slot print fallback (assetId 0 -> tint + attributes) and glass looks
do
	local def = Config.items().sofa_round_cozy
	local m = Builder.build(def, {
		uid = 9,
		colors = {},
		materials = {},
		patterns = { cushion = { id = "stripes", color = "#FF0000", scale = 1 } },
	})
	local c = m:FindFirstChild("cushion")
	local bp = if c:IsA("BasePart") then c else c:FindFirstChildWhichIsA("BasePart")
	assert(bp:GetAttribute("Pattern") == "stripes", "pattern attribute")
	assert(
		bp.Color:ToHex():upper() ~= string.upper(string.sub(def.defaultColors.cushion, 2)),
		"pattern tint shift"
	)
	local aq = Config.items().aquarium_ocean
	local g = Builder.build(
		aq,
		{ uid = 10, colors = {}, materials = { water = { material = "glass", glass = "frosted" } } }
	)
	local w = g:FindFirstChild("water")
	local wp = if w:IsA("BasePart") then w else w:FindFirstChildWhichIsA("BasePart")
	assert(wp:GetAttribute("Glass") == "frosted", "glass attribute")
	assert(wp.Material == roblox.Enum.Material.SmoothPlastic, "frosted glass material")
end
-- wave 4: detail levels and textured material roles
do
	local sofa = Config.items().sofa_cozy
	local lo = Builder.build(sofa, nil, { detail = "low" })
	local hi = Builder.build(sofa, nil, { detail = "high" })
	assert(lo:GetAttribute("Detail") == "low" and hi:GetAttribute("Detail") == "high", "detail attribute")
	assert(#hi:GetDescendants() > #lo:GetDescendants(), "high detail adds parts")
	local legs = hi:FindFirstChild("legs")
	local lp = if legs:IsA("BasePart") then legs else legs:FindFirstChildWhichIsA("BasePart")
	assert(lp.Material == roblox.Enum.Material.Wood, "sofa legs are Wood, got " .. tostring(lp.Material))
	local cush = hi:FindFirstChild("cushion")
	local cp = if cush:IsA("BasePart") then cush else cush:FindFirstChildWhichIsA("BasePart")
	assert(
		cp.Material == roblox.Enum.Material.Fabric,
		"sofa cushions are Fabric, got " .. tostring(cp.Material)
	)
	for _, def in Config.items() do
		if def.asset.fallback == "rug_rect" then
			local rug = Builder.build(def)
			local f = rug:FindFirstChild("field")
			local fp = if f:IsA("BasePart") then f else f:FindFirstChildWhichIsA("BasePart")
			assert(
				fp.Material == roblox.Enum.Material.Carpet,
				def.id .. " field is Carpet, got " .. tostring(fp.Material)
			)
			break
		end
	end
end
-- approved mesh that cannot be loaded falls back to procedural geometry
local approved = table.clone(Config.items().sofa_round_cozy)
approved.asset = { status = "approved", meshAssetId = 1, fallback = "sofa_box" }
local fb = Builder.build(approved)
assert(fb:GetAttribute("Procedural") == true and fb:FindFirstChild("cushion"), "mesh fallback")
-- approved mesh found in ReplicatedStorage.ItemAssets is used
local folder = Instance.new("Folder")
folder.Name = "ItemAssets"
folder.Parent = rs
local src = Instance.new("Model")
src.Name = approved.id
for _, slot in approved.colorSlots do
	local mp = Instance.new("Part")
	mp.Name = slot
	mp.Parent = src
end
src.WorldPivot = roblox.CFrame.new()
src.Parent = folder
local meshed = Builder.build(approved)
assert(meshed:GetAttribute("Procedural") == false and meshed:FindFirstChild("frame"), "mesh path")
print(`smoke OK: built {count} models ({parts} instances)`)
process.exit(0)
