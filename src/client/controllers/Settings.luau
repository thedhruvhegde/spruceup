--!strict
--[[
	Settings — accessibility and audio settings panel.

	Text size (steps from data/ui.json), reduced motion, colour-blind-safe
	palette, audio cue toggle, music and effects volume. Changes apply
	instantly (Theme.apply) and persist through Economy's `SaveSettings`
	remote (debounced 2 s; Data stores profile.settings). Loaded settings
	arrive via GetProfileView in UIShell.

	Settings:open() / :close() / :toggle(); other controllers call open().
]]
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Modal = require(UI:WaitForChild("Modal")) :: any
local Slider = require(UI:WaitForChild("Slider")) :: any
local Toggle = require(UI:WaitForChild("Toggle")) :: any
local Button = require(UI:WaitForChild("Button")) :: any
local Util = require(UI:WaitForChild("Util")) :: any
local SafeNet = require(UI:WaitForChild("SafeNet")) :: any

local SharedUI = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("UI")
local SettingsModel = require(SharedUI:WaitForChild("Settings")) :: any
local TextScale = require(SharedUI:WaitForChild("TextScale")) :: any

local SettingsController = { Priority = 3 }

local modal: any = nil
local saveToken = 0

local function persist()
	saveToken += 1
	local my = saveToken
	task.delay(2, function()
		if my ~= saveToken then
			return
		end
		local res = SafeNet.invoke("SaveSettings", SettingsModel.toWire(Store.settings))
		if type(res) == "table" and res.ok == false and res.reason ~= "unavailable" then
			warn("[UI] SaveSettings failed: " .. tostring(res.reason))
		end
	end)
end

local function set(key: string, value: any)
	local nextS = SettingsModel.with(Store.settings, key, value)
	if SettingsModel.equal(nextS, Store.settings) then
		return
	end
	Store.settings = nextS
	Theme.apply(nextS)
	Store.SettingsChanged:fire(nextS)
	persist()
end

function SettingsController:set(key: string, value: any)
	set(key, value)
end

function SettingsController:open()
	if modal then
		return
	end
	local s = Store.settings
	local steps = Theme.tokens.text.scaleSteps
	modal = Modal.open({
		title = "Settings",
		width = 440,
		onClose = function()
			modal = nil
		end,
		build = function(content: Frame)
			-- Text size: discrete steps, shown as a sample line in the chosen size.
			local sizeRow = Util.create("Frame", {
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, Theme.tap()),
				LayoutOrder = 1,
				Parent = content,
			})
			Util.list(
				Enum.FillDirection.Horizontal,
				8,
				Enum.HorizontalAlignment.Left,
				Enum.VerticalAlignment.Center
			).Parent =
				sizeRow
			local sample = Util.create("TextLabel", {
				BackgroundTransparency = 1,
				Text = "Text size Aa",
				TextXAlignment = Enum.TextXAlignment.Left,
				Size = UDim2.new(1, -120, 1, 0),
				LayoutOrder = 1,
				Parent = sizeRow,
			})
			Theme.text(sample, "body", "ink")
			Button.new({
				text = "A−",
				layoutOrder = 2,
				parent = sizeRow,
				onActivated = function()
					set("textScale", TextScale.stepScale(Theme.tokens.text, Store.settings.textScale, -1))
				end,
			})
			Button.new({
				text = "A+",
				layoutOrder = 3,
				parent = sizeRow,
				onActivated = function()
					local nextScale = TextScale.stepScale(Theme.tokens.text, Store.settings.textScale, 1)
					set("textScale", math.min(nextScale, steps[#steps]))
				end,
			})
			Toggle.new({
				label = "Reduce motion (static camera cuts, no bounces)",
				value = s.reducedMotion,
				layoutOrder = 2,
				parent = content,
				onChanged = function(v)
					set("reducedMotion", v)
				end,
			})
			Toggle.new({
				label = "Colour-blind friendly colours",
				value = s.colorblind,
				layoutOrder = 3,
				parent = content,
				onChanged = function(v)
					set("colorblind", v)
				end,
			})
			Toggle.new({
				label = "Sound cues",
				value = s.uiCues,
				layoutOrder = 4,
				parent = content,
				onChanged = function(v)
					set("uiCues", v)
				end,
			})
			local pct = function(v: number): string
				return `{math.floor(v * 100 + 0.5)}%`
			end
			Slider.new({
				label = "Music",
				min = 0,
				max = 1,
				step = 0.05,
				value = s.musicVolume,
				format = pct,
				layoutOrder = 5,
				parent = content,
				onChanged = function(v, final)
					if final then
						set("musicVolume", v)
					end
				end,
			})
			Slider.new({
				label = "Effects",
				min = 0,
				max = 1,
				step = 0.05,
				value = s.sfxVolume,
				format = pct,
				layoutOrder = 6,
				parent = content,
				onChanged = function(v, final)
					if final then
						set("sfxVolume", v)
					end
				end,
			})
		end,
		actions = { { text = "Done" } },
	})
end

function SettingsController:close()
	if modal then
		modal.close()
		modal = nil
	end
end

function SettingsController:toggle()
	if modal then
		self:close()
	else
		self:open()
	end
end

function SettingsController:Init(_registry: any) end

function SettingsController:Start() end

return SettingsController
