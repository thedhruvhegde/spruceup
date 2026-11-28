--!strict
--[[
	Fuzz: Scoring/PeerScore and Economy/Ledger.
	PeerScore
	  S1  every room score is finite and in 0..100; count <= distinct voters
	  S2  trust stays within cfg.peer.trust [min, max]
	  S3  permutation-invariant: shuffling the vote list (same records) gives
	      identical scores, trust and flags
	  S4  self-votes and votes for unknown rooms never change any score
	Ledger
	  L1  the balance never goes negative and always equals the sum of the
	      applied amounts; invalid amounts change nothing
	  L2  re-applying a key (within grantKeyKeepDays) never changes the balance
	  L3  the entry log stays <= maxLedgerEntries
]]
local Gen = require("./Gen")
local Config = require("../../src/shared/Config")
local PeerScore = require("../../src/shared/Scoring/PeerScore")
local Ledger = require("../../src/shared/Economy/Ledger")

type Rng = Gen.Rng

local cfg = Config.get("scoring")
local profileCfg = Config.get("economy").profile

local function genVotes(r: Rng): ({ any }, { number }, { [number]: number })
	local nRooms = r.int(1, 10)
	local rooms = {}
	for i = 1, nRooms do
		rooms[i] = 1000 + i
	end
	local nVoters = r.int(1, 14)
	local votes = {}
	local seq = 0
	local trust = {}
	for v = 1, nVoters do
		local voter = if v <= nRooms then 1000 + v else 2000 + v
		if r.chance(0.5) then
			trust[voter] = r.next() * 1.5
		end
		local style = r.int(1, 4) -- honest, all-5, all-1, random
		for _, owner in rooms do
			if owner ~= voter and r.chance(0.85) then
				seq += 1
				local stars = if style == 2 then 5 elseif style == 3 then 1 else r.int(1, 5)
				table.insert(votes, {
					roundId = "r",
					voterUserId = voter,
					ownerUserId = owner,
					stars = stars,
					weight = if voter >= 2000 then cfg.peer.spectatorWeight else 1,
					dwellSeconds = r.next() * 12,
					receivedAt = seq,
				})
			end
		end
	end
	return votes, rooms, trust
end

local function same(a: any, b: any): boolean
	if type(a) ~= type(b) then
		return false
	end
	if type(a) == "number" then
		return a == b or math.abs(a - b) < 1e-9
	end
	if type(a) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not same(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function sortedFlags(f: any): any
	local out = {}
	for id, reasons in f do
		local c = table.clone(reasons)
		table.sort(c)
		out[id] = c
	end
	return out
end

return function(T: any)
	T.describe("fuzz: Scoring/PeerScore", function()
		T.it("S1-S3: bounded scores and trust; invariant to voter order", function()
			local tc = cfg.peer.trust
			local fail = Gen.forAll("peerscore", Gen.n(250), function(r, _)
				local votes, rooms, trust = genVotes(r)
				local s1, t1, f1 = PeerScore.compute(votes, rooms, trust, cfg)
				local voters = {}
				for _, v in votes do
					voters[v.voterUserId] = true
				end
				local nv = 0
				for _ in voters do
					nv += 1
				end
				for owner, rs in s1 do
					if rs.score ~= rs.score or rs.score < 0 or rs.score > 100 then
						return false, `room {owner} score {rs.score}`
					end
					if rs.count > nv then
						return false, `room {owner} count {rs.count} > voters {nv}`
					end
				end
				for id, t in t1 do
					if t ~= t or t < tc.min - 1e-9 or t > tc.max + 1e-9 then
						return false, `trust of {id} = {t}`
					end
				end
				local s2, t2, f2 = PeerScore.compute(r.shuffle(votes), rooms, trust, cfg)
				if not same(s1, s2) then
					return false, "scores depend on vote order"
				end
				if not same(t1, t2) then
					return false, "trust depends on vote order"
				end
				if not same(sortedFlags(f1), sortedFlags(f2)) then
					return false, "flags depend on vote order"
				end
				return true
			end)
			T.expect(fail).toBe(nil)
		end)

		T.it("S4: self-votes and votes for unknown rooms never move a score", function()
			local fail = Gen.forAll("peerscore-self", Gen.n(150), function(r, _)
				local votes, rooms, trust = genVotes(r)
				local base = PeerScore.compute(votes, rooms, trust, cfg)
				local extra = table.clone(votes)
				local seq = #votes
				for _, owner in rooms do
					seq += 1
					table.insert(extra, {
						roundId = "r",
						voterUserId = owner,
						ownerUserId = owner,
						stars = 5,
						weight = 1,
						dwellSeconds = 10,
						receivedAt = seq,
					})
				end
				seq += 1
				table.insert(extra, {
					roundId = "r",
					voterUserId = 1001,
					ownerUserId = 99999,
					stars = 5,
					weight = 1,
					dwellSeconds = 10,
					receivedAt = seq,
				})
				local with = PeerScore.compute(extra, rooms, trust, cfg)
				for _, owner in rooms do
					local a, b = base[owner], with[owner]
					if (a == nil) ~= (b == nil) or (a and not same(a, b)) then
						return false, `room {owner} changed by a self-vote / unknown-room vote`
					end
				end
				return true
			end)
			T.expect(fail).toBe(nil)
		end)
	end)

	T.describe("fuzz: Economy/Ledger", function()
		T.it("L1-L3: balance never negative, equals applied sum, keys idempotent, log bounded", function()
			local fail = Gen.forAll("ledger", Gen.n(200), function(r, _)
				local w = { coins = r.int(0, 100), grants = {}, ledger = {} }
				local expected = w.coins
				local now = 1_800_000_000
				local used = {}
				for step = 1, 120 do
					now += r.int(0, 3600)
					local key
					if #used > 0 and r.chance(0.25) then
						key = r.pick(used)
					else
						key = "k" .. tostring(step) .. ":" .. tostring(r.int(1, 1e6))
					end
					local amount: any = r.int(-300, 300)
					if r.chance(0.05) then
						amount = r.pick({ 0 / 0, math.huge, 1.5, -1e12, 2 ^ 60 })
					end
					local had = w.grants[key] ~= nil
					local before = w.coins
					local ok, res = Ledger.apply(w :: any, amount, "fuzz", key, now, profileCfg)
					if res == "applied" then
						if had then
							return false, `key {key} applied twice`
						end
						expected += amount
						table.insert(used, key)
					elseif w.coins ~= before then
						return false, `{res} changed the balance`
					end
					if res == "duplicate" and not ok then
						return false, "duplicate must report ok"
					end
					if w.coins < 0 or w.coins ~= expected then
						return false, `balance {w.coins}, expected {expected}`
					end
					if #w.ledger > profileCfg.maxLedgerEntries then
						return false, `ledger grew to {#w.ledger}`
					end
				end
				return true
			end)
			T.expect(fail).toBe(nil)
		end)
	end)
end
