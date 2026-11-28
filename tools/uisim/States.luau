--!strict
--[[
	tools/uisim/States.luau — drives the REAL client controllers through every screen state.

	A track boots one client (ClientStub) with a fixture recorded from the real server and walks
	its states in timeline order. Each state's `run(h)` moves the client there through the same
	entry points a player uses: server events from the fixture timeline (PhaseChanged, Briefing,
	TwistDealt, TourSchedule, Results ...), controller APIs (Palette:setSnap, Inventory:openInfo,
	Build:select, PipeKit:open ...) and clicks on the real buttons (found by their text).
	`h` is a helper bound to the client (see Helpers below).

	  States.TRACKS     -- { { id, fixture, boot?, states = { {id, title, run} } } }
]]
local roblox = require("@lune/roblox")
local Layout = require("./Layout")

local REnum = roblox.Enum

local States = {}

-- ------------------------------------------------------------------ helpers

local Helpers = {}
Helpers.__index = Helpers

function States.helpers(cs: any): any
	return setmetatable({ cs = cs, pushed = {}, t = 0 }, Helpers)
end

-- Replays fixture events up to fixture time t (seconds), keeping the client clock in step.
function Helpers:replayUntil(t: number)
	local cs = self.cs
	local w = cs.w
	for i, e in cs.fixture.events do
		if not self.pushed[i] and e.t <= t then
			self.pushed[i] = true
			if e.t > w.now then
				w:pump(e.t)
			end
			cs:push(e.name, e.payload)
			w:pump(w.now)
		end
	end
	if t > w.now then
		w:pump(t)
	end
	cs:advance(0.6)
	self.t = t
end

function Helpers:controller(name: string): any
	return self.cs:controller(name)
end

function Helpers:ui(name: string): any
	return self.cs.w:requireModule("StarterPlayer.StarterPlayerScripts.Client.ui." .. name)
end

function Helpers:call(ctrl: string, method: string, ...: any): ...any
	local c = self:controller(ctrl)
	local f = c[method]
	assert(type(f) == "function", ctrl .. ":" .. method .. " does not exist")
	local args = table.pack(...)
	local res = table.pack(self.cs:run(function()
		return f(c, table.unpack(args, 1, args.n))
	end))
	return table.unpack(res, 1, res.n)
end

