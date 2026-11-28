--!strict
--[[
	Camera — owns workspace.CurrentCamera while the tour, highlight reel or
	photo mode needs it, then hands it back (CameraType restored).

	Camera:take(owner) / :release(owner)     only the newest owner drives it
	Camera:playShots(owner, shots, startClock, bounds, onDone?)
	    shots from Shared/UI/TourPath; startClock is the os.clock() at slot
	    start; reduced motion -> static cuts (TourPath.sample handles it).
	Camera:stop(owner)                        stops playback, keeps ownership
	Camera:set(owner, cframe)                 direct placement (photo mode)
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local TourPath =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI"):WaitForChild("TourPath")) :: any

local CameraController = { Priority = 10 }

local BIND = "SpruceUpCinematic"
local owners: { string } = {}
local saved: any = nil
local playing: any = nil

local function cam(): Camera
	return workspace.CurrentCamera
end

local function top(): string?
	return owners[#owners]
end

local function v3(t: { number }): Vector3
	return Vector3.new(t[1], t[2], t[3])
end

function CameraController:take(owner: string)
	if table.find(owners, owner) == nil then
		table.insert(owners, owner)
	end
	local c = cam()
	if saved == nil then
		saved = { type = c.CameraType, fov = c.FieldOfView, subject = c.CameraSubject }
	end
	c.CameraType = Enum.CameraType.Scriptable
	c.FieldOfView = Theme.tokens.tour.fov or 60
end

function CameraController:stop(owner: string)
	if playing and playing.owner == owner then
		playing = nil
		RunService:UnbindFromRenderStep(BIND)
	end
end

function CameraController:release(owner: string)
	self:stop(owner)
	local i = table.find(owners, owner)
	if i then
		table.remove(owners, i)
	end
	if #owners == 0 and saved then
		local c = cam()
		c.CameraType = saved.type
		c.FieldOfView = saved.fov
		if saved.subject and saved.subject.Parent then
			c.CameraSubject = saved.subject
		end
		saved = nil
	end
end

function CameraController:isOwned(): boolean
	return #owners > 0
end

function CameraController:set(owner: string, cf: CFrame)
	if top() == owner then
		cam().CFrame = cf
	end
end

function CameraController:playShots(
	owner: string,
	shots: any,
	startClock: number,
	bounds: any,
	onDone: (() -> ())?
)
	self:stop(owner)
	if top() ~= owner then
		self:take(owner)
	end
	playing = { owner = owner }
	local me = playing
	local duration = shots[#shots].t1
	RunService:BindToRenderStep(BIND, Enum.RenderPriority.Camera.Value + 1, function()
		if playing ~= me then
			return
		end
		local t = os.clock() - startClock
		local pos, look = TourPath.sample(shots, t, Theme.reducedMotion(), bounds)
		local p, l = v3(pos), v3(look)
		if (l - p).Magnitude > 0.01 then
			cam().CFrame = CFrame.lookAt(p, l)
		end
		if t >= duration then
			self:stop(owner)
			if onDone then
				task.spawn(onDone)
			end
		end
	end)
end

function CameraController:Init(_registry: any) end
function CameraController:Start() end

return CameraController
