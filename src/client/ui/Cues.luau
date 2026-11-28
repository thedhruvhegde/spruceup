--!strict
--[[
	ui/Cues — decoupled audio-cue bridge. Components call Cues.play("tap");
	the Audio controller installs the real player with Cues.setPlayer(fn).
	Until then (or with no asset ids) cues are silent.
]]
local Cues = {}

local player: ((string) -> ())? = nil

function Cues.setPlayer(fn: ((string) -> ())?)
	player = fn
end

function Cues.play(name: string)
	local p = player
	if p then
		local ok, err = pcall(p, name)
		if not ok then
			warn("[UI] cue failed: " .. tostring(err))
		end
	end
end

return Cues
