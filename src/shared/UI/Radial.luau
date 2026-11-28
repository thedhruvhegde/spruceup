--!strict
--[[
	UI/Radial — controller radial-menu maths (pure).
	Thumbstick (x right, y up, each -1..1) -> sector index 1..n, clockwise
	from 12 o'clock; nil inside the dead zone.
]]

local Radial = {}

function Radial.index(x: number, y: number, n: number, deadzone: number): number?
	if n <= 0 or (x * x + y * y) < deadzone * deadzone then
		return nil
	end
	-- angle clockwise from up
	local a = math.atan2(x, y)
	if a < 0 then
		a += 2 * math.pi
	end
	local sector = 2 * math.pi / n
	return (math.floor((a + sector / 2) / sector) % n) + 1
end

-- Centre position (UDim2 scale space, 0.5/0.5 centre) for item i of n.
function Radial.position(i: number, n: number, radius: number): (number, number)
	local a = ((i - 1) / n) * 2 * math.pi
	return 0.5 + math.sin(a) * radius, 0.5 - math.cos(a) * radius
end

return Radial
