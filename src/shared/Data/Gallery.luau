--!strict
--[[
	Data/Gallery — saved-room rules on the profile (pure).

	Saved rooms hold the Room/Codec string (opaque here) plus metadata. The
	profile keeps at most `slotCap` rooms; with the per-room 20 KB codec cap
	and 60 slots max that stays well under the 1 MB soft budget (D-004).

	API
	  Gallery.slotCap(profile, hasExpandedPass, cfg) -> number
	  Gallery.save(profile, entry, slotId?, cap, maxEncodedBytes, now) -> (SavedRoom?, err?)
	      overwrite when slotId names an existing room, else append.
	      errors: "gallery_full" | "room_too_large" | "bad_room" | "no_slot"
	  Gallery.find(profile, slotId) -> (SavedRoom?, index?)
	  Gallery.delete(profile, slotId) -> SavedRoom?
	  Gallery.makeCode(randInt, alphabet, length) -> string
	  Gallery.normalizeCode(raw, alphabet, length) -> string?
	  Gallery.stripCanvases(encoded, codec) -> string?   re-encode with no
	      canvases (moderation-hidden drawings never leave the server); nil
	      if the room can't be decoded/encoded (caller must then refuse)
]]
local Schema = require("./Schema")

export type SlotCfg = { free: number, expandedPass: number, max: number }

local Gallery = {}

function Gallery.slotCap(profile: Schema.Profile, hasExpandedPass: boolean, cfg: SlotCfg): number
	local base = if hasExpandedPass then cfg.expandedPass else cfg.free
	return math.min(cfg.max, base + profile.extraGallerySlots)
end

function Gallery.find(profile: Schema.Profile, slotId: string): (Schema.SavedRoom?, number?)
	for i, r in profile.gallery do
		if r.id == slotId then
			return r, i
		end
	end
	return nil, nil
end

function Gallery.save(
	profile: Schema.Profile,
	entry: { name: string, encoded: string, themeId: string? },
	slotId: string?,
	cap: number,
	maxEncodedBytes: number,
	now: number
): (Schema.SavedRoom?, string?)
	if type(entry.encoded) ~= "string" or #entry.encoded == 0 then
		return nil, "bad_room"
	end
	if #entry.encoded > maxEncodedBytes then
		return nil, "room_too_large"
	end
	if slotId ~= nil then
		local existing = Gallery.find(profile, slotId)
		if existing == nil then
			return nil, "no_slot"
		end
		existing.name = entry.name
		existing.encoded = entry.encoded
		existing.themeId = entry.themeId
		existing.savedAt = now
		return existing, nil
	end
	if #profile.gallery >= cap then
		return nil, "gallery_full"
	end
	local room: Schema.SavedRoom = {
		id = "r" .. profile.nextRoomId,
		name = entry.name,
		encoded = entry.encoded,
		themeId = entry.themeId,
		savedAt = now,
		shareCode = nil,
		likes = 0,
	}
	profile.nextRoomId += 1
	table.insert(profile.gallery, room)
	return room, nil
end

function Gallery.delete(profile: Schema.Profile, slotId: string): Schema.SavedRoom?
	local r, i = Gallery.find(profile, slotId)
	if r and i then
		table.remove(profile.gallery, i)
	end
	return r
end

function Gallery.makeCode(
	randInt: (lo: number, hi: number) -> number,
	alphabet: string,
	length: number
): string
	local chars = table.create(length)
	for i = 1, length do
		local j = randInt(1, #alphabet)
		chars[i] = string.sub(alphabet, j, j)
	end
	return table.concat(chars)
end

-- Upper-cases, strips spaces/dashes, and checks every char is in the alphabet.
function Gallery.normalizeCode(raw: string, alphabet: string, length: number): string?
	if type(raw) ~= "string" then
		return nil
	end
	local s = string.upper((string.gsub(raw, "[%s%-]", "")))
	if #s ~= length then
		return nil
	end
	for i = 1, #s do
		if not string.find(alphabet, string.sub(s, i, i), 1, true) then
			return nil
		end
	end
	return s
end

export type CodecLike = { encode: (room: any) -> string, decode: (s: string) -> any }

function Gallery.stripCanvases(encoded: string, codec: CodecLike): string?
	local okDec, room = pcall(codec.decode, encoded)
	if not okDec or type(room) ~= "table" then
		return nil
	end
	room.canvases = {}
	local okEnc, out = pcall(codec.encode, room)
	if not okEnc or type(out) ~= "string" then
		return nil
	end
	return out
end

-- Visitor copy of a saved room: no author id, no timing data (QA W2-02),
-- optionally without canvases. Returns nil if the room can't be re-encoded.
function Gallery.forVisitor(encoded: string, codec: CodecLike, stripCanvases: boolean): string?
	local okDec, room = pcall(codec.decode, encoded)
	if not okDec or type(room) ~= "table" then
		return nil
	end
	room.ownerUserId = 0
	room.submittedAt = nil
	for _, it in room.items or {} do
		if type(it) == "table" then
			it.placedAt = 0
		end
	end
	if stripCanvases then
		room.canvases = {}
	end
	local okEnc, out = pcall(codec.encode, room)
	if not okEnc or type(out) ~= "string" then
		return nil
	end
	return out
end

return Gallery
