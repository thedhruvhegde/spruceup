--!strict
--[[
	Audio — UI cue sounds and per-phase music.

	No audio assets exist yet: every id in data/ui.json "audio" is 0, which
	means "silent". When an id is filled in, the cue starts playing with no
	code change. Volumes scale with Settings (sfxVolume / musicVolume) and
	cues can be turned off entirely (settings.uiCues).

	Audio:play(name)  -- also installed as ui/Cues' player for components
]]
local SoundService = game:GetService("SoundService")

local Client = script.Parent.Parent
local UI = Client:WaitForChild("ui")
local Theme = require(UI:WaitForChild("Theme")) :: any
local Store = require(UI:WaitForChild("Store")) :: any
local Cues = require(UI:WaitForChild("Cues")) :: any

local Audio = { Priority = 2 }

local sounds: { [string]: Sound } = {}
local music: Sound? = nil
local musicKey: string? = nil

local function cueSound(name: string): Sound?
	local existing = sounds[name]
	if existing then
		return existing
	end
	local cue = Theme.tokens.audio.cues[name]
	if not cue or not cue.id or cue.id == 0 then
		return nil
	end
	local s = Instance.new("Sound")
	s.Name = "UICue_" .. name
	s.SoundId = "rbxassetid://" .. tostring(cue.id)
	s.Volume = cue.volume or 0.5
	s.Parent = SoundService
	sounds[name] = s
	return s
end

function Audio:play(name: string)
	local st = Store.settings
	if not st.uiCues or st.sfxVolume <= 0 then
		return
	end
	local s = cueSound(name)
	if not s then
		return -- silent fallback (no asset id yet)
	end
	local cue = Theme.tokens.audio.cues[name]
	s.Volume = (cue.volume or 0.5) * st.sfxVolume
	SoundService:PlayLocalSound(s)
end

local PHASE_MUSIC = {
	Intermission = "lobby",
	Briefing = "lobby",
	Build = "build",
	Practice = "build",
	Freeplay = "build",
	Lockout = "build",
	Tour = "tour",
	Results = "results",
}

local function updateMusic()
	local key = PHASE_MUSIC[Store.phaseName()]
	local id = key and Theme.tokens.audio.music[key] or 0
	if key == musicKey and music then
		music.Volume = 0.5 * Store.settings.musicVolume
		return
	end
	musicKey = key
	if music then
		music:Stop()
		music:Destroy()
		music = nil
	end
	if id == 0 then
		return
	end
	local m = Instance.new("Sound")
	m.Name = "UIMusic"
	m.SoundId = "rbxassetid://" .. tostring(id)
	m.Looped = true
	m.Volume = 0.5 * Store.settings.musicVolume
	m.Parent = SoundService
	m:Play()
	music = m
end

function Audio:Init(_registry: any)
	Cues.setPlayer(function(name: string)
		Audio:play(name)
	end)
end

function Audio:Start()
	Store.PhaseChanged:connect(function()
		updateMusic()
		Audio:play("phase")
	end)
	Store.SettingsChanged:connect(updateMusic)
	updateMusic()
end

return Audio
