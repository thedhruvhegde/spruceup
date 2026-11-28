--!strict
--[[
	UI/Inventory/Lists — favourites with folders, recents and the 1–9
	hotbar (pure). Every function returns a NEW table; inputs are never
	mutated, so the UI can keep the previous state for undo.

	Favourites = { folders: { Folder } }, Folder = { id, name, items: {itemId} }
	The first folder ("fav", "Favourites") always exists and cannot be
	deleted or renamed away; deleting another folder moves its items there.
	  Lists.newFavorites() / Lists.fromFlat(ids, cap?)   (profile's flat list)
	  Lists.flatten(fav) -> { itemId }   unique, folder order (for SetFavourite)
	  Lists.isFavorite(fav, id) -> boolean   Lists.folderOf(fav, id) -> folderId?
	  Lists.addFavorite(fav, id, folderId?, cap) -> (fav, ok, reason?)
	  Lists.removeFavorite(fav, id) -> fav           (from every folder)
	  Lists.moveFavorite(fav, id, folderId) -> (fav, ok)
	  Lists.createFolder(fav, name, maxFolders) -> (fav, id?, reason?)
	  Lists.renameFolder(fav, id, name) -> (fav, ok)
	  Lists.deleteFolder(fav, id) -> (fav, ok)
	Hotbar = { [1..9]: itemId? } (array with holes allowed; use Lists.HOTBAR)
	  Lists.hotbarSet(bar, slot, id) -> bar   an item lives in one slot: it
	    swaps with whatever was in the target slot
	  Lists.hotbarClear(bar, slot) -> bar     Lists.hotbarSlotOf(bar, id) -> slot?
	  Lists.hotbarFirstFree(bar) -> slot?     Lists.keyToSlot(keyName) -> slot?
	Recents
	  Lists.pushRecent(list, id, cap) -> list   most recent first, deduped
]]

export type Folder = { id: string, name: string, items: { string } }
export type Favorites = { folders: { Folder } }

local Lists = {}

Lists.HOTBAR = 9
Lists.DEFAULT_FOLDER = "fav"

local function clone(fav: Favorites): Favorites
	local folders = {}
	for i, f in fav.folders do
		folders[i] = { id = f.id, name = f.name, items = table.clone(f.items) }
	end
	return { folders = folders }
end

function Lists.newFavorites(): Favorites
	return { folders = { { id = Lists.DEFAULT_FOLDER, name = "Favourites", items = {} } } }
end

local function total(fav: Favorites): number
	local n = 0
	for _, f in fav.folders do
		n += #f.items
	end
	return n
end

local function folder(fav: Favorites, id: string?): Folder?
	for _, f in fav.folders do
		if f.id == (id or Lists.DEFAULT_FOLDER) then
			return f
		end
	end
	return nil
end

function Lists.fromFlat(ids: { string }?, cap: number?): Favorites
	local fav = Lists.newFavorites()
	local seen = {}
	for _, id in ids or {} do
		if type(id) == "string" and not seen[id] and (cap == nil or #fav.folders[1].items < cap) then
			seen[id] = true
			table.insert(fav.folders[1].items, id)
		end
	end
	return fav
end

function Lists.flatten(fav: Favorites): { string }
	local out, seen = {}, {}
	for _, f in fav.folders do
		for _, id in f.items do
			if not seen[id] then
				seen[id] = true
				table.insert(out, id)
			end
		end
	end
	return out
end

function Lists.folderOf(fav: Favorites, id: string): string?
	for _, f in fav.folders do
		if table.find(f.items, id) then
			return f.id
		end
	end
	return nil
end

function Lists.isFavorite(fav: Favorites, id: string): boolean
	return Lists.folderOf(fav, id) ~= nil
end

function Lists.removeFavorite(fav: Favorites, id: string): Favorites
	local out = clone(fav)
	for _, f in out.folders do
		local i = table.find(f.items, id)
		while i do
			table.remove(f.items, i)
			i = table.find(f.items, id)
		end
	end
	return out
end

function Lists.addFavorite(
	fav: Favorites,
	id: string,
	folderId: string?,
	cap: number
): (Favorites, boolean, string?)
	if folder(fav, folderId) == nil then
		return fav, false, "no_folder"
	end
	local already = Lists.isFavorite(fav, id)
	if not already and total(fav) >= cap then
		return fav, false, "favorites_full"
	end
	local out = Lists.removeFavorite(fav, id)
	local f = folder(out, folderId) :: Folder
	table.insert(f.items, 1, id)
	return out, true, nil
end

function Lists.moveFavorite(fav: Favorites, id: string, folderId: string): (Favorites, boolean)
	if not Lists.isFavorite(fav, id) or folder(fav, folderId) == nil then
		return fav, false
	end
	local out = Lists.removeFavorite(fav, id)
	table.insert((folder(out, folderId) :: Folder).items, 1, id)
	return out, true
end

local function cleanName(name: string): string
	local s = string.gsub(name, "%s+", " ")
	s = string.gsub(s, "^ ", "")
	s = string.gsub(s, " $", "")
	return string.sub(s, 1, 24)
end

function Lists.createFolder(fav: Favorites, name: string, maxFolders: number): (Favorites, string?, string?)
	local n = cleanName(name or "")
	if n == "" then
		return fav, nil, "bad_name"
	end
	if #fav.folders >= maxFolders then
		return fav, nil, "too_many_folders"
	end
	for _, f in fav.folders do
		if string.lower(f.name) == string.lower(n) then
			return fav, nil, "duplicate_name"
		end
	end
	local out = clone(fav)
	local k = #out.folders
	local id
	repeat
		k += 1
		id = "f" .. k
	until folder(out, id) == nil
	table.insert(out.folders, { id = id, name = n, items = {} })
	return out, id, nil
end

function Lists.renameFolder(fav: Favorites, id: string, name: string): (Favorites, boolean)
	local n = cleanName(name or "")
	if n == "" or folder(fav, id) == nil then
		return fav, false
	end
	local out = clone(fav)
	local f = folder(out, id) :: Folder
	f.name = n
	return out, true
end

function Lists.deleteFolder(fav: Favorites, id: string): (Favorites, boolean)
	if id == Lists.DEFAULT_FOLDER or folder(fav, id) == nil then
		return fav, false
	end
	local out = clone(fav)
	local default = folder(out, Lists.DEFAULT_FOLDER) :: Folder
	for i, f in out.folders do
		if f.id == id then
			for _, item in f.items do
				if not table.find(default.items, item) then
					table.insert(default.items, item)
				end
			end
			table.remove(out.folders, i)
			break
		end
	end
	return out, true
end

-- ---------------------------------------------------------------- hotbar

-- Persistence (SaveInventoryLayout / GetProfileView). The server stores a
-- dense 9-entry hotbar ("" = empty) and folders as {name, items}; folder ids
-- are positional on load (first folder is the default "fav").
export type Layout = { hotbar: { string }, folders: { { name: string, items: { string } } } }

function Lists.toLayout(fav: Favorites, bar: { [number]: string }): Layout
	local hotbar = {}
	for i = 1, Lists.HOTBAR do
		hotbar[i] = bar[i] or ""
	end
	local folders = {}
	for i, f in fav.folders do
		if i > 8 then
			break
		end
		local items = {}
		for j, id in f.items do
			if j > 60 then
				break
			end
			items[j] = id
		end
		table.insert(folders, { name = string.sub(f.name, 1, 24), items = items })
	end
	return { hotbar = hotbar, folders = folders }
end

function Lists.fromLayout(layout: any): (Favorites?, { [number]: string })
	local bar: { [number]: string } = {}
	if type(layout) == "table" and type(layout.hotbar) == "table" then
		for i = 1, Lists.HOTBAR do
			local id = layout.hotbar[i]
			if type(id) == "string" and id ~= "" then
				bar[i] = id
			end
		end
	end
	local fav: Favorites? = nil
	if type(layout) == "table" and type(layout.folders) == "table" and #layout.folders > 0 then
		local folders = {}
		for i, f in layout.folders do
			if type(f) == "table" and type(f.name) == "string" and type(f.items) == "table" then
				local items = {}
				for _, id in f.items do
					if type(id) == "string" then
						table.insert(items, id)
					end
				end
				table.insert(folders, {
					id = if #folders == 0 then Lists.DEFAULT_FOLDER else "f" .. tostring(i),
					name = f.name,
					items = items,
				})
			end
		end
		if #folders > 0 then
			fav = { folders = folders }
		end
	end
	return fav, bar
end

function Lists.layoutKey(layout: Layout): string
	local parts = { table.concat(layout.hotbar, ",") }
	for _, f in layout.folders do
		table.insert(parts, f.name .. ":" .. table.concat(f.items, ","))
	end
	return table.concat(parts, "|")
end

function Lists.hotbarSlotOf(bar: { [number]: string }, id: string): number?
	for i = 1, Lists.HOTBAR do
		if bar[i] == id then
			return i
		end
	end
	return nil
end

function Lists.hotbarSet(bar: { [number]: string }, slot: number, id: string): { [number]: string }
	if slot < 1 or slot > Lists.HOTBAR or slot % 1 ~= 0 then
		return bar
	end
	local out = table.clone(bar)
	local from = Lists.hotbarSlotOf(out, id)
	local displaced = out[slot]
	out[slot] = id
	if from and from ~= slot then
		out[from] = displaced -- swap (nil clears)
	end
	return out
end

function Lists.hotbarClear(bar: { [number]: string }, slot: number): { [number]: string }
	local out = table.clone(bar)
	out[slot] = nil
	return out
end

function Lists.hotbarFirstFree(bar: { [number]: string }): number?
	for i = 1, Lists.HOTBAR do
		if bar[i] == nil then
			return i
		end
	end
	return nil
end

local KEY_WORDS = { One = 1, Two = 2, Three = 3, Four = 4, Five = 5, Six = 6, Seven = 7, Eight = 8, Nine = 9 }

-- "One".."Nine" (Enum.KeyCode names), "KeypadOne".., or "1".."9".
function Lists.keyToSlot(key: string): number?
	local n = tonumber(key)
	if n and n >= 1 and n <= 9 and n % 1 == 0 then
		return n
	end
	local word = string.gsub(key, "^Keypad", "")
	return KEY_WORDS[word]
end

-- ---------------------------------------------------------------- recents

function Lists.pushRecent(list: { string }, id: string, cap: number): { string }
	local out = { id }
	for _, x in list do
		if x ~= id and #out < cap then
			table.insert(out, x)
		end
	end
	return out
end

return Lists
