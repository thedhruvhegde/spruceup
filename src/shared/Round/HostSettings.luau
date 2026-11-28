--!strict
--[[
	Round/HostSettings — VIP (private) server host settings (pure).

	Perks only: they change timing, variant and theme choice for everyone on
	the private server, never a score. The service checks that the caller is
	game.PrivateServerOwnerId before calling HostSettings.apply.

	HostSettings.apply(current, req, opts) -> (ok, reason?, settings)
	  req   { buildSeconds: int?, variant: RoundVariant?, themeId: string?, clear: boolean? }
	        a field set to the string "auto" (variant / themeId) or 0 (buildSeconds)
	        removes that override; clear = true removes all of them
	  opts  { buildRange: {min, max}, themes: {[id]: ThemeDef}, today: "YYYY-MM-DD",
	          isAvailable: (theme, today) -> boolean, isVariant: (v) -> boolean }
	  reasons: bad_build_time, bad_variant, unknown_theme, theme_unavailable
]]

export type Settings = { buildSeconds: number?, variant: string?, themeId: string? }

export type Request = { buildSeconds: number?, variant: string?, themeId: string?, clear: boolean? }

export type Options = {
	buildRange: { number },
	themes: { [string]: any },
	today: string,
	isAvailable: (theme: any, today: string) -> boolean,
	isVariant: (v: any) -> boolean,
}

local HostSettings = {}

function HostSettings.apply(current: Settings?, req: Request, opts: Options): (boolean, string?, Settings)
	local cur: Settings = if current then table.clone(current) else {} :: Settings
	if req.clear then
		cur = {} :: Settings
	end
	local out: Settings = table.clone(cur)
	if req.buildSeconds ~= nil then
		local b = req.buildSeconds :: number
		if b == 0 then
			out.buildSeconds = nil
		else
			local lo, hi = opts.buildRange[1] or 60, opts.buildRange[2] or 600
			if type(b) ~= "number" or b ~= math.floor(b) or b < lo or b > hi then
				return false, "bad_build_time", cur
			end
			out.buildSeconds = b
		end
	end
	if req.variant ~= nil then
		if req.variant == "auto" then
			out.variant = nil
		elseif not opts.isVariant(req.variant) then
			return false, "bad_variant", cur
		else
			out.variant = req.variant
		end
	end
	if req.themeId ~= nil then
		if req.themeId == "auto" then
			out.themeId = nil
		else
			local theme = opts.themes[req.themeId :: string]
			if theme == nil then
				return false, "unknown_theme", cur
			elseif not opts.isAvailable(theme, opts.today) then
				return false, "theme_unavailable", cur
			end
			out.themeId = req.themeId
		end
	end
	return true, nil, out
end

return HostSettings
