--!strict
--[[
	Decor/Strokes — pure client-side stroke history for wall canvases (wave 2).

	A stroke is the pixel diff of one user gesture on one wall canvas
	(before/after palette index per changed pixel). Undo and redo never call
	the server's Undo: they turn the diff back into CanvasBatch "runs" ops, so
	they also work when the player did other things in between.

	  Strokes.new(depth) -> History
	  Strokes.diff(before: Grid?, after: Grid?, size) -> { Change }   nil grid = empty canvas
	  Strokes.push(h, wallIndex, size, changes) -> Stroke?            ignores empty diffs, clears redo
	  Strokes.undo(h) -> Stroke?     Strokes.redo(h) -> Stroke?
	  Strokes.canUndo(h) / canRedo(h) / clear(h) / forgetWall(h, wallIndex)
	  Strokes.batches(stroke, which "before"|"after", batchCfg) -> { { op } }
	      ops of { op = "runs", runs = {...} }, split so every batch respects
	      batchCfg.maxOps, maxRunsPerOp and maxPixels.
]]

local Canvas = require("./Canvas")
local Tools = require("./Tools")

export type Change = { number } -- { flatIndex0, before, after }
export type Stroke = { wallIndex: number, size: number, changes: { Change } }
export type History = { depth: number, undo: { Stroke }, redo: { Stroke } }
export type BatchCfg = { maxOps: number, maxRunsPerOp: number, maxPixels: number }

local Strokes = {}

function Strokes.new(depth: number): History
	return { depth = math.max(1, depth), undo = {}, redo = {} }
end

function Strokes.diff(before: Canvas.Grid?, after: Canvas.Grid?, size: number): { Change }
	local out: { Change } = {}
	local a = if before then before.px else nil
	local b = if after then after.px else nil
	for i = 1, size * size do
		local va = if a then a[i] or 0 else 0
		local vb = if b then b[i] or 0 else 0
		if va ~= vb then
			table.insert(out, { i - 1, va, vb })
		end
	end
	return out
end

function Strokes.push(h: History, wallIndex: number, size: number, changes: { Change }): Stroke?
	if #changes == 0 then
		return nil
	end
	local s: Stroke = { wallIndex = wallIndex, size = size, changes = changes }
	table.insert(h.undo, s)
	while #h.undo > h.depth do
		table.remove(h.undo, 1)
	end
	table.clear(h.redo)
	return s
end

function Strokes.canUndo(h: History): boolean
	return #h.undo > 0
end
function Strokes.canRedo(h: History): boolean
	return #h.redo > 0
end

function Strokes.undo(h: History): Stroke?
	local s = table.remove(h.undo)
	if s then
		table.insert(h.redo, s)
	end
	return s
end

function Strokes.redo(h: History): Stroke?
	local s = table.remove(h.redo)
	if s then
		table.insert(h.undo, s)
	end
	return s
end

function Strokes.clear(h: History)
	table.clear(h.undo)
	table.clear(h.redo)
end

-- Drop strokes of a wall whose canvas was replaced underneath us (resync, size change).
function Strokes.forgetWall(h: History, wallIndex: number)
	for _, list in { h.undo, h.redo } do
		for i = #list, 1, -1 do
			if list[i].wallIndex == wallIndex then
				table.remove(list, i)
			end
		end
	end
end

function Strokes.batches(stroke: Stroke, which: string, cfg: BatchCfg): { { any } }
	local col = if which == "before" then 2 else 3
	local pixels: { { number } } = {}
	for _, c in stroke.changes do
		local k = c[1]
		table.insert(pixels, { k % stroke.size, k // stroke.size, c[col] })
	end
	local runs = Tools.toRuns(pixels)
	local batches: { { any } } = {}
	local ops: { any } = {}
	local curRuns: { { number } } = {}
	local batchPixels = 0
	local function closeOp()
		if #curRuns > 0 then
			table.insert(ops, { op = "runs", runs = curRuns })
			curRuns = {}
		end
	end
	local function closeBatch()
		closeOp()
		if #ops > 0 then
			table.insert(batches, ops)
			ops = {}
		end
		batchPixels = 0
	end
	for _, r in runs do
		if batchPixels + r[3] > cfg.maxPixels then
			closeBatch()
		end
		if #curRuns >= cfg.maxRunsPerOp then
			closeOp()
			if #ops >= cfg.maxOps then
				closeBatch()
			end
		end
		table.insert(curRuns, r)
		batchPixels += r[3]
	end
	closeBatch()
	return batches
end

return Strokes
