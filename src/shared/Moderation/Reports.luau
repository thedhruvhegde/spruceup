--!strict
--[[
	Reports — pure report book (brief §16).

	Target keys are opaque strings built by Reports.key():
	  round content:   "r:<roundId>:<ownerUserId>"   (one per room per round)
	  gallery content: "g:<galleryRoomId>"
	Each key carries a kind: "room" | "canvas" | "room_name". Hiding "room"
	hides everything on that key; hiding "canvas" hides only drawings, etc.

	book:file(reporterId, authorId?, key, kind, reporterTier) -> FileResult
	  * the reporter immediately stops seeing key/kind (personal hide)
	  * self-reports are refused
	  * a reporter's repeated report of the same target is idempotent
	  * at most cfg.maxReportsPerReporterPerRound accepted per round
	  * cfg.serverHideDistinctReporters distinct reporters (with tier >=
	    cfg.minReporterTierToCount) => server-wide hide pending human review
	book:isHiddenFor(viewerId, key, kind) / book:isServerHidden(key, kind)
	book:hide(key, kind, by) / book:unhide(key, kind)  -- admin
	book:resetRound() -- clears per-round counters, keeps hides
]]

export type Kind = "room" | "canvas" | "room_name"

export type Config = {
	serverHideDistinctReporters: number,
	maxReportsPerReporterPerRound: number,
	minReporterTierToCount: number,
}

export type FileResult = {
	accepted: boolean,
	reason: string?,
	personalHidden: boolean,
	serverHidden: boolean,
	newlyServerHidden: boolean,
	distinctReporters: number,
}

export type Book = {
	cfg: Config,
	personal: { [number]: { [string]: boolean } },
	server: { [string]: string },
	reporters: { [string]: { [number]: boolean } },
	reporterCounts: { [string]: number },
	perRound: { [number]: number },
	file: (
		self: Book,
		reporterId: number,
		authorId: number?,
		key: string,
		kind: Kind,
		reporterTier: number
	) -> FileResult,
	isHiddenFor: (self: Book, viewerId: number?, key: string, kind: Kind) -> boolean,
	isServerHidden: (self: Book, key: string, kind: Kind) -> boolean,
	hide: (self: Book, key: string, kind: Kind, by: string) -> boolean,
	unhide: (self: Book, key: string, kind: Kind) -> (),
	addPersonal: (self: Book, viewerId: number, key: string, kind: Kind) -> (),
	personalList: (self: Book, viewerId: number) -> { string },
	resetRound: (self: Book) -> (),
	forgetViewer: (self: Book, viewerId: number) -> (),
}

local KINDS: { [string]: boolean } = { room = true, canvas = true, room_name = true }

local Reports = {}

function Reports.isKind(k: any): boolean
	return type(k) == "string" and KINDS[k] == true
end

function Reports.key(scope: "round" | "gallery", a: string | number, b: (string | number)?): string
	if scope == "round" then
		return `r:{a}:{b}`
	end
	return `g:{a}`
end

local function slot(key: string, kind: Kind): string
	return kind .. "|" .. key
end

-- A "room" hide covers its canvas and name too.
local function covered(set: { [string]: any }, key: string, kind: Kind): boolean
	if set[slot(key, kind)] ~= nil then
		return true
	end
	if kind ~= "room" and set[slot(key, "room")] ~= nil then
		return true
	end
	return false
end

local function isServerHidden(self: Book, key: string, kind: Kind): boolean
	return covered(self.server, key, kind)
end

local function isHiddenFor(self: Book, viewerId: number?, key: string, kind: Kind): boolean
	if covered(self.server, key, kind) then
		return true
	end
	if viewerId ~= nil then
		local p = self.personal[viewerId]
		if p and covered(p, key, kind) then
			return true
		end
	end
	return false
end

local function addPersonal(self: Book, viewerId: number, key: string, kind: Kind)
	local p = self.personal[viewerId]
	if p == nil then
		p = {}
		self.personal[viewerId] = p
	end
	p[slot(key, kind)] = true
end

local function file(
	self: Book,
	reporterId: number,
	authorId: number?,
	key: string,
	kind: Kind,
	reporterTier: number
): FileResult
	local function result(accepted: boolean, reason: string?, newly: boolean, n: number): FileResult
		return {
			accepted = accepted,
			reason = reason,
			personalHidden = isHiddenFor(self, reporterId, key, kind),
			serverHidden = isServerHidden(self, key, kind),
			newlyServerHidden = newly,
			distinctReporters = n,
		}
	end
	if not KINDS[kind] then
		return result(false, "bad_kind", false, 0)
	end
	if authorId ~= nil and authorId == reporterId then
		return result(false, "own_content", false, 0)
	end
	local s = slot(key, kind)
	local set = self.reporters[s]
	if set and set[reporterId] then
		-- idempotent: re-reporting never adds weight
		return result(true, "duplicate", false, self.reporterCounts[s] or 0)
	end
	local used = self.perRound[reporterId] or 0
	if used >= self.cfg.maxReportsPerReporterPerRound then
		-- still hide it for the reporter, but it does not count toward a server hide
		addPersonal(self, reporterId, key, kind)
		return result(true, "report_quota", false, self.reporterCounts[s] or 0)
	end
	self.perRound[reporterId] = used + 1
	addPersonal(self, reporterId, key, kind)
	if set == nil then
		set = {}
		self.reporters[s] = set
	end
	set[reporterId] = true
	local n = self.reporterCounts[s] or 0
	if reporterTier >= self.cfg.minReporterTierToCount then
		n += 1
		self.reporterCounts[s] = n
	end
	local newly = false
	if n >= self.cfg.serverHideDistinctReporters and self.server[s] == nil then
		self.server[s] = "reports"
		newly = true
	end
	return result(true, nil, newly, n)
end

local function hide(self: Book, key: string, kind: Kind, by: string): boolean
	if not KINDS[kind] then
		return false
	end
	local s = slot(key, kind)
	local was = self.server[s] ~= nil
	self.server[s] = by
	return not was
end

local function unhide(self: Book, key: string, kind: Kind)
	local s = slot(key, kind)
	self.server[s] = nil
	self.reporters[s] = nil
	self.reporterCounts[s] = nil
end

local function personalList(self: Book, viewerId: number): { string }
	local out = {}
	for s in self.personal[viewerId] or {} do
		table.insert(out, s)
	end
	table.sort(out)
	return out
end

local function resetRound(self: Book)
	table.clear(self.perRound)
	-- Round-scoped report tallies are dropped; hides (personal + server) stay.
	for s in self.reporters do
		if string.find(s, "|r:", 1, true) then
			self.reporters[s] = nil
			self.reporterCounts[s] = nil
		end
	end
end

local function forgetViewer(self: Book, viewerId: number)
	self.personal[viewerId] = nil
	self.perRound[viewerId] = nil
end

-- Parse a persisted personal-hide slot ("kind|key") back into its parts.
function Reports.parseSlot(s: string): (Kind?, string?)
	local kind, key = string.match(s, "^([a-z_]+)|(.+)$")
	if kind and KINDS[kind] and key then
		return kind :: Kind, key
	end
	return nil, nil
end

function Reports.new(cfg: Config): Book
	return {
		cfg = cfg,
		personal = {},
		server = {},
		reporters = {},
		reporterCounts = {},
		perRound = {},
		file = file,
		isHiddenFor = isHiddenFor,
		isServerHidden = isServerHidden,
		hide = hide,
		unhide = unhide,
		addPersonal = addPersonal,
		personalList = personalList,
		resetRound = resetRound,
		forgetViewer = forgetViewer,
	}
end

return Reports
