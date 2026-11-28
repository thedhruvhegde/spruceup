--!strict
local PeerScore = require("../../../src/shared/Scoring/PeerScore")
local H = require("./helpers")

local cfg = H.cfg()
local V = H.vote

-- 6 builders; honest stars follow quality q[owner].
local Q = { [1] = 5, [2] = 4, [3] = 3, [4] = 3, [5] = 2, [6] = 1 }
local ROOMS = { 1, 2, 3, 4, 5, 6 }

local function honestVotes(skip: { number }?): { any }
	local out = {}
	for voter = 1, 6 do
		if not (skip and table.find(skip, voter)) then
			for owner = 1, 6 do
				if owner ~= voter then
					table.insert(out, V(voter, owner, Q[owner]))
				end
			end
		end
	end
	return out
end

return function(T)
	T.describe("PeerScore", function()
		T.it("ranks rooms by honest consensus and stays in 0..100", function()
			local s = PeerScore.compute(honestVotes(), ROOMS, {}, cfg)
			T.expect(s[1].score > s[2].score and s[2].score > s[3].score and s[5].score > s[6].score)
				.toBe(true)
			for _, r in ROOMS do
				T.expect(s[r].score >= 0 and s[r].score <= 100).toBe(true)
				T.expect(s[r].count).toBe(5)
			end
		end)
		T.it("ignores self votes, short dwell and rooms outside the round", function()
			local votes = honestVotes()
			table.insert(votes, V(1, 1, 5))
			table.insert(votes, V(40, 6, 5, { dwell = 1 }))
			table.insert(votes, V(2, 99, 5))
			local s, _, _, extra = PeerScore.compute(votes, ROOMS, {}, cfg)
			T.expect(s[1].count).toBe(5)
			T.expect(s[99]).toBe(nil)
			T.expect(extra.voterStats[1].selfVotes).toBe(1)
			local base = PeerScore.compute(honestVotes(), ROOMS, {}, cfg)
			T.expect(H.near(s[6].score, base[6].score)).toBe(true)
		end)
		T.it("keeps only the last vote per voter and room", function()
			local votes = honestVotes()
			table.insert(votes, V(2, 6, 5, { at = -1 })) -- older: ignored
			local s = PeerScore.compute(votes, ROOMS, {}, cfg)
			local base = PeerScore.compute(honestVotes(), ROOMS, {}, cfg)
			T.expect(H.near(s[6].score, base[6].score)).toBe(true)
			table.insert(votes, V(2, 6, 5, { at = 10 })) -- newer: overwrites
			local s2 = PeerScore.compute(votes, ROOMS, {}, cfg)
			T.expect(s2[6].score > base[6].score).toBe(true)
			T.expect(s2[6].count).toBe(5)
		end)
		T.it("down-weights flat voters", function()
			local votes = honestVotes({ 6 })
			for owner = 1, 5 do
				table.insert(votes, V(6, owner, 5))
			end
			local _, _, _, extra = PeerScore.compute(votes, ROOMS, {}, cfg)
			T.expect(extra.voterStats[6].flat).toBe(true)
			T.expect(extra.voterStats[6].effectiveWeight <= cfg.peer.flatVoterWeight + 1e-9).toBe(true)
			T.expect(extra.voterStats[1].flat).toBe(false)
		end)
		T.it("applies the spectator weight passed on the vote", function()
			local votes = honestVotes()
			for owner = 1, 6 do
				table.insert(votes, V(50, owner, 6 - Q[owner], { weight = cfg.peer.spectatorWeight }))
			end
			local _, _, _, extra = PeerScore.compute(votes, ROOMS, {}, cfg)
			T.expect(H.near(extra.voterStats[50].effectiveWeight, cfg.peer.spectatorWeight)).toBe(true)
		end)
		T.it("trims the extremes with 10+ votes", function()
			local votes = {}
			for voter = 10, 21 do
				table.insert(votes, V(voter, 1, 3))
				table.insert(votes, V(voter, 2, if voter % 2 == 0 then 2 else 4))
			end
			votes[1].stars = 5 -- one outlier on room 1
			local trimmed = PeerScore.compute(votes, { 1, 2 }, {}, cfg)
			local c2 = table.clone(cfg)
			c2.peer = table.clone(cfg.peer)
			c2.peer.trimMinVotes = 1000
			local untrimmed = PeerScore.compute(votes, { 1, 2 }, {}, c2)
			T.expect(trimmed[1].score < untrimmed[1].score).toBe(true)
		end)
		T.it("shrinks rooms with few votes toward the round mean", function()
			local votes = honestVotes()
			table.insert(votes, V(1, 7, 5))
			local s = PeerScore.compute(votes, { 1, 2, 3, 4, 5, 6, 7 }, {}, cfg)
			T.expect(s[7].score < 85).toBe(true)
			T.expect(s[7].count).toBe(1)
			local none = PeerScore.compute(honestVotes(), { 1, 2, 3, 4, 5, 6, 8 }, {}, cfg)
			T.expect(none[8].count).toBe(0)
			T.expect(none[8].score > 0 and none[8].score < 100).toBe(true)
		end)
		T.it("raises trust for agreeing voters and lowers it for contrarians, within bounds", function()
			local votes = honestVotes({ 6 })
			for owner = 1, 5 do
				table.insert(votes, V(6, owner, 6 - Q[owner]))
			end
			local trust = { [1] = 1.2, [6] = 0.41 }
			local _, nt = PeerScore.compute(votes, ROOMS, trust, cfg)
			T.expect(nt[6] < 0.41 + 1e-9 and nt[6] >= cfg.peer.trust.min).toBe(true)
			T.expect(nt[2] > cfg.peer.trust.initial).toBe(true)
			T.expect(nt[1] <= cfg.peer.trust.max).toBe(true)
		end)
		T.it("flags mutual 5-star pairs that sink everyone else", function()
			local votes = honestVotes({ 5, 6 })
			for owner = 1, 6 do
				if owner ~= 5 then
					table.insert(votes, V(5, owner, if owner == 6 then 5 else 1))
				end
				if owner ~= 6 then
					table.insert(votes, V(6, owner, if owner == 5 then 5 else 1))
				end
			end
			local s, nt, flags = PeerScore.compute(votes, ROOMS, {}, cfg)
			T.expect(flags[5] ~= nil and table.find(flags[5], "mutual_high") ~= nil).toBe(true)
			T.expect(flags[6] ~= nil).toBe(true)
			T.expect(flags[1]).toBe(nil)
			T.expect(nt[5] < cfg.peer.trust.initial).toBe(true)
			T.expect(s[1].score > s[6].score).toBe(true)
		end)
		T.it("reduces mutual weight for party pairs", function()
			local votes = honestVotes()
			for _, v in votes do
				if
					(v.voterUserId == 5 and v.ownerUserId == 6) or (v.voterUserId == 6 and v.ownerUserId == 5)
				then
					v.stars = 5
				end
			end
			local plain = PeerScore.compute(votes, ROOMS, {}, cfg)
			local party = PeerScore.compute(votes, ROOMS, {}, cfg, {
				isParty = function(a: number, b: number): boolean
					return (a == 5 and b == 6) or (a == 6 and b == 5)
				end,
			})
			T.expect(party[6].score < plain[6].score).toBe(true)
		end)
		T.it("flags identical patterns across rounds using the passed history", function()
			local history = {}
			local trust = {}
			local flagged = false
			for r = 1, 5 do
				local votes = {}
				local q = {}
				for o = 1, 8 do
					q[o] = ((o * 7 + r * 3) % 5) + 1
				end
				for voter = 1, 8 do
					for owner = 1, 8 do
						if owner ~= voter then
							local s
							if voter == 7 or voter == 8 then
								s = ((owner * 3 + r) % 5) + 1 -- shared arbitrary pattern
							else
								s = q[owner]
							end
							table.insert(votes, V(voter, owner, s, { roundId = `r{r}` }))
						end
					end
				end
				local _, nt, flags, extra = PeerScore.compute(
					votes,
					{ 1, 2, 3, 4, 5, 6, 7, 8 },
					trust,
					cfg,
					{ history = history, roundId = `r{r}` }
				)
				trust, history = nt, extra.history
				if flags[7] and table.find(flags[7], "pattern") then
					flagged = true
				end
				T.expect(flags[1]).toBe(nil)
			end
			T.expect(flagged).toBe(true)
			T.expect(#history[7].rounds <= cfg.peer.collusion.historyRounds).toBe(true)
		end)
		T.it("is deterministic regardless of vote order", function()
			local votes = honestVotes()
			votes[3].stars = 2
			local a = PeerScore.compute(votes, ROOMS, {}, cfg)
			local rev = {}
			for i = #votes, 1, -1 do
				table.insert(rev, votes[i])
			end
			local b = PeerScore.compute(rev, ROOMS, {}, cfg)
			for _, r in ROOMS do
				T.expect(H.near(a[r].score, b[r].score, 1e-9)).toBe(true)
			end
		end)
	end)
end