-- all GuiObjects visible in the current layout whose own text (or a child label's) matches
function Helpers:findAll(pred: (any, any) -> boolean): { any }
	local L = self.cs:layout()
	local out = {}
	for _, n in L.nodes do
		if Layout.visible(n) and pred(n.inst, n) then
			table.insert(out, n.inst)
		end
	end
	return out
end

local function ownText(inst: any): string
	local t = rawget(inst, "__props").Text
	return if type(t) == "string" then t else ""
end

function Helpers:button(pattern: string, plain: boolean?): any
	local L = self.cs:layout()
	local best = nil
	for _, n in L.nodes do
		if Layout.visible(n) and Layout.isA(n.inst, "GuiButton") then
			local txt = ownText(n.inst)
			local hit = string.find(txt, pattern, 1, plain) ~= nil
			if not hit then
				for _, d in n.inst:GetDescendants() do
					if Layout.isText(d) and string.find(ownText(d), pattern, 1, plain) then
						local dn = L.byInst[d]
						if dn and dn.x and Layout.visible(dn) then
							hit = true
							break
						end
					end
				end
			end
			if hit then
				best = n.inst -- last painted wins (topmost)
			end
		end
	end
	return best
end

function Helpers:click(pattern: string, plain: boolean?): boolean
	local b = self:button(pattern, plain)
	if b == nil then
		return false
	end
	self.cs:click(b)
	self.cs:advance(0.4)
	return true
end

function Helpers:clickInst(inst: any)
	self.cs:click(inst)
	self.cs:advance(0.4)
end

-- closes every open Modal through its ButtonB binding (what the ✕ / back does)
function Helpers:closeModals()
	local cs = self.cs
	for _ = 1, 6 do
		local any = false
		for name, a in cs.actions do
			if string.find(name, "Modal") and type(a.fn) == "function" then
				any = true
				cs:run(function()
					a.fn(name, REnum.UserInputState.Begin, { KeyCode = REnum.KeyCode.ButtonB })
				end)
				break
			end
		end
		if not any then
			break
		end
		cs:advance(0.5)
	end
end

function Helpers:advance(dt: number)
	self.cs:advance(dt)
end

function Helpers:push(name: string, payload: any)
	self.cs:push(name, payload)
	self.cs:advance(0.5)
end

function Helpers:roomItems(): { number }
	local b = self:controller("Build")
	local room = b:getRoom()
	local uids = {}
	if room and room.items then
		for uid in room.items do
			table.insert(uids, uid)
		end
	end
	table.sort(uids)
	return uids
end

-- first placed item whose definition has a property (e.g. "light", "slots")
function Helpers:findItem(pred: (any, any) -> boolean): number?
	local b = self:controller("Build")
	local room = b:getRoom()
	local Config = self.cs:module("ReplicatedStorage.Shared.Config")
	local items = Config.items()
	for _, uid in self:roomItems() do
		local placed = room.items[uid]
		local def = items[placed.itemId]
		if def and pred(def, placed) then
			return uid
		end
	end
	return nil
end

-- scrolls the nearest ScrollingFrame so the first visible-or-clipped text matching pattern is at its top
function Helpers:scrollTo(pattern: string): boolean
	local L = self.cs:layout()
	for _, n in L.nodes do
		if n.text and string.find(n.text.str, pattern) then
			local p = n.parent
			while p and p.class ~= "ScrollingFrame" do
				p = p.parent
			end
			if p and p.canvas then
				local inst = p.inst
				local cur = rawget(inst, "__props").CanvasPosition or roblox.Vector2.zero
				local dy = (n.y - p.y) / (n.scale or 1) - 8
				self.cs:run(function()
					inst.CanvasPosition = roblox.Vector2.new(cur.X, math.max(0, cur.Y + dy))
				end)
				self.cs:advance(0.3)
				return true
			end
		end
	end
	return false
end

function Helpers:setText(inst: any, text: string)
	self.cs:run(function()
		inst.Text = text
	end)
	self.cs:advance(0.5)
end

States.Helpers = Helpers

-- ------------------------------------------------------------------ states

local function enterBuild(h: any)
	-- the fixture's mid-build room (recorded from the real server near the end of Build)
	local sync = h.cs:lastFixture("RoomSync", "Build")
	if sync then
		h:push("RoomSync", sync)
	end
	h:closeModals()
	h:call("Palette", "setMode", "items")
	h:call("Palette", "setSnap", "half")
	pcall(function()
		h:call("Build", "clearSelection")
	end)
end

local TWIST = {
	{
		id = "lobby_theme_vote",
		title = "Lobby: theme vote",
		run = function(h)
			h:replayUntil(2)
		end,
	},
	{
		id = "briefing",
		title = "Briefing (twist round)",
		run = function(h)
			h:replayUntil(21)
		end,
	},
	{
		id = "build_palette_half",
		title = "Build: palette at half",
		run = function(h)
			h:replayUntil(31)
			enterBuild(h)
		end,
	},
	{
		id = "build_palette_peek",
		title = "Build: palette at peek",
		run = function(h)
			h:call("Palette", "setSnap", "peek")
		end,
	},
	{
		id = "build_palette_full",
		title = "Build: palette at full",
		run = function(h)
			h:call("Palette", "setSnap", "full")
		end,
	},
	{
		id = "inventory_filters",
		title = "Inventory: filters sheet",
		run = function(h)
			h:call("Palette", "setSnap", "half")
			h:call("Inventory", "openFilters")
		end,
	},
	{
		id = "inventory_info",
		title = "Inventory: item info card",
		run = function(h)
			h:closeModals()
			local Config = h.cs:module("ReplicatedStorage.Shared.Config")
			local id = nil
			do
				local all = {}
				for _, def in Config.items() do
					table.insert(all, def)
				end
				table.sort(all, function(a, b)
					return a.id < b.id
				end)
				for _, def in all do
					if def.slots and #def.slots >= 2 then
						id = def.id
						break
					end
				end
				id = id or (all[1] and all[1].id)
			end
			assert(id, "no catalog item for the info card")
			h:call("Inventory", "openInfo", id)
		end,
	},
	{
		id = "inventory_empty",
		title = "Inventory: empty search",
		run = function(h)
			h:closeModals()
			local boxes = h:findAll(function(inst)
				return Layout.isA(inst, "TextBox")
			end)
			assert(#boxes > 0, "no search box")
			h:setText(boxes[1], "zzqx")
		end,
	},
	{
		id = "selection_fine",
		title = "Selection toolbar, fine mode",
		run = function(h)
			local boxes = h:findAll(function(inst)
				return Layout.isA(inst, "TextBox")
			end)
			if boxes[1] then
				h:setText(boxes[1], "")
			end
			local uid = h:findItem(function(def)
				return def.slots ~= nil and #def.slots > 0 and def.light == nil
			end) or h:roomItems()[1]
			assert(uid, "the room has no items")
			h:call("Build", "select", uid)
			h:advance(0.5)
			h:call("Build", "setFineMode", true)
		end,
	},
	{
		id = "pattern_picker",
		title = "Item context: slot pattern picker",
		run = function(h)
			h:call("Build", "setFineMode", false)
			h:call("Palette", "setSnap", "full")
			if not h:scrollTo("^[Pp][Rr][Ii][Nn][Tt]$") then
				error("no Print (pattern) section in the item context")
			end
		end,
	},
	{
		id = "room_windows",
		title = "Room view: windows",
		run = function(h)
			h:closeModals()
			pcall(function()
				h:call("Build", "clearSelection")
			end)
			h:call("Palette", "setMode", "room")
			h:call("Palette", "setSnap", "full")
			if not (h:click("Windows") or h:click("Window")) then
				error("no Windows button in the room view")
			end
		end,
	},
	{
		id = "painting_studio",
		title = "Painting studio",
		run = function(h)
			h:closeModals()
			h:call("Palette", "setMode", "draw")
			h:call("Palette", "setSnap", "half")
		end,
	},
	{
		id = "pipe_kit",
		title = "Pipe kit",
		run = function(h)
			h:call("Palette", "setMode", "room")
			h:call("PipeKit", "open")
		end,
	},
	{
		id = "twist_dealt",
		title = "Twist card dealt mid-build",
		run = function(h)
			pcall(function()
				h:call("PipeKit", "close")
			end)
			h:call("Palette", "setMode", "items")
			h:replayUntil(124.5)
		end,
	},
	{
		id = "photo_mode",
		title = "Photo mode",
		run = function(h)
			h:advance(6)
			h:call("PhotoMode", "enter")
		end,
	},
	{
		id = "settings",
		title = "Settings",
		run = function(h)
			h:call("PhotoMode", "exit")
			h:call("Settings", "open")
		end,
	},
	{
		id = "toasts",
		title = "Toasts (notices)",
		run = function(h)
			h:closeModals()
			h:push("Notice", { code = "streak_reward", args = { day = 3, coins = 30 } })
			h:push("Notice", { code = "quest_complete", args = { title = "Place 10 lights", coins = 50 } })
			local Toast = h:ui("Toast")
			h.cs:run(function()
				Toast.show("Saved to your gallery: Cozy corner", "good")
			end)
		end,
	},
	{
		id = "tour",
		title = "Tour: voting on a room",
		run = function(h)
			h:replayUntil(279)
			h:advance(2)
		end,
	},
	{
		id = "results",
		title = "Results: podium",
		run = function(h)
			h:replayUntil(343)
			h:advance(3)
		end,
	},
	{
		id = "lobby_next_round",
		title = "Lobby: variant + theme vote",
		run = function(h)
			h:replayUntil(363)
			h:advance(1)
		end,
	},
}

local TOURNAMENT = {
	{
		id = "standings",
		title = "Tournament standings",
		run = function(h)
			h:replayUntil(284)
			h:advance(2)
		end,
	},
}

local HOST = {
	{
		id = "host_settings",
		title = "Host settings (VIP server owner)",
		run = function(h)
			h:replayUntil(2)
			h:call("RoundsUI", "openHost")
		end,
	},
}

local TUTORIAL = {
	{
		id = "tutorial",
		title = "Tutorial (first practice)",
		run = function(h)
			h:replayUntil(1)
			local now = h.cs.w.epoch + h.cs.w.now
			h:push("PhaseChanged", {
				phase = "Practice",
				mode = "Freeplay",
				role = "builder",
				roundId = "practice1",
				startedAt = now,
				endsAt = now + 600,
			})
			h:advance(2)
		end,
	},
}

States.TRACKS = {
	{ id = "round", fixture = "twist", states = TWIST },
	{ id = "series", fixture = "tournament", states = TOURNAMENT },
	{
		id = "host",
		fixture = "classic",
		boot = function(cs: any)
			local gp = rawget(cs.w.game, "__props")
			gp.PrivateServerId = "vip-1"
			gp.PrivateServerOwnerId = cs.player.UserId
		end,
		states = HOST,
	},
	{ id = "tutorial", fixture = "classic", states = TUTORIAL },
}

return States
