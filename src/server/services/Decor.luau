--!strict
--[[
	Decor service — server authority for lights, wall/floor finishes, ambient,
	wall canvases and pipe structures (brief §8, §16).

	Handles SetLight, SetWallFinish, SetFloorFinish, SetAmbient, CanvasOp, PipeOp.
	Net has already applied phase gate, rate limit (CanvasOp 20 burst / 10 per s)
	and Guard schema. Every mutation goes through Room:apply(player, cmd) so it
	is ownership-checked, lock-checked and undoable. The rules live in the pure
	Shared/Decor/Ops module; apply closures recompute from the current room
	(so redo works) and keep the undo closure for revert.

	After successful ops, Economy:questEvent(player, event) is called (pcall):
	"light_set" (SetLight), "canvas_painted" (CanvasOp paint/fill/stamp),
	"pipe_built" (PipeOp add).

	Canvas content is never sent to other players by this service;
	RoomSnapshot visibility (Results-only, blur, hidden) is Room's.

	Public:
	  Decor:geometry(room) -> Walls.Geometry?
	  Decor:estimateMood(room) -> { brightness, warmth }
	  Decor:stamps() -> { [id]: Stamp }
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DecorShared = Shared:WaitForChild("Decor")
local Config = require(Shared:WaitForChild("Config")) :: any
local Canvas = require(DecorShared:WaitForChild("Canvas")) :: any
local Lighting = require(DecorShared:WaitForChild("Lighting")) :: any
local Ops = require(DecorShared:WaitForChild("Ops")) :: any
local Walls = require(DecorShared:WaitForChild("Walls")) :: any

local Net = require(script.Parent.Parent:WaitForChild("Net")) :: any
local Services = require(script.Parent.Parent:WaitForChild("Services")) :: any

local Decor = { Priority = 60 }

local decor: any = nil
local limits: any = nil
local stamps: { [string]: any } = {}
local catalog: any = nil

local function getCatalog(): any
	if catalog == nil then
		local ok, mod = pcall(function()
			local m = Shared:FindFirstChild("Catalog")
			return if m then require(m :: ModuleScript) else nil
		end)
		if ok and mod and type((mod :: any).new) == "function" then
			catalog = (mod :: any).new(Config.items())
		else
			catalog = Config.items() -- plain { [id]: ItemDef }; Decor modules accept both
		end
	end
	return catalog
end

function Decor:geometry(room: any): any
	return Walls.resolve(room, nil, Config.templates(), limits)
end

function Decor:estimateMood(room: any): any
	return Lighting.estimateMood(room, getCatalog(), Lighting.moodCfg(decor, limits))
end

function Decor:stamps(): { [string]: any }
	return stamps
end

local function ctxFor(room: any): any
	return {
		decor = decor,
		limits = limits,
		stamps = stamps,
		catalog = getCatalog(),
		geometry = Decor:geometry(room),
	}
end

local function questEvent(player: Player, event: string)
	local ok, Economy = pcall(Services.get, "Economy")
	if ok and Economy and type(Economy.questEvent) == "function" then
		local okCall, err = pcall(Economy.questEvent, Economy, player, event)
		if not okCall then
			warn(`[Decor] questEvent {event} failed: {err}`)
		end
	end
end

-- Runs `op(room, payload, ctx)` through Room:apply. `op` returns (ok, reason?, undo?, uid?).
local function run(player: Player, name: string, payload: any, op: any, quest: string?): any
	local okSvc, Room = pcall(Services.get, "Room")
	if not okSvc or Room == nil or type(Room.apply) ~= "function" then
		return { ok = false, reason = "room_unavailable" }
	end
	local undo: any = nil
	local cmd = {
		name = name,
		apply = function(room: any): (boolean, string?, number?)
			local ok, reason, u, uid = op(room, payload, ctxFor(room))
			if ok then
				undo = u
			end
			return ok, reason, uid
		end,
		revert = function(room: any)
			if undo then
				undo(room)
			end
		end,
	}
	local ok, result = pcall(Room.apply, Room, player, cmd)
	if not ok then
		warn(`[Decor] Room:apply {name} failed: {result}`)
		return { ok = false, reason = "server_error" }
	end
	if quest and type(result) == "table" and result.ok then
		task.spawn(questEvent, player, quest)
	end
	return result
end

local function materialAllowed(player: Player, choice: any): boolean
	if choice == nil then
		return true
	end
	local okGet, economy = pcall(Services.get, "Economy")
	if not okGet or economy == nil or type(economy.canUseMaterial) ~= "function" then
		return true
	end
	local ok, allowed = pcall(economy.canUseMaterial, economy, player, choice)
	return ok and allowed == true
end

function Decor:Init()
	decor = Config.get("decor")
	limits = Config.get("limits")
	Lighting.configure(decor, limits)
	local errors
	stamps, errors = Canvas.loadStamps(Config.stamps(), decor.canvas.stampMaxSize, limits.canvasPaletteSize)
	for _, e in errors do
		warn("[Decor] bad stamp " .. e)
	end
	Net.handle("SetLight", function(player: Player, p: any)
		return run(player, "SetLight", p, Ops.setLight, "light_set")
	end)
	Net.handle("SetWallFinish", function(player: Player, p: any)
		return run(player, "SetWallFinish", p, Ops.setWallFinish, nil)
	end)
	Net.handle("SetFloorFinish", function(player: Player, p: any)
		if not materialAllowed(player, p.finish and p.finish.material) then
			return { ok = false, reason = "locked_material" }
		end
		return run(player, "SetFloorFinish", p, Ops.setFloorFinish, nil)
	end)
	Net.handle("SetAmbient", function(player: Player, p: any)
		return run(player, "SetAmbient", p, Ops.setAmbient, nil)
	end)
	Net.handle("CanvasOp", function(player: Player, p: any)
		local quest = if p.op == "clear" then nil else "canvas_painted"
		return run(player, "CanvasOp", p, Ops.canvas, quest)
	end)
	Net.handle("PipeOp", function(player: Player, p: any)
		if not materialAllowed(player, p.finish) then
			return { ok = false, reason = "locked_material" }
		end
		return run(player, "PipeOp", p, Ops.pipe, if p.op == "add" then "pipe_built" else nil)
	end)
end

return Decor
