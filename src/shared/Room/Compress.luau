--!strict
--[[
	Room/Compress — pure LZW over bytes, packed into a safe 64-char alphabet
	(A-Z a-z 0-9 - _ : URL / JSON / DataStore safe, no quotes or backslashes).

	Compress.pack(s) -> string                 any byte string
	Compress.unpack(packed, rawLen, maxRaw?) -> string
	    errors unless the output is exactly `rawLen` bytes; never produces more
	    than min(rawLen, maxRaw) bytes (default Compress.MAX_RAW = 262144) and
	    never holds a dictionary larger than Compress.MAX_CODES entries, so
	    memory is bounded by O(rawLen + MAX_CODES) whatever the input.

	Codes: dictionary starts with the 256 single bytes; it grows by one entry
	per emitted code until MAX_CODES (4096, 12 bits), then freezes. The code
	width for the k-th code is bitlen(min(256 + k - 1, MAX_CODES)), which the
	decoder derives from k alone. Bits are written LSB first, 6 per char.
]]

local Compress = {}

Compress.MAX_CODES = 4096
Compress.MAX_RAW = 262144

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local CHARS: { string } = {}
local INDEX: { [number]: number } = {}
for i = 1, 64 do
	local c = string.sub(ALPHABET, i, i)
	CHARS[i - 1] = c
	INDEX[string.byte(c)] = i - 1
end

local function bitlen(n: number): number
	-- bits needed for values 0 .. n-1
	local b = 0
	while (2 ^ b) < n do
		b += 1
	end
	return b
end

local function width(k: number): number
	return bitlen(math.min(256 + k - 1, Compress.MAX_CODES))
end

function Compress.pack(s: string): string
	local out: { string } = {}
	local acc, nbits = 0, 0
	local function emit(code: number, w: number)
		acc += code * (2 ^ nbits)
		nbits += w
		while nbits >= 6 do
			local d = acc % 64
			table.insert(out, CHARS[d])
			acc = (acc - d) / 64
			nbits -= 6
		end
	end
	local n = #s
	if n == 0 then
		return ""
	end
	local dict: { [string]: number } = {}
	for i = 0, 255 do
		dict[string.char(i)] = i
	end
	local nextCode = 256
	local k = 0
	local cur = string.sub(s, 1, 1)
	for i = 2, n do
		local c = string.sub(s, i, i)
		local cand = cur .. c
		if dict[cand] ~= nil then
			cur = cand
		else
			k += 1
			emit(dict[cur], width(k))
			if nextCode < Compress.MAX_CODES then
				dict[cand] = nextCode
				nextCode += 1
			end
			cur = c
		end
	end
	k += 1
	emit(dict[cur], width(k))
	if nbits > 0 then
		table.insert(out, CHARS[acc % 64])
	end
	return table.concat(out)
end

function Compress.unpack(packed: string, rawLen: number, maxRaw: number?): string
	local cap = math.min(rawLen, maxRaw or Compress.MAX_RAW)
	if type(rawLen) ~= "number" or rawLen % 1 ~= 0 or rawLen < 0 or rawLen > cap then
		error("compress: bad length")
	end
	if rawLen == 0 then
		if #packed ~= 0 then
			error("compress: trailing data")
		end
		return ""
	end
	local dict: { string } = {}
	for i = 0, 255 do
		dict[i + 1] = string.char(i)
	end
	local pos, acc, nbits = 1, 0, 0
	local function read(w: number): number
		while nbits < w do
			local b = string.byte(packed, pos)
			local d = b and INDEX[b]
			if d == nil then
				error("compress: truncated or bad char")
			end
			acc += d * (2 ^ nbits)
			nbits += 6
			pos += 1
		end
		local m = 2 ^ w
		local v = acc % m
		acc = (acc - v) / m
		nbits -= w
		return v
	end
	local out: { string } = {}
	local produced = 0
	local k = 1
	local code = read(width(k))
	local prev = dict[code + 1]
	if prev == nil then
		error("compress: bad first code")
	end
	table.insert(out, prev)
	produced += #prev
	while produced < rawLen do
		k += 1
		code = read(width(k))
		local size = #dict
		local entry: string
		if code < size then
			entry = dict[code + 1]
		elseif code == size and size < Compress.MAX_CODES then
			entry = prev .. string.sub(prev, 1, 1)
		else
			error("compress: bad code")
		end
		produced += #entry
		if produced > rawLen then
			error("compress: output longer than declared")
		end
		table.insert(out, entry)
		if size < Compress.MAX_CODES then
			table.insert(dict, prev .. string.sub(entry, 1, 1))
		end
		prev = entry
	end
	-- only zero padding bits may remain
	if pos <= #packed or acc ~= 0 then
		error("compress: trailing data")
	end
	return table.concat(out)
end

return Compress
