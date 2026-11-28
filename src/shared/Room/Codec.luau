--!strict
--[[
	Room/Codec — compact, exact string encoding of a full RoomState
	(items, finishes, ambient, canvases, pipes, tweaks). Used for tour
	snapshots, gallery saves and share codes (brief §15: < 20 KB).

	Codec.encode(room, opts?) -> string     opts.form = "raw" | "compressed" | nil (shorter)
	Codec.decode(s, bounds?) -> RoomState   errors on malformed input; validates ints/enums/colours,
	                                        clamps light/ambient floats into bounds (limits.json)
	Codec.tryDecode(s, bounds?) -> (boolean, RoomState | string)
	Codec.VERSION

	Format "R1" .. stringTable .. body, all printable ASCII except the raw
	bytes of interned strings (room name etc., which are length-prefixed).
	  * unsigned ints: little-endian base-32 varints over a 64-char alphabet
	    (chars 0..31 terminate, 32..63 continue).
	  * numbers: integers are zigzag*2 (even); anything else is 1 followed by
	    the shortest "%.Ng" string that round-trips exactly.
	  * every string (ids, enums, colours, names) is interned once and then
	    referenced by index.
	  * canvas runs {index 0..16, run >= 1} pack into one varint
	    (index + 17 * (run - 1)), so a 1024-run canvas costs ~1-2 KB worst case.
	Only fields declared in Types.RoomState are kept; unknown extras are dropped.

	R2 (wave 2) adds, per item, the light's `anim` / `animSpeed` and a
	transform bit set (1 angle, 2 fine, 4 scale) followed by those values.
	R2 also carries the wave-2 decor fields: WallCanvas.palette; wall
	accent / treatment / secondColor / splitHeight / stencil / stencilSpacing /
	stencilScale (bit set after the wave-1 wall bits); floor pattern /
	patternColor / patternScale / border {enabled, color, width, inset}.
	Canvases whose runs are all maximal may use a DENSE pixel block: 3 pixels
	(17 values each) in 2 chars of a 92-char printable alphabet (no quote or
	backslash), chosen per canvas only when smaller. Enums are validated against
	Codec.DECOR (mirrors data/decor.json; a test checks they agree): unknown wall
	patterns become "plain", unknown treatments / floor patterns / palette ids are
	dropped; numbers are clamped (splitHeight, stencil spacing/scale, pattern
	scale, border width/inset) and colours must be #RRGGBB.
	"R1" strings still decode (no transforms).

	R3 / Z3 (wave 3):
	  "R3" .. uint(mainLen) .. main .. blob      raw
	  "Z3" .. uint(mainLen) .. uint(packedLen) .. Compress.pack(main) .. blob
	  main = string table + body; blob = the dense canvas pixel blocks, kept
	  out of the compressor (noise does not compress). encode() picks the
	  shorter form. Decoding is bounded: mainLen <= Codec.MAX_MAIN (128 KB),
	  blob <= Codec.MAX_BLOB, and Compress.unpack never produces more than the
	  declared length nor keeps more than 4096 dictionary entries.
	  The string table carries a colour bitmap (one bit per entry) so packed
	  "#RRGGBB" entries cost 4 chars. Per item: the colour slot-name list, the
	  whole materials map ("slot=material/wood/glass;...") and the pattern
	  layout ("slot=id/scale;...") are each interned as one canonical string
	  (explicit pairs when a key is not a plain id); placedAt is a delta of
	  thousandths from the previous item when exact.
	  New fields: RoomState.windows {[slot]: WindowFinish}, PlacedItem.patterns
	  {[slot]: SlotPattern}, MaterialChoice.glass. Decode checks the enums
	  (Codec.WINDOW_STYLES / GLASS_TYPES / TREATMENTS mirror Types.luau): an
	  unknown style becomes "classic", unknown glass "clear", an unknown
	  treatment or a glass type on a non-glass material is dropped; pattern ids
	  must be plain ids ("none" is dropped), scale is clamped to 0.5..2, and
	  colours must be #RRGGBB. Decoding clamps the wave-2
	fields: angle -> integer 0..359, fine -> integers within +-fineMax
	(default 3), scale -> scaleRange (default 0.75..1.25), animSpeed ->
	lightAnimSpeed (default 0.25..4); an unknown anim becomes nil.
]]

local Types = require("../Types")

type RoomState = Types.RoomState
type PlacedItem = Types.PlacedItem

local Codec = {}
Codec.VERSION = "R3" -- raw form; "Z3" is the same payload LZW-compressed (Room/Compress)
-- Older versions still decoded (gallery saves, share codes).
local KNOWN_VERSIONS = { R1 = 1, R2 = 2, R3 = 3, Z3 = 3 }
local Compress = require("./Compress")
-- bounds on a decoded payload (fuzz safety): main section and dense blob
Codec.MAX_MAIN = 131072
Codec.MAX_BLOB = 65536

local ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
local CHARS: { string } = {}
local INDEX: { [number]: number } = {}
for i = 1, 64 do
	local c = string.sub(ALPHABET, i, i)
	CHARS[i - 1] = c
	INDEX[string.byte(c)] = i - 1
end

-- Dense canvas alphabet: printable ASCII 33..126 minus '"' and '\\' (92 chars).
local DENSE: { string } = {}
local DENSE_INDEX: { [number]: number } = {}
for b = 33, 126 do
	if b ~= 34 and b ~= 92 then
		table.insert(DENSE, string.char(b))
		DENSE_INDEX[b] = #DENSE - 1
	end
end
local DENSE_BASE = #DENSE -- 92; 92^2 = 8464 >= 17^3 = 4913

--- Wave-2 decor enums (mirror data/decor.json; tests/unit/room/CodecDecor checks it).
Codec.DECOR = {
	wallPatterns = {
		"plain",
		"stripes",
		"damask",
		"geometric",
		"floral",
		"checker",
		"herringbone",
		"plaid",
		"polka",
		"chevron",
		"scallop",
		"terrazzo",
		"brick_print",
		"wood_panel",
	},
	treatments = { "split", "ombre" }, -- "solid" is stored as nil
	floorPatterns = {
		"checker",
		"plaid",
		"polka",
		"chevron",
		"terrazzo",
		"brick_print",
		"wood_panel",
		"herringbone",
		"scallop",
	}, -- "none" is stored as nil
	palettes = {
		"classic",
		"pastel_dream",
		"forest_walk",
		"ocean_deep",
		"sunset_glow",
		"spooky_cute",
		"candy_pop",
		"cosmic_night",
	},
	splitHeight = { 0.15, 0.85 },
	stencilSpacing = { 4, 24 },
	stencilScale = { 0.5, 2 },
	floorPatternScale = { 0.5, 2 },
	borderWidth = { 0.25, 3 },
	borderInset = { 0, 4 },
}

-- ------------------------------------------------------------------ writer

