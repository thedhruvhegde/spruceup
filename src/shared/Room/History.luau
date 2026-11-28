--!strict
--[[
	Room/History — bounded undo/redo command stack (brief §7: >= 30 steps).

	A Command is { name, apply(room) -> (ok, reason?, uid?), revert(room) }.
	`apply` must leave the room untouched when it fails; it is called again on
	redo (and may fail then, e.g. the light cap was reached by a decor op, in
	which case the redo stack is dropped).

	local h = History.new(30)
	h:execute(room, cmd) -> (ok, reason?, uid?)  applies, pushes, clears redo
	h:undo(room) -> (ok, reason?, name?)
	h:redo(room) -> (ok, reason?, name?)
	h:canUndo() / h:canRedo() / h:undoCount() / h:redoCount() / h:clear()
	h:peekUndo() -> string?   name of the command undo would revert
]]

export type Command<R> = {
	name: string,
	apply: (room: R) -> (boolean, string?, number?),
	revert: (room: R) -> (),
}

export type History<R> = {
	maxDepth: number,
	undoStack: { Command<R> },
	redoStack: { Command<R> },
	execute: (self: History<R>, room: R, cmd: Command<R>) -> (boolean, string?, number?),
	push: (self: History<R>, cmd: Command<R>) -> (),
	undo: (self: History<R>, room: R) -> (boolean, string?, string?),
	redo: (self: History<R>, room: R) -> (boolean, string?, string?),
	canUndo: (self: History<R>) -> boolean,
	canRedo: (self: History<R>) -> boolean,
	undoCount: (self: History<R>) -> number,
	redoCount: (self: History<R>) -> number,
	peekUndo: (self: History<R>) -> string?,
	clear: (self: History<R>) -> (),
}

local History = {}

local MIN_DEPTH = 30

function History.new<R>(maxDepth: number?): History<R>
	local self = {
		maxDepth = math.max(maxDepth or MIN_DEPTH, MIN_DEPTH),
		undoStack = {},
		redoStack = {},
	}

	function self.push(h: History<R>, cmd: Command<R>)
		table.insert(h.undoStack, cmd)
		while #h.undoStack > h.maxDepth do
			table.remove(h.undoStack, 1)
		end
		table.clear(h.redoStack)
	end

	function self.execute(h: History<R>, room: R, cmd: Command<R>): (boolean, string?, number?)
		local ok, reason, uid = cmd.apply(room)
		if not ok then
			return false, reason or "rejected", nil
		end
		h:push(cmd)
		return true, nil, uid
	end

	function self.undo(h: History<R>, room: R): (boolean, string?, string?)
		local cmd = table.remove(h.undoStack)
		if cmd == nil then
			return false, "nothing_to_undo", nil
		end
		cmd.revert(room)
		table.insert(h.redoStack, cmd)
		return true, nil, cmd.name
	end

	function self.redo(h: History<R>, room: R): (boolean, string?, string?)
		local cmd = table.remove(h.redoStack)
		if cmd == nil then
			return false, "nothing_to_redo", nil
		end
		local ok, reason = cmd.apply(room)
		if not ok then
			table.clear(h.redoStack)
			return false, reason or "rejected", cmd.name
		end
		table.insert(h.undoStack, cmd)
		while #h.undoStack > h.maxDepth do
			table.remove(h.undoStack, 1)
		end
		return true, nil, cmd.name
	end

	function self.canUndo(h: History<R>): boolean
		return #h.undoStack > 0
	end
	function self.canRedo(h: History<R>): boolean
		return #h.redoStack > 0
	end
	function self.undoCount(h: History<R>): number
		return #h.undoStack
	end
	function self.redoCount(h: History<R>): number
		return #h.redoStack
	end
	function self.peekUndo(h: History<R>): string?
		local c = h.undoStack[#h.undoStack]
		return if c then c.name else nil
	end
	function self.clear(h: History<R>)
		table.clear(h.undoStack)
		table.clear(h.redoStack)
	end

	return (self :: any) :: History<R>
end

return History
