--!strict
-- Remote definitions owned by the UI domain. Same shape as entries in
-- Definitions.luau. Names must be globally unique (Definitions asserts it).
--
-- Intentionally empty. The UI's persistence remotes already exist in
-- Ext/Economy.luau and the UI uses them instead of defining duplicates:
--   SaveSettings   (Function) settings -> profile.settings (shape = Shared/UI/Settings.toWire)
--   SetFavourite   (Function) { itemId, on }
--   AddSwatch      (Function) { color }
--   GetProfileView (Function) loads settings, favourites, recents, swatches, wallet
-- Tutorial progress uses the base TutorialProgress remote.
local Guard = require("../../Guard")
local _ = Guard

local defs: { [string]: any } = {}

return defs