type Writer = {
	parts: { string },
	strings: { string },
	stringIndex: { [string]: number },
	counts: { [string]: number },
	fixed: boolean, -- second pass: indices are pre-assigned by frequency
	blob: { string }, -- R3: dense canvas pixels, stored uncompressed after the main section
}

local function newWriter(): Writer
	return { parts = {}, strings = {}, stringIndex = {}, counts = {}, fixed = false, blob = {} }
end

local function wUint(w: Writer, n: number)
	assert(n >= 0 and n % 1 == 0 and n < 2 ^ 52, "codec: bad uint")
	local parts = w.parts
	while n >= 32 do
		local digit = n % 32
		table.insert(parts, CHARS[digit + 32])
		n = (n - digit) / 32
	end
	table.insert(parts, CHARS[n])
end

local function shortestFloat(n: number): string
	for p = 1, 17 do
		local s = string.format(`%.{p}g`, n)
		if tonumber(s) == n then
			return s
		end
	end
	return string.format("%.17g", n)
end

local function rawString(w: Writer, s: string)
	wUint(w, #s)
	table.insert(w.parts, s)
end

local function wNum(w: Writer, n: number)
	assert(type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge, "codec: bad number")
	if n % 1 == 0 and math.abs(n) < 2 ^ 40 then
		local z = if n >= 0 then n * 2 else -n * 2 - 1
		wUint(w, z * 2)
		return
	end
	local k = math.floor(n * 1000 + 0.5)
	if math.abs(k) < 2 ^ 48 and k / 1000 == n then
		-- tag 3: exact thousandths (scales, brightness, server timestamps in ms)
		wUint(w, 3)
		wUint(w, if k >= 0 then k * 2 else -k * 2 - 1)
	else
		wUint(w, 1)
		rawString(w, shortestFloat(n))
	end
end

local function wStr(w: Writer, s: string)
	assert(type(s) == "string", "codec: expected string")
	local idx = w.stringIndex[s]
	if idx == nil then
		assert(not w.fixed, "codec: unplanned string")
		table.insert(w.strings, s)
		idx = #w.strings - 1
		w.stringIndex[s] = idx
	end
	w.counts[s] = (w.counts[s] or 0) + 1
	wUint(w, idx)
end

local function wBool(w: Writer, b: boolean)
	wUint(w, if b then 1 else 0)
end

local function wOptNum(w: Writer, n: number?)
	if n == nil then
		wUint(w, 0)
	else
		wUint(w, 1)
		wNum(w, n)
	end
end

local function wOptStr(w: Writer, s: string?)
	if s == nil then
		wUint(w, 0)
	else
		wUint(w, 1)
		wStr(w, s)
	end
end

local function sortedKeys(t: { [any]: any }): { any }
	local ks = {}
	for k in t do
		table.insert(ks, k)
	end
	table.sort(ks, function(a: any, b: any): boolean
		if type(a) == type(b) then
			return a < b
		end
		return type(a) < type(b)
	end)
	return ks
end

local function wMaterial(w: Writer, m: Types.MaterialChoice)
	wStr(w, m.material)
	wOptStr(w, m.wood)
	wOptStr(w, m.glass) -- R3
end

local function wNumList(w: Writer, list: { number })
	wUint(w, #list)
	for _, v in list do
		wNum(w, v)
	end
end

local function wCell(w: Writer, c: Types.Cell)
	wNum(w, c.x)
	wNum(w, c.y)
	wNum(w, c.z)
end

local function wSlot(w: Writer, s: Types.WallSlot)
	wStr(w, s.kind)
	wNum(w, s.wallIndex)
	wNum(w, s.offset)
	wNum(w, s.width)
	wNum(w, s.height)
	wOptNum(w, s.sill)
end

local function canPack(pixels: Types.CanvasRLE): boolean
	for _, run in pixels do
		local idx, len = run[1], run[2]
		if #run ~= 2 or idx % 1 ~= 0 or idx < 0 or idx > 16 or len % 1 ~= 0 or len < 1 then
			return false
		end
	end
	return true
end

-- Dense block possible: packable, every run maximal (no two neighbours equal).
local function canDense(pixels: Types.CanvasRLE): boolean
	local last = -1
	for _, run in pixels do
		if run[1] == last then
			return false
		end
		last = run[1]
	end
	return true
end

local function uintLen(n: number): number
	local len = 1
	while n >= 32 do
		n = n // 32
		len += 1
	end
	return len
end

local function wDense(w: Writer, pixels: Types.CanvasRLE)
	local flat: { number } = {}
	for _, run in pixels do
		for _ = 1, run[2] do
			table.insert(flat, run[1])
		end
	end
	wUint(w, #flat)
	local parts = w.blob
	for i = 1, #flat, 3 do
		local v = (flat[i] or 0) + 17 * (flat[i + 1] or 0) + 289 * (flat[i + 2] or 0)
		local lo = v % DENSE_BASE
		table.insert(parts, DENSE[lo + 1])
		table.insert(parts, DENSE[(v - lo) / DENSE_BASE + 1])
	end
end

local TOKEN = "^[a-z][a-z0-9_]*$"

local function allIds(list: { any }): boolean
	for _, k in list do
		if type(k) ~= "string" or not string.match(k, TOKEN) then
			return false
		end
	end
	return true
end

-- "slot=material/wood/glass;..." when every token is a plain id, else nil
local function materialsCanon(mats: { [string]: Types.MaterialChoice }, keys: { any }): string?
	if #keys == 0 or not allIds(keys) then
		return nil
	end
	local parts: { string } = {}
	for _, k in keys do
		local m = mats[k]
		local wood, glass = m.wood or "", m.glass or ""
		if
			not string.match(m.material, TOKEN)
			or (wood ~= "" and not string.match(wood, TOKEN))
			or (glass ~= "" and not string.match(glass, TOKEN))
		then
			return nil
		end
		table.insert(parts, `{k}={m.material}/{wood}/{glass}`)
	end
	return table.concat(parts, ";")
end

local function encodeBody(w: Writer, room: RoomState)
	wNum(w, room.schemaVersion)
	wNum(w, room.ownerUserId)
	wStr(w, room.templateId)
	wStr(w, room.size)
	wStr(w, room.name)

	-- tweaks
	local t: Types.LayoutTweaks = room.tweaks or {}
	if t.wallLengthDeltas then
		local d = t.wallLengthDeltas :: { [number]: number }
		local ks = sortedKeys(d)
		wUint(w, #ks + 1)
		for _, k in ks do
			wNum(w, k)
			wNum(w, d[k])
		end
	else
		wUint(w, 0)
	end
	wOptNum(w, t.ceilingHeight)
	wOptNum(w, t.doorOffset)
	if t.windows then
		local list = t.windows :: { Types.WallSlot }
		wUint(w, #list + 1)
		for _, s in list do
			wSlot(w, s)
		end
	else
		wUint(w, 0)
	end

	-- items
	local uids = sortedKeys(room.items)
	wUint(w, #uids)
	local prevK = 0 -- R3: placedAt as a delta of thousandths from the previous item
	for _, uid in uids do
		local it: PlacedItem = room.items[uid]
		wNum(w, uid)
		if it.uid ~= uid then
			error("codec: item key/uid mismatch")
		end
		wStr(w, it.itemId)
		wStr(w, it.surface)
		wCell(w, it.cell)
		wNum(w, it.rotation)
		wOptNum(w, it.wallIndex)
		wOptNum(w, it.parentUid)
		wOptStr(w, it.mountPoint)
		-- R3: the slot-name list and the whole materials map are interned as one
		-- canonical string each (shared by many items); odd keys use the explicit form
		local cks = sortedKeys(it.colors)
		local cIntern = #cks > 0 and allIds(cks)
		wUint(w, #cks * 2 + (if cIntern then 1 else 0))
		if cIntern then
			wStr(w, table.concat(cks, ","))
			for _, k in cks do
				wStr(w, it.colors[k])
			end
		else
			for _, k in cks do
				wStr(w, k)
				wStr(w, it.colors[k])
			end
		end
		local mks = sortedKeys(it.materials)
		local mCanon = materialsCanon(it.materials, mks)
		wUint(w, #mks * 2 + (if mCanon then 1 else 0))
		if mCanon then
			wStr(w, mCanon :: string)
		else
			for _, k in mks do
				wStr(w, k)
				wMaterial(w, it.materials[k])
			end
		end
		if it.light then
			local l = it.light :: Types.LightSettings
			wUint(w, 1)
			wStr(w, l.color)
			wNum(w, l.brightness)
			wNum(w, l.range)
			wOptStr(w, l.anim)
			wOptNum(w, l.animSpeed)
		else
			wUint(w, 0)
		end
		local pct = if it.scale ~= nil then math.floor((it.scale :: number) * 100 + 0.5) else nil
		local pctExact = pct ~= nil and pct / 100 == it.scale
		local bits = (if it.angle ~= nil then 1 else 0)
			+ (if it.fine ~= nil then 2 else 0)
			+ (if it.scale ~= nil and not pctExact then 4 else 0)
			+ (if pctExact then 8 else 0) -- R3: scale as an integer percent
		wUint(w, bits)
		if it.angle ~= nil then
			wNum(w, it.angle :: number)
		end
		if it.fine ~= nil then
			local f = it.fine :: { number }
			wNum(w, f[1] or 0)
			wNum(w, f[2] or 0)
		end
		if it.scale ~= nil then
			if pctExact then
				wUint(w, pct :: number)
			else
				wNum(w, it.scale :: number)
			end
		end
		-- R3: slot patterns
		local pats: any = it.patterns or {}
		local pks = sortedKeys(pats)
		local pCanon: string? = nil
		if #pks > 0 and allIds(pks) then
			local parts: { string } = {}
			for _, k in pks do
				local sp = pats[k]
				if
					type(sp.id) ~= "string"
					or not string.match(sp.id, TOKEN)
					or type(sp.scale) ~= "number"
				then
					parts = nil :: any
					break
				end
				table.insert(parts, `{k}={sp.id}/{shortestFloat(sp.scale)}`)
			end
			pCanon = if parts then table.concat(parts, ";") else nil
		end
		wUint(w, #pks * 2 + (if pCanon then 1 else 0))
		if pCanon then
			wStr(w, pCanon :: string)
			for _, k in pks do
				wStr(w, pats[k].color)
			end
		else
			for _, k in pks do
				local sp = pats[k]
				wStr(w, k)
				wStr(w, sp.id)
				wStr(w, sp.color)
				wNum(w, sp.scale)
			end
		end
		-- R3 stores placedAt to the millisecond (it only orders ties and flags
		-- anomalies); non-finite or huge values keep the float form
		local k = math.floor(it.placedAt * 1000 + 0.5)
		if math.abs(k) < 2 ^ 48 then
			local d = k - prevK
			wUint(w, if d >= 0 then d * 4 else -d * 4 - 2) -- even: delta (zigzag * 2)
			prevK = k
		else
			wUint(w, 1)
			wNum(w, it.placedAt)
		end
	end

	-- walls
	local wks = sortedKeys(room.walls)
	wUint(w, #wks)
	for _, k in wks do
		local f: Types.WallFinish = room.walls[k]
		wNum(w, k)
		wStr(w, f.paint)
		wStr(w, f.pattern)
		wStr(w, f.patternColor)
		wNum(w, f.patternScale)
		local x: any = f
		local bits = (if f.wainscoting then 1 else 0)
			+ (if f.baseboard then 2 else 0)
			+ (if f.crownMolding then 4 else 0)
			+ (if f.wainscotColor ~= nil then 8 else 0)
			+ (if x.accent == true then 16 else 0)
			+ (if x.treatment ~= nil then 32 else 0)
			+ (if x.stencil ~= nil then 64 else 0)
		wUint(w, bits)
		if f.wainscotColor ~= nil then
			wStr(w, f.wainscotColor :: string)
		end
		if x.treatment ~= nil then
			wStr(w, x.treatment)
			wOptStr(w, x.secondColor)
			wOptNum(w, x.splitHeight)
		end
		if x.stencil ~= nil then
			wStr(w, x.stencil)
			wOptNum(w, x.stencilSpacing)
			wOptNum(w, x.stencilScale)
		end
	end

	-- floor + ambient
	wStr(w, room.floor.style)
	wStr(w, room.floor.color)
	wMaterial(w, room.floor.material)
	do
		local fl: any = room.floor
		wOptStr(w, fl.pattern)
		if fl.pattern ~= nil then
			wOptStr(w, fl.patternColor)
			wOptNum(w, fl.patternScale)
		end
		local bd = fl.border
		if type(bd) == "table" then
			wUint(w, if bd.enabled == false then 1 else 2)
			wStr(w, bd.color)
			wNum(w, bd.width)
			wNum(w, bd.inset)
		else
			wUint(w, 0)
		end
	end
	-- R3: window finishes
	do
		local wins = room.windows or {}
		local ks = sortedKeys(wins)
		wUint(w, #ks)
		for _, k in ks do
			local f: any = (wins :: any)[k]
			wNum(w, k)
			wStr(w, f.style)
			wStr(w, f.glass)
			wStr(w, f.frameColor)
			wOptStr(w, f.tint)
			wOptStr(w, f.treatment)
			wOptStr(w, f.treatmentColor)
		end
	end
	wNum(w, room.ambient.timeOfDay)
	wStr(w, room.ambient.preset)

	-- canvases
	wUint(w, #room.canvases)
	for _, c in room.canvases do
		wNum(w, c.wallIndex)
		wNumList(w, c.origin)
		wNum(w, c.scale)
		wBool(w, c.hidden)
		wOptStr(w, (c :: any).palette)
		local packed = canPack(c.pixels)
		local mode = if packed then 0 else 1
		if packed and canDense(c.pixels) then
			local runCost, total = 0, 0
			for _, run in c.pixels do
				runCost += uintLen(run[1] + 17 * (run[2] - 1))
				total += run[2]
			end
			if math.ceil(total / 3) * 2 < runCost then
				mode = 2
			end
		end
		wUint(w, mode)
		if mode == 2 then
			wDense(w, c.pixels)
		else
			wUint(w, #c.pixels)
			for _, run in c.pixels do
				if packed then
					wUint(w, run[1] + 17 * (run[2] - 1))
				else
					wNumList(w, run)
				end
			end
		end
	end

	-- pipes
	wUint(w, #room.pipes)
	for _, p in room.pipes do
		wNum(w, p.id)
		wMaterial(w, p.finish)
		wStr(w, p.color)
		wBool(w, p.anchored)
		wUint(w, #p.segments)
		for _, s in p.segments do
			wNum(w, s.uid)
			wStr(w, s.kind)
			wCell(w, s.cell)
			wNumList(w, s.rotation)
			wOptNum(w, s.length)
		end
	end

	wNum(w, room.nextUid)
	wNum(w, room.itemCount)
	wNum(w, room.lightCount)
	wOptNum(w, room.submittedAt)
end

local PACKED_COLOR = "^#[0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F][0-9A-F]$"

--- opts.form: "raw" (R3) | "compressed" (Z3) | nil = whichever is shorter
function Codec.encode(room: RoomState, opts: { form: string? }?): string
	-- pass 1 counts string uses; pass 2 writes with the most used strings first
	-- (1-char references for the 32 most frequent strings)
	local probe = newWriter()
	encodeBody(probe, room)
	local order = table.clone(probe.strings)
	local first: { [string]: number } = {}
	for i, str in probe.strings do
		first[str] = i
	end
	table.sort(order, function(a: string, b: string): boolean
		local ca, cb = probe.counts[a], probe.counts[b]
		if ca ~= cb then
			return ca > cb
		end
		return first[a] < first[b]
	end)
	local w = newWriter()
	w.strings = order
	for i, str in order do
		w.stringIndex[str] = i - 1
	end
	w.fixed = true
	encodeBody(w, room)
	local body = table.concat(w.parts)
	local head = newWriter()
	wUint(head, #w.strings)
	-- R3: colour bitmap (6 entries per char), then packed colours (4 chars) or raw strings
	local n = #w.strings
	for i = 0, n - 1, 6 do
		local d = 0
		for j = 0, 5 do
			local str = w.strings[i + j + 1]
			if str and string.match(str, PACKED_COLOR) then
				d += 2 ^ j
			end
		end
		table.insert(head.parts, CHARS[d])
	end
	for _, str in w.strings do
		if string.match(str, PACKED_COLOR) then
			local v = tonumber(string.sub(str, 2), 16) :: number
			for _ = 1, 4 do
				local d = v % 64
				table.insert(head.parts, CHARS[d])
				v = (v - d) / 64
			end
		else
			rawString(head, str)
		end
	end
	local main = table.concat(head.parts) .. body
	local blob = table.concat(w.blob)
	local lenW = newWriter()
	wUint(lenW, #main)
	local raw = "R3" .. table.concat(lenW.parts) .. main .. blob
	local packed = if opts and opts.form == "raw" then "" else Compress.pack(main)
	local lzW = newWriter()
	wUint(lzW, #main)
	wUint(lzW, #packed)
	local z = "Z3" .. table.concat(lzW.parts) .. packed .. blob
	local form = opts and opts.form
	if form == "raw" then
		return raw
	elseif form == "compressed" then
		return z
	end
	return if #z < #raw then z else raw
end

-- ------------------------------------------------------------------ reader

type Reader = {
	s: string,
	pos: number,
	strings: { string },
	version: number,
	blob: string?, -- R3: dense canvas section
	bpos: number,
}

local function rUint(r: Reader): number
	local n, mult = 0, 1
	while true do
		local b = string.byte(r.s, r.pos)
		if b == nil then
			error("codec: truncated")
		end
		local v = INDEX[b]
		if v == nil then
			error("codec: bad char at " .. r.pos)
		end
		r.pos += 1
		if v >= 32 then
			n += (v - 32) * mult
			mult *= 32
			if mult > 2 ^ 55 then
				error("codec: varint overflow")
			end
		else
			n += v * mult
			return n
		end
	end
end

local function rRaw(r: Reader): string
	local len = rUint(r)
	if r.pos + len - 1 > #r.s then
		error("codec: truncated string")
	end
	local s = string.sub(r.s, r.pos, r.pos + len - 1)
	r.pos += len
	return s
end

local function rNum(r: Reader): number
	local v = rUint(r)
	if v == 1 then
		local n = tonumber(rRaw(r))
		if n == nil or n ~= n or n == math.huge or n == -math.huge then
			error("codec: bad float")
		end
		return n
	end
	if v == 3 and r.version >= 2 then
		local z = rUint(r)
		local k = if z % 2 == 0 then z / 2 else -(z + 1) / 2
		return k / 1000
	end
	if v % 2 == 1 then
		error("codec: bad number tag")
	end
	local z = v / 2
	if z % 2 == 0 then
		return z / 2
	end
	return -(z + 1) / 2
end

local function rStr(r: Reader): string
	local idx = rUint(r)
	local s = r.strings[idx + 1]
	if s == nil then
		error("codec: bad string index")
	end
	return s
end

local function rBool(r: Reader): boolean
	return rUint(r) ~= 0
end

local function rOptNum(r: Reader): number?
	if rUint(r) == 0 then
		return nil
	end
	return rNum(r)
end

local function rOptStr(r: Reader): string?
	if rUint(r) == 0 then
		return nil
	end
	return rStr(r)
end

local function rCount(r: Reader, max: number): number
	local n = rUint(r)
	if n > max then
		error("codec: count too large")
	end
	return n
end

local function rMaterial(r: Reader): Types.MaterialChoice
	local m = rStr(r)
	local wood = rOptStr(r)
	local glass = if r.version >= 3 then rOptStr(r) else nil
	return { material = m :: any, wood = wood :: any, glass = glass :: any }
end

local function rNumList(r: Reader): { number }
	local out: { number } = {}
	for _ = 1, rCount(r, 4096) do
		table.insert(out, rNum(r))
	end
	return out
end

local function rCell(r: Reader): Types.Cell
	local x = rNum(r)
	local y = rNum(r)
	local z = rNum(r)
	return { x = x, y = y, z = z }
end

local function rSlot(r: Reader): Types.WallSlot
	local kind = rStr(r)
	local wallIndex = rNum(r)
	local offset = rNum(r)
	local width = rNum(r)
	local height = rNum(r)
	local sill = rOptNum(r)
	return {
		kind = kind :: any,
		wallIndex = wallIndex,
		offset = offset,
		width = width,
		height = height,
		sill = sill,
	}
end

local function decodeRaw(input: string): RoomState
	local tag = if type(input) == "string" then string.sub(input, 1, 2) else ""
	local version = KNOWN_VERSIONS[tag]
	if version == nil then
		error("codec: bad header")
	end
	local s = input
	local blob: string? = nil
	local startPos = 3
	if version >= 3 then
		local lr: Reader = { s = input, pos = 3, strings = {}, version = 3, bpos = 1 }
		local mainLen = rUint(lr)
		if mainLen > Codec.MAX_MAIN then
			error("codec: main section too large")
		end
		if tag == "Z3" then
			local packedLen = rUint(lr)
			if lr.pos + packedLen - 1 > #input then
				error("codec: truncated")
			end
			s = Compress.unpack(string.sub(input, lr.pos, lr.pos + packedLen - 1), mainLen, Codec.MAX_MAIN)
			blob = string.sub(input, lr.pos + packedLen)
		else
			if lr.pos + mainLen - 1 > #input then
				error("codec: truncated")
			end
			s = string.sub(input, lr.pos, lr.pos + mainLen - 1)
			blob = string.sub(input, lr.pos + mainLen)
		end
		if #(blob :: string) > Codec.MAX_BLOB then
			error("codec: blob too large")
		end
		startPos = 1
	end
	local r: Reader =
		{ s = s, pos = startPos, strings = {}, version = version :: number, blob = blob, bpos = 1 }
	local nStrings = rCount(r, 65536)
	local colorBits: { boolean }? = nil
	if r.version >= 3 then
		-- R3: one bit per entry (6 per char) marks packed colours
		local bits: { boolean } = {}
		for i = 0, nStrings - 1, 6 do
			local b = string.byte(r.s, r.pos)
			local d = b and INDEX[b]
			if d == nil then
				error("codec: bad colour bitmap")
			end
			r.pos += 1
			for j = 0, 5 do
				if i + j < nStrings then
					bits[i + j + 1] = math.floor(d / (2 ^ j)) % 2 == 1
				end
			end
		end
		colorBits = bits
	end
	for si = 1, nStrings do
		if colorBits then
			if (colorBits :: { boolean })[si] then
				local v, mult = 0, 1
				for _ = 1, 4 do
					local b = string.byte(r.s, r.pos)
					local d = b and INDEX[b]
					if d == nil then
						error("codec: bad packed colour")
					end
					v += d * mult
					mult *= 64
					r.pos += 1
				end
				table.insert(r.strings, string.format("#%06X", v))
			else
				table.insert(r.strings, rRaw(r))
			end
		elseif r.version < 2 then
			table.insert(r.strings, rRaw(r))
		else
			local len = rUint(r)
			if len == 0 then
				local v, mult = 0, 1
				for _ = 1, 4 do
					local b = string.byte(r.s, r.pos)
					local d = b and INDEX[b]
					if d == nil then
						error("codec: bad packed colour")
					end
					v += d * mult
					mult *= 64
					r.pos += 1
				end
				table.insert(r.strings, string.format("#%06X", v))
			else
				len -= 1
				if r.pos + len - 1 > #r.s then
					error("codec: truncated string")
				end
				table.insert(r.strings, string.sub(r.s, r.pos, r.pos + len - 1))
				r.pos += len
			end
		end
	end

	local schemaVersion = rNum(r)
	local ownerUserId = rNum(r)
	local templateId = rStr(r)
	local size = rStr(r)
	local name = rStr(r)

	local tweaks: Types.LayoutTweaks = {}
	local nd = rCount(r, 65)
	if nd > 0 then
		local d: { [number]: number } = {}
		for _ = 1, nd - 1 do
			local k = rNum(r)
			d[k] = rNum(r)
		end
		tweaks.wallLengthDeltas = d
	end
	tweaks.ceilingHeight = rOptNum(r)
	tweaks.doorOffset = rOptNum(r)
	local nwin = rCount(r, 65)
	if nwin > 0 then
		local list: { Types.WallSlot } = {}
		for _ = 1, nwin - 1 do
			table.insert(list, rSlot(r))
		end
		tweaks.windows = list
	end

	local items: { [number]: PlacedItem } = {}
	local prevK = 0
	for _ = 1, rCount(r, 10000) do
		local uid = rNum(r)
		local itemId = rStr(r)
		local surface = rStr(r)
		local cell = rCell(r)
		local rotation = rNum(r)
		local wallIndex = rOptNum(r)
		local parentUid = rOptNum(r)
		local mountPoint = rOptStr(r)
		local colors: { [string]: string } = {}
		local materials: { [string]: Types.MaterialChoice } = {}
		if r.version >= 3 then
			local cx = rCount(r, 513)
			local nc = cx // 2
			if cx % 2 == 1 then
				local slots = string.split(rStr(r), ",")
				if #slots ~= nc then
					error("codec: bad slot list")
				end
				for _, k in slots do
					colors[k] = rStr(r)
				end
			else
				for _ = 1, nc do
					local k = rStr(r)
					colors[k] = rStr(r)
				end
			end
			local mx = rCount(r, 513)
			local nm = mx // 2
			if mx % 2 == 1 then
				local entries = string.split(rStr(r), ";")
				if #entries ~= nm then
					error("codec: bad materials")
				end
				for _, e in entries do
					local k, rest = string.match(e, "^([a-z][a-z0-9_]*)=(.*)$")
					local f = if rest then string.split(rest, "/") else {}
					if k == nil or #f ~= 3 or f[1] == "" then
						error("codec: bad materials")
					end
					materials[k :: string] = {
						material = f[1] :: any,
						wood = if f[2] ~= "" then f[2] :: any else nil,
						glass = if f[3] ~= "" then f[3] :: any else nil,
					}
				end
			else
				for _ = 1, nm do
					local k = rStr(r)
					materials[k] = rMaterial(r)
				end
			end
		else
			for _ = 1, rCount(r, 256) do
				local k = rStr(r)
				colors[k] = rStr(r)
			end
			for _ = 1, rCount(r, 256) do
				local k = rStr(r)
				materials[k] = rMaterial(r)
			end
		end
		local light: Types.LightSettings? = nil
		if rBool(r) then
			local color = rStr(r)
			local brightness = rNum(r)
			local range = rNum(r)
			light = { color = color, brightness = brightness, range = range } :: Types.LightSettings
			if r.version >= 2 then
				local l = light :: Types.LightSettings
				l.anim = rOptStr(r) :: any
				l.animSpeed = rOptNum(r)
			end
		end
		local angle: number?, fine: { number }?, scale: number? = nil, nil, nil
		if r.version >= 2 then
			local bits = rUint(r)
			if bits > (if r.version >= 3 then 11 else 7) or (bits >= 8 and math.floor(bits / 4) % 2 == 1) then
				error("codec: bad transform bits")
			end
			if bits % 2 == 1 then
				angle = rNum(r)
			end
			if math.floor(bits / 2) % 2 == 1 then
				local fx = rNum(r)
				local fz = rNum(r)
				fine = { fx, fz }
			end
			if math.floor(bits / 4) % 2 == 1 then
				scale = rNum(r)
			elseif bits >= 8 then
				local pct = rUint(r)
				if pct > 100000 then
					error("codec: bad scale")
				end
				scale = pct / 100
			end
		end
		local patterns: { [string]: Types.SlotPattern }? = nil
		if r.version >= 3 then
			local px = rCount(r, 129)
			local np = px // 2
			if np > 0 then
				local pt: { [string]: Types.SlotPattern } = {}
				if px % 2 == 1 then
					local entries = string.split(rStr(r), ";")
					if #entries ~= np then
						error("codec: bad patterns")
					end
					for _, e in entries do
						local slot, id, sc =
							string.match(e, "^([a-z][a-z0-9_]*)=([a-z][a-z0-9_]*)/([%d%.eE+-]+)$")
						local pscale = sc and tonumber(sc)
						if
							slot == nil
							or pscale == nil
							or pscale ~= pscale
							or math.abs(pscale) == math.huge
						then
							error("codec: bad patterns")
						end
						pt[slot :: string] = { id = id :: string, color = rStr(r), scale = pscale :: number }
					end
				else
					for _ = 1, np do
						local slot = rStr(r)
						local id = rStr(r)
						local color = rStr(r)
						local sc = rNum(r)
						pt[slot] = { id = id, color = color, scale = sc }
					end
				end
				patterns = pt
			end
		end
		local placedAt: number
		if r.version >= 3 then
			local tagv = rUint(r)
			if tagv == 1 then
				placedAt = rNum(r)
			elseif tagv % 2 == 0 then
				local z = tagv / 2
				local d = if z % 2 == 0 then z / 2 else -(z + 1) / 2
				prevK += d
				if math.abs(prevK) >= 2 ^ 48 then
					error("codec: bad placedAt")
				end
				placedAt = prevK / 1000
			else
				error("codec: bad placedAt tag")
			end
		else
			placedAt = rNum(r)
		end
		items[uid] = {
			uid = uid,
			itemId = itemId,
			surface = surface :: any,
			cell = cell,
			rotation = rotation,
			wallIndex = wallIndex,
			parentUid = parentUid,
			mountPoint = mountPoint,
			colors = colors,
			materials = materials,
			light = light,
			placedAt = placedAt,
			angle = angle,
			fine = fine,
			scale = scale,
			patterns = patterns,
		}
	end

	local walls: { [number]: Types.WallFinish } = {}
	for _ = 1, rCount(r, 256) do
		local k = rNum(r)
		local paint = rStr(r)
		local pattern = rStr(r)
		local patternColor = rStr(r)
		local patternScale = rNum(r)
		local bits = rUint(r)
		local wainscotColor: string? = nil
		if math.floor(bits / 8) % 2 == 1 then
			wainscotColor = rStr(r)
		end
		if bits > 127 or (r.version < 2 and bits > 15) then
			error("codec: bad wall bits")
		end
		local ext: any = {}
		if math.floor(bits / 16) % 2 == 1 then
			ext.accent = true
		end
		if math.floor(bits / 32) % 2 == 1 then
			ext.treatment = rStr(r)
			ext.secondColor = rOptStr(r)
			ext.splitHeight = rOptNum(r)
		end
		if math.floor(bits / 64) % 2 == 1 then
			ext.stencil = rStr(r)
			ext.stencilSpacing = rOptNum(r)
			ext.stencilScale = rOptNum(r)
		end
		local wf: any = {
			paint = paint,
			pattern = pattern :: any,
			patternColor = patternColor,
			patternScale = patternScale,
			wainscoting = bits % 2 == 1,
			wainscotColor = wainscotColor,
			baseboard = math.floor(bits / 2) % 2 == 1,
			crownMolding = math.floor(bits / 4) % 2 == 1,
		}
		for kk, vv in ext do
			wf[kk] = vv
		end
		walls[k] = wf
	end

	local style = rStr(r)
	local floorColor = rStr(r)
	local floorMaterial = rMaterial(r)
	local floorExt: any = {}
	if r.version >= 2 then
		floorExt.pattern = rOptStr(r)
		if floorExt.pattern ~= nil then
			floorExt.patternColor = rOptStr(r)
			floorExt.patternScale = rOptNum(r)
		end
		local bflag = rUint(r)
		if bflag > 2 then
			error("codec: bad border")
		end
		if bflag > 0 then
			local color = rStr(r)
			local width = rNum(r)
			local inset = rNum(r)
			floorExt.border = { enabled = bflag == 2, color = color, width = width, inset = inset }
		end
	end
	local windows: { [number]: Types.WindowFinish }? = nil
	if r.version >= 3 then
		local nw = rCount(r, 64)
		if nw > 0 then
			local wt: { [number]: Types.WindowFinish } = {}
			for _ = 1, nw do
				local k = rNum(r)
				local wstyle = rStr(r)
				local glass = rStr(r)
				local frameColor = rStr(r)
				local tint = rOptStr(r)
				local treatment = rOptStr(r)
				local treatmentColor = rOptStr(r)
				wt[k] = {
					style = wstyle :: any,
					glass = glass :: any,
					frameColor = frameColor,
					tint = tint,
					treatment = treatment :: any,
					treatmentColor = treatmentColor,
				}
			end
			windows = wt
		end
	end
	local timeOfDay = rNum(r)
	local preset = rStr(r)

	local canvases: { Types.WallCanvas } = {}
	for _ = 1, rCount(r, 64) do
		local wallIndex = rNum(r)
		local origin = rNumList(r)
		local scale = rNum(r)
		local hidden = rBool(r)
		local palette = if r.version >= 2 then rOptStr(r) else nil
		local mode = rUint(r)
		local pixels: Types.CanvasRLE = {}
		if mode == 2 and r.version >= 2 then
			local total = rCount(r, 4096)
			local last: { number }? = nil
			local i = 0
			local src = if r.blob then r.blob :: string else r.s
			while i < total do
				local p = if r.blob then r.bpos else r.pos
				local b1, b2 = string.byte(src, p), string.byte(src, p + 1)
				local lo = b1 and DENSE_INDEX[b1]
				local hi = b2 and DENSE_INDEX[b2]
				if lo == nil or hi == nil then
					error("codec: bad dense canvas")
				end
				if r.blob then
					r.bpos += 2
				else
					r.pos += 2
				end
				local v = lo + DENSE_BASE * hi
				if v >= 4913 then
					error("codec: bad dense canvas")
				end
				for _ = 1, 3 do
					if i < total then
						local idx = v % 17
						v = (v - idx) / 17
						if last and last[1] == idx then
							last[2] += 1
						else
							last = { idx, 1 }
							table.insert(pixels, last :: { number })
						end
						i += 1
					end
				end
			end
		elseif mode <= 1 then
			for _ = 1, rCount(r, 65536) do
				if mode == 1 then
					table.insert(pixels, rNumList(r))
				else
					local v = rUint(r)
					local idx = v % 17
					table.insert(pixels, { idx, (v - idx) / 17 + 1 })
				end
			end
		else
			error("codec: bad canvas mode")
		end
		local cv: any =
			{ wallIndex = wallIndex, origin = origin, scale = scale, pixels = pixels, hidden = hidden }
		cv.palette = palette
		table.insert(canvases, cv)
	end

	local pipes: { Types.PipeStructure } = {}
	for _ = 1, rCount(r, 1024) do
		local id = rNum(r)
		local finish = rMaterial(r)
		local color = rStr(r)
		local anchored = rBool(r)
		local segments: { Types.PipeSegment } = {}
		for _ = 1, rCount(r, 4096) do
			local uid = rNum(r)
			local kind = rStr(r)
			local cell = rCell(r)
			local rotation = rNumList(r)
			local length = rOptNum(r)
			table.insert(
				segments,
				{ uid = uid, kind = kind :: any, cell = cell, rotation = rotation, length = length }
			)
		end
		table.insert(
			pipes,
			{ id = id, segments = segments, finish = finish, color = color, anchored = anchored }
		)
	end

	local nextUid = rNum(r)
	local itemCount = rNum(r)
	local lightCount = rNum(r)
	local submittedAt = rOptNum(r)
	if r.pos ~= #s + 1 then
		error("codec: trailing data")
	end
	if r.blob and r.bpos ~= #(r.blob :: string) + 1 then
		error("codec: trailing blob data")
	end

	return {
		schemaVersion = schemaVersion,
		ownerUserId = ownerUserId,
		templateId = templateId,
		size = size,
		tweaks = tweaks,
		name = name,
		items = items,
		walls = walls,
		floor = (function(): any
			local fl: any = { style = style, color = floorColor, material = floorMaterial }
			for kk, vv in floorExt do
				fl[kk] = vv
			end
			return fl
		end)(),
		ambient = { timeOfDay = timeOfDay, preset = preset :: any },
		canvases = canvases,
		pipes = pipes,
		nextUid = nextUid,
		itemCount = itemCount,
		lightCount = lightCount,
		submittedAt = submittedAt,
		windows = windows,
	}
end

-- ------------------------------------------------------------------ sanitizer

export type Bounds = {
	lightBrightness: { number }?,
	lightRange: { number }?,
	ambientTime: { number }?,
	maxRoomExtentGrid: number?,
	scaleRange: { number }?,
	fineMax: number?,
	lightAnimSpeed: { number }?,
}

local ANIMS = { none = true, flicker = true, pulse = true, chase = true, twinkle = true }

--- Wave-3 enums (mirror Types.WindowStyle / GlassType / WindowFinish.treatment).
Codec.WINDOW_STYLES = {
	"classic",
	"grid",
	"arched",
	"round",
	"bay",
	"french",
	"stained",
	"shuttered",
	"slim_modern",
	"gothic",
	"skylight",
}
Codec.GLASS_TYPES = { "clear", "frosted", "tinted", "stained", "rippled", "mirror", "smoked", "rainbow" }
Codec.TREATMENTS = { "none", "curtains", "blinds", "shutters", "valance" }
Codec.PATTERN_SCALE = { 0.5, 2 }
local ID_PATTERN = "^[a-z][a-z0-9_]*$"

local function sanitizeMaterial(m: any)
	if m.glass ~= nil and (m.material ~= "glass" or not table.find(Codec.GLASS_TYPES, m.glass)) then
		m.glass = nil
	end
end

local SURFACES = { floor = true, wall = true, ceiling = true, mount = true }
local HEX = "^#%x%x%x%x%x%x$"

local function bad(what: string): never
	error("codec: invalid " .. what)
end

local function int(v: number, lo: number, hi: number, what: string): number
	if v % 1 ~= 0 or v < lo or v > hi then
		bad(what)
	end
	return v
end

local function hexc(v: string, what: string): string
	if not string.match(v, HEX) then
		bad(what)
	end
	return v
end

local function clampRange(v: number, range: { number }?, lo: number, hi: number): number
	local a = if range then range[1] else lo
	local b = if range then range[2] else hi
	return math.clamp(v, a, b)
end

local function cellOk(c: Types.Cell, ext: number, what: string)
	int(c.x, -ext, ext, what)
	int(c.y, -ext, ext, what)
	int(c.z, -ext, ext, what)
end

-- Rejects structurally invalid values (non-integers, bad enums/colours, out of
-- range ids) and clamps tunable floats into `bounds` (limits.json ranges; the
-- permissive remote-schema ranges when no bounds are given).
local function sanitize(room: RoomState, bounds: Bounds?): RoomState
	local b: Bounds = bounds or {}
	local D = Codec.DECOR
	local ext = b.maxRoomExtentGrid or 4096
	int(room.schemaVersion, 1, 1000, "schemaVersion")
	int(room.ownerUserId, -2 ^ 40, 2 ^ 40, "ownerUserId")
	if #room.name > 200 then
		bad("name")
	end
	local t = room.tweaks
	if t.wallLengthDeltas then
		for k, v in t.wallLengthDeltas :: { [number]: number } do
			int(k, 1, 64, "tweak wall")
			int(v, -ext, ext, "tweak delta")
		end
	end
	if t.ceilingHeight then
		int(t.ceilingHeight :: number, 0, ext, "ceilingHeight")
	end
	if t.doorOffset then
		int(t.doorOffset :: number, 0, ext, "doorOffset")
	end
	for _, w in t.windows or {} do
		int(w.wallIndex, 1, 64, "window")
		int(w.offset, 0, ext, "window")
		int(w.width, 1, ext, "window")
		int(w.height, 1, ext, "window")
		if w.sill then
			int(w.sill :: number, 0, ext, "window")
		end
	end
	local maxUid = 0
	local items, lights = 0, 0
	for uid, it in room.items do
		int(uid, 1, 1_000_000, "uid")
		maxUid = math.max(maxUid, uid)
		items += 1
		if not SURFACES[it.surface] then
			bad("surface")
		end
		cellOk(it.cell, ext, "cell")
		int(it.rotation, 0, 3, "rotation")
		if it.wallIndex then
			int(it.wallIndex :: number, 1, 64, "wallIndex")
		end
		if it.parentUid then
			int(it.parentUid :: number, 1, 1_000_000, "parentUid")
		end
		for _, c in it.colors do
			hexc(c, "color")
		end
		for _, m in it.materials do
			sanitizeMaterial(m)
		end
		if it.patterns ~= nil then
			local kept: { [string]: Types.SlotPattern } = {}
			local any = false
			for slot, sp in it.patterns :: { [string]: Types.SlotPattern } do
				if type(slot) == "string" and #slot <= 32 and string.match(slot, ID_PATTERN) then
					if #sp.id <= 32 and string.match(sp.id, ID_PATTERN) and sp.id ~= "none" then
						hexc(sp.color, "pattern color")
						kept[slot] = {
							id = sp.id,
							color = sp.color,
							scale = math.clamp(sp.scale, Codec.PATTERN_SCALE[1], Codec.PATTERN_SCALE[2]),
						}
						any = true
					end
				end
			end
			it.patterns = if any then kept else nil
		end
		if it.light then
			local l = it.light :: Types.LightSettings
			lights += 1
			hexc(l.color, "light color")
			l.brightness = clampRange(l.brightness, b.lightBrightness, 0, 10)
			l.range = clampRange(l.range, b.lightRange, 0, 60)
			if l.anim ~= nil and not ANIMS[l.anim :: string] then
				l.anim = nil
			end
			if l.animSpeed ~= nil then
				l.animSpeed = clampRange(l.animSpeed :: number, b.lightAnimSpeed, 0.25, 4)
			end
		end
		if it.angle ~= nil then
			it.angle = math.clamp(math.floor((it.angle :: number) + 0.5), 0, 359)
		end
		if it.fine ~= nil then
			local m = b.fineMax or 3
			local f = it.fine :: { number }
			it.fine = {
				math.clamp(math.floor(f[1] + 0.5), -m, m),
				math.clamp(math.floor(f[2] + 0.5), -m, m),
			}
		end
		if it.scale ~= nil then
			it.scale = clampRange(it.scale :: number, b.scaleRange, 0.75, 1.25)
		end
	end
	if room.nextUid <= maxUid then
		bad("nextUid")
	end
	int(room.nextUid, 1, 1_000_001, "nextUid")
	int(room.itemCount, 0, 100000, "itemCount")
	int(room.lightCount, 0, 100000, "lightCount")
	if room.itemCount ~= items or room.lightCount > lights then
		bad("counts")
	end
	for k, f in room.walls do
		int(k, 1, 64, "wall index")
		hexc(f.paint, "paint")
		hexc(f.patternColor, "patternColor")
		if f.wainscotColor then
			hexc(f.wainscotColor :: string, "wainscotColor")
		end
		f.patternScale = math.clamp(f.patternScale, 0.5, 2)
		local x: any = f
		if not table.find(D.wallPatterns, f.pattern) then
			f.pattern = "plain" :: any
		end
		if x.treatment ~= nil and not table.find(D.treatments, x.treatment) then
			x.treatment, x.secondColor, x.splitHeight = nil, nil, nil
		end
		if x.treatment ~= nil then
			if x.secondColor ~= nil then
				hexc(x.secondColor, "secondColor")
			end
			if x.splitHeight ~= nil then
				x.splitHeight = math.clamp(x.splitHeight, D.splitHeight[1], D.splitHeight[2])
			end
		else
			x.secondColor, x.splitHeight = nil, nil
		end
		if x.stencil ~= nil then
			if not string.match(x.stencil, "^[a-z][a-z0-9_]*$") or #x.stencil > 64 then
				bad("stencil")
			end
			if x.stencilSpacing ~= nil then
				x.stencilSpacing =
					math.clamp(math.floor(x.stencilSpacing + 0.5), D.stencilSpacing[1], D.stencilSpacing[2])
			end
			if x.stencilScale ~= nil then
				x.stencilScale = math.clamp(x.stencilScale, D.stencilScale[1], D.stencilScale[2])
			end
		end
	end
	hexc(room.floor.color, "floor color")
	sanitizeMaterial(room.floor.material)
	if room.windows ~= nil then
		for k, f in room.windows :: { [number]: Types.WindowFinish } do
			int(k, 1, 64, "window slot")
			if not table.find(Codec.WINDOW_STYLES, f.style) then
				f.style = "classic"
			end
			if not table.find(Codec.GLASS_TYPES, f.glass) then
				f.glass = "clear"
			end
			hexc(f.frameColor, "frameColor")
			if f.tint ~= nil then
				hexc(f.tint :: string, "tint")
			end
			if f.treatment ~= nil and not table.find(Codec.TREATMENTS, f.treatment) then
				f.treatment = nil
			end
			if f.treatmentColor ~= nil then
				hexc(f.treatmentColor :: string, "treatmentColor")
			end
		end
	end
	do
		local fl: any = room.floor
		if fl.pattern ~= nil and not table.find(D.floorPatterns, fl.pattern) then
			fl.pattern = nil
		end
		if fl.pattern == nil then
			fl.patternColor, fl.patternScale = nil, nil
		else
			if fl.patternColor ~= nil then
				hexc(fl.patternColor, "floor patternColor")
			end
			if fl.patternScale ~= nil then
				fl.patternScale = math.clamp(fl.patternScale, D.floorPatternScale[1], D.floorPatternScale[2])
			end
		end
		if fl.border ~= nil then
			hexc(fl.border.color, "border color")
			fl.border.width = math.clamp(fl.border.width, D.borderWidth[1], D.borderWidth[2])
			fl.border.inset = math.clamp(fl.border.inset, D.borderInset[1], D.borderInset[2])
		end
	end
	room.ambient.timeOfDay = clampRange(room.ambient.timeOfDay, b.ambientTime, 0, 24)
	for _, c in room.canvases do
		int(c.wallIndex, 1, 64, "canvas wall")
		local cv: any = c
		if cv.palette ~= nil and not table.find(D.palettes, cv.palette) then
			cv.palette = nil
		end
		for _, v in c.origin do
			int(v, -ext, ext, "canvas origin")
		end
		if c.scale <= 0 or c.scale > 16 then
			bad("canvas scale")
		end
		local total = 0
		for _, run in c.pixels do
			if #run ~= 2 then
				bad("canvas run")
			end
			int(run[1], 0, 16, "canvas index")
			total += int(run[2], 1, 4096, "canvas run")
		end
		if total > 4096 then
			bad("canvas size")
		end
	end
	for _, p in room.pipes do
		int(p.id, 1, 1_000_000, "pipe id")
		hexc(p.color, "pipe color")
		for _, seg in p.segments do
			int(seg.uid, 1, 1_000_000, "pipe uid")
			cellOk(seg.cell, ext, "pipe cell")
			if #seg.rotation ~= 3 then
				bad("pipe rotation")
			end
			for _, q in seg.rotation do
				int(q, 0, 3, "pipe rotation")
			end
			if seg.length then
				int(seg.length :: number, 1, 64, "pipe length")
			end
		end
	end
	if room.submittedAt and room.submittedAt < 0 then
		bad("submittedAt")
	end
	return room
end

--- Decodes and sanitizes. `bounds` (optional) is data/limits.json: light
--- brightness/range and ambient time are clamped into its ranges.
function Codec.decode(s: string, bounds: Bounds?): RoomState
	return sanitize(decodeRaw(s), bounds)
end

function Codec.tryDecode(s: string, bounds: Bounds?): (boolean, any)
	local ok, result = pcall(Codec.decode, s, bounds)
	if not ok then
		return false, tostring(result)
	end
	return true, result
end

return Codec
