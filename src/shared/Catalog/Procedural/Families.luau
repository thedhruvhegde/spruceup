--!strict
--[[
	Families — the slot contract for every procedural builder key.

	For each asset.fallback key: category, reference footprint {W, D} and
	height (studs), surfaces, and the colour slots the builder emits, each with
	its palette role (main, soft, accent, dark, light, glow; the roles of
	tools/catalog/generate.py). Content should give items with this fallback
	exactly these slot names. Shapes.build also remaps unknown slot names onto
	an item's declared slots in order, so a mismatch never leaves a slot empty
	as long as the item declares no more slots than the builder emits.

	Pure data; used by tests/unit/catalog, tools/art and docs/art/families.md.
]]

export type Family = {
	cat: string,
	fp: { number },
	h: number,
	surf: { string },
	slots: { { string } }, -- { {slot, role}, ... } in builder order
	light: boolean?,
}

local F: { [string]: Family } = {}

-- One entry per line: tools/catalog/generate.py parses these lines.
-- stylua: ignore start
-- wave 1 keys (mirrors tools/catalog/generate.py FAMILIES)
F.sofa_box = { cat = "seating", fp = { 7.0, 3.5 }, h = 3.0, surf = { "floor" }, slots = { { "frame", "main" }, { "cushion", "soft" }, { "legs", "dark" } } }
F.armchair = { cat = "seating", fp = { 3.0, 3.0 }, h = 3.0, surf = { "floor" }, slots = { { "frame", "main" }, { "cushion", "soft" }, { "legs", "dark" } } }
F.chair = { cat = "seating", fp = { 2.0, 2.0 }, h = 3.5, surf = { "floor" }, slots = { { "frame", "main" }, { "seat", "soft" }, { "legs", "dark" } } }
F.stool = { cat = "seating", fp = { 1.5, 1.5 }, h = 2.5, surf = { "floor" }, slots = { { "seat", "main" }, { "legs", "dark" } } }
F.bench = { cat = "seating", fp = { 4.5, 1.5 }, h = 2.0, surf = { "floor" }, slots = { { "seat", "main" }, { "legs", "dark" } } }
F.bean_bag = { cat = "seating", fp = { 3.0, 3.0 }, h = 2.0, surf = { "floor" }, slots = { { "bag", "main" }, { "patch", "accent" } } }
F.throne = { cat = "seating", fp = { 3.5, 3.0 }, h = 5.5, surf = { "floor" }, slots = { { "frame", "main" }, { "cushion", "soft" }, { "trim", "accent" } } }
F.ottoman = { cat = "seating", fp = { 2.0, 2.0 }, h = 1.5, surf = { "floor" }, slots = { { "top", "soft" }, { "base", "main" }, { "legs", "dark" } } }
F.bed = { cat = "beds", fp = { 6.0, 7.5 }, h = 3.5, surf = { "floor" }, slots = { { "frame", "main" }, { "mattress", "light" }, { "blanket", "soft" }, { "pillow", "light" } } }
F.desk = { cat = "tables", fp = { 4.5, 2.5 }, h = 2.75, surf = { "floor" }, slots = { { "top", "main" }, { "body", "main" }, { "legs", "dark" }, { "handles", "accent" } } }
F.table = { cat = "tables", fp = { 6.0, 3.5 }, h = 2.75, surf = { "floor" }, slots = { { "top", "main" }, { "legs", "dark" } } }
F.table_round = { cat = "tables", fp = { 3.0, 3.0 }, h = 2.75, surf = { "floor" }, slots = { { "top", "main" }, { "pedestal", "dark" } } }
F.bookshelf = { cat = "storage", fp = { 3.0, 1.5 }, h = 6.5, surf = { "floor" }, slots = { { "frame", "main" }, { "shelves", "light" }, { "books", "accent" } } }
F.dresser = { cat = "storage", fp = { 4.0, 2.0 }, h = 3.5, surf = { "floor" }, slots = { { "body", "main" }, { "drawers", "light" }, { "handles", "accent" } } }
F.wardrobe = { cat = "storage", fp = { 4.0, 2.0 }, h = 7.5, surf = { "floor" }, slots = { { "body", "main" }, { "doors", "light" }, { "handles", "accent" } } }
F.nightstand = { cat = "storage", fp = { 2.0, 1.5 }, h = 2.25, surf = { "floor" }, slots = { { "body", "main" }, { "drawer", "light" }, { "handle", "accent" } } }
F.chest = { cat = "storage", fp = { 3.0, 2.0 }, h = 2.0, surf = { "floor" }, slots = { { "body", "main" }, { "lid", "main" }, { "bands", "accent" } } }
F.crate = { cat = "storage", fp = { 2.0, 2.0 }, h = 2.0, surf = { "floor" }, slots = { { "box", "main" }, { "slats", "dark" } } }
F.floor_lamp = { cat = "lighting", fp = { 1.5, 1.5 }, h = 6.0, surf = { "floor" }, slots = { { "base", "dark" }, { "pole", "dark" }, { "shade", "light" }, { "bulb", "glow" } }, light = true }
F.table_lamp = { cat = "lighting", fp = { 1.0, 1.0 }, h = 1.75, surf = { "floor" }, slots = { { "base", "main" }, { "shade", "light" }, { "bulb", "glow" } }, light = true }
F.ceiling_lamp = { cat = "lighting", fp = { 2.0, 2.0 }, h = 2.5, surf = { "ceiling" }, slots = { { "canopy", "dark" }, { "cord", "dark" }, { "shade", "main" }, { "bulb", "glow" } }, light = true }
F.chandelier = { cat = "lighting", fp = { 3.5, 3.5 }, h = 3.0, surf = { "ceiling" }, slots = { { "frame", "accent" }, { "candles", "light" }, { "flames", "glow" } }, light = true }
F.paper_lantern = { cat = "lighting", fp = { 2.0, 2.0 }, h = 2.5, surf = { "ceiling" }, slots = { { "shade", "light" }, { "ribs", "accent" }, { "cord", "dark" } }, light = true }
F.sconce = { cat = "lighting", fp = { 1.0, 1.0 }, h = 1.5, surf = { "wall" }, slots = { { "plate", "dark" }, { "arm", "accent" }, { "shade", "light" }, { "bulb", "glow" } }, light = true }
F.light_strip = { cat = "lighting", fp = { 6.0, 0.5 }, h = 0.5, surf = { "wall", "ceiling" }, slots = { { "housing", "dark" }, { "glow", "glow" } }, light = true }
F.neon_sign = { cat = "lighting", fp = { 4.0, 0.5 }, h = 2.0, surf = { "wall" }, slots = { { "backing", "dark" }, { "tube", "glow" } }, light = true }
F.string_lights = { cat = "lighting", fp = { 8.0, 0.5 }, h = 1.0, surf = { "wall", "ceiling" }, slots = { { "wire", "dark" }, { "bulbs", "glow" } }, light = true }
F.candle_cluster = { cat = "lighting", fp = { 1.0, 1.0 }, h = 1.0, surf = { "floor" }, slots = { { "wax", "light" }, { "holder", "accent" } }, light = true }
F.candelabra = { cat = "lighting", fp = { 1.5, 1.0 }, h = 2.5, surf = { "floor" }, slots = { { "stand", "accent" }, { "candles", "light" }, { "flames", "glow" } }, light = true }
F.lantern = { cat = "lighting", fp = { 1.0, 1.0 }, h = 1.5, surf = { "floor" }, slots = { { "frame", "dark" }, { "glass", "glow" }, { "handle", "dark" } }, light = true }
F.fireplace = { cat = "lighting", fp = { 5.0, 2.0 }, h = 5.0, surf = { "floor" }, slots = { { "surround", "main" }, { "mantel", "dark" }, { "firebox", "dark" }, { "fire", "glow" } }, light = true }
F.lava_lamp = { cat = "lighting", fp = { 1.0, 1.0 }, h = 2.0, surf = { "floor" }, slots = { { "base", "dark" }, { "glass", "soft" }, { "blobs", "glow" } }, light = true }
F.rug_rect = { cat = "rugs", fp = { 6.0, 4.0 }, h = 0.1, surf = { "floor" }, slots = { { "field", "main" }, { "border", "accent" } } }
F.rug_round = { cat = "rugs", fp = { 5.0, 5.0 }, h = 0.1, surf = { "floor" }, slots = { { "field", "main" }, { "border", "accent" } } }
F.mirror = { cat = "wall_decor", fp = { 2.5, 0.5 }, h = 4.0, surf = { "wall" }, slots = { { "frame", "accent" }, { "glass", "light" } } }
F.frame = { cat = "wall_decor", fp = { 2.5, 0.5 }, h = 3.0, surf = { "wall" }, slots = { { "frame", "accent" }, { "canvas", "soft" }, { "paint", "main" } } }
F.poster = { cat = "wall_decor", fp = { 2.5, 0.5 }, h = 3.5, surf = { "wall" }, slots = { { "paper", "light" }, { "print", "main" }, { "accent", "accent" } } }
F.clock_wall = { cat = "wall_decor", fp = { 1.5, 0.5 }, h = 1.5, surf = { "wall" }, slots = { { "rim", "accent" }, { "face", "light" }, { "hands", "dark" } } }
F.tapestry = { cat = "wall_decor", fp = { 4.0, 0.5 }, h = 5.0, surf = { "wall" }, slots = { { "fabric", "main" }, { "pattern", "accent" }, { "rod", "dark" } } }
F.wall_shelf = { cat = "wall_decor", fp = { 3.0, 1.0 }, h = 1.0, surf = { "wall" }, slots = { { "board", "main" }, { "brackets", "dark" } } }
F.plant_pot = { cat = "plants", fp = { 1.0, 1.0 }, h = 1.5, surf = { "floor" }, slots = { { "pot", "accent" }, { "leaves", "main" } } }
F.plant_tall = { cat = "plants", fp = { 2.0, 2.0 }, h = 5.0, surf = { "floor" }, slots = { { "pot", "accent" }, { "trunk", "dark" }, { "leaves", "main" } } }
F.tree_cone = { cat = "plants", fp = { 3.5, 3.5 }, h = 8.0, surf = { "floor" }, slots = { { "pot", "accent" }, { "tree", "main" }, { "ornaments", "glow" } } }
F.hanging_plant = { cat = "plants", fp = { 1.5, 1.5 }, h = 3.0, surf = { "ceiling" }, slots = { { "cord", "dark" }, { "pot", "accent" }, { "leaves", "main" } } }
F.coral = { cat = "plants", fp = { 2.0, 2.0 }, h = 2.5, surf = { "floor" }, slots = { { "rock", "dark" }, { "branches", "accent" } } }
F.flower_vase = { cat = "plants", fp = { 1.0, 1.0 }, h = 2.0, surf = { "floor" }, slots = { { "vase", "accent" }, { "stems", "dark" }, { "blooms", "main" } } }
F.pillow = { cat = "textiles", fp = { 1.5, 1.0 }, h = 1.0, surf = { "floor" }, slots = { { "fabric", "soft" }, { "trim", "accent" } } }
F.throw = { cat = "textiles", fp = { 2.0, 1.5 }, h = 0.5, surf = { "floor" }, slots = { { "fabric", "main" }, { "stripe", "light" } } }
F.curtain = { cat = "textiles", fp = { 4.0, 0.5 }, h = 9.0, surf = { "wall" }, slots = { { "rod", "dark" }, { "fabric", "main" }, { "tieback", "accent" } } }
F.floor_cushion = { cat = "textiles", fp = { 2.0, 2.0 }, h = 0.5, surf = { "floor" }, slots = { { "fabric", "soft" }, { "tuft", "accent" } } }
F.counter = { cat = "kitchen_bath", fp = { 4.0, 2.5 }, h = 3.25, surf = { "floor" }, slots = { { "base", "main" }, { "top", "light" }, { "handles", "accent" } } }
F.fridge = { cat = "kitchen_bath", fp = { 3.0, 2.5 }, h = 7.0, surf = { "floor" }, slots = { { "body", "main" }, { "handle", "accent" } } }
F.stove = { cat = "kitchen_bath", fp = { 3.0, 2.5 }, h = 3.25, surf = { "floor" }, slots = { { "body", "main" }, { "top", "dark" }, { "knobs", "accent" } } }
F.sink = { cat = "kitchen_bath", fp = { 2.5, 2.0 }, h = 3.25, surf = { "floor" }, slots = { { "basin", "light" }, { "stand", "main" }, { "faucet", "accent" } } }
F.bathtub = { cat = "kitchen_bath", fp = { 6.0, 3.0 }, h = 2.5, surf = { "floor" }, slots = { { "tub", "light" }, { "feet", "accent" }, { "water", "soft" } } }
F.books = { cat = "props", fp = { 1.5, 1.0 }, h = 1.0, surf = { "floor" }, slots = { { "cover_a", "main" }, { "cover_b", "accent" }, { "cover_c", "soft" } } }
F.globe = { cat = "props", fp = { 1.0, 1.0 }, h = 1.5, surf = { "floor" }, slots = { { "stand", "dark" }, { "sphere", "main" } } }
F.crystal = { cat = "props", fp = { 1.0, 1.0 }, h = 1.5, surf = { "floor" }, slots = { { "rock", "dark" }, { "crystals", "glow" } } }
F.bones = { cat = "props", fp = { 1.5, 1.0 }, h = 1.0, surf = { "floor" }, slots = { { "bone", "light" } } }
F.pumpkin = { cat = "props", fp = { 1.5, 1.5 }, h = 1.5, surf = { "floor" }, slots = { { "pumpkin", "main" }, { "stem", "accent" } } }
F.gift = { cat = "props", fp = { 1.0, 1.0 }, h = 1.0, surf = { "floor" }, slots = { { "box", "main" }, { "ribbon", "accent" } } }
F.snowman = { cat = "props", fp = { 2.0, 2.0 }, h = 4.0, surf = { "floor" }, slots = { { "snow", "light" }, { "hat", "dark" }, { "scarf", "main" } } }
F.cauldron = { cat = "props", fp = { 2.0, 2.0 }, h = 2.0, surf = { "floor" }, slots = { { "pot", "dark" }, { "brew", "glow" }, { "legs", "dark" } } }
F.aquarium = { cat = "props", fp = { 3.0, 1.5 }, h = 2.5, surf = { "floor" }, slots = { { "frame", "dark" }, { "water", "soft" }, { "fish", "accent" }, { "sand", "light" } } }
F.cake_stand = { cat = "props", fp = { 1.0, 1.0 }, h = 1.5, surf = { "floor" }, slots = { { "stand", "light" }, { "cake", "main" }, { "frosting", "soft" } } }
F.surfboard = { cat = "props", fp = { 1.5, 0.5 }, h = 6.0, surf = { "floor", "wall" }, slots = { { "board", "main" }, { "stripe", "accent" } } }
F.guitar = { cat = "props", fp = { 1.5, 0.5 }, h = 4.0, surf = { "floor", "wall" }, slots = { { "body", "main" }, { "neck", "dark" } } }
F.trophy = { cat = "props", fp = { 1.0, 1.0 }, h = 1.5, surf = { "floor" }, slots = { { "cup", "accent" }, { "base", "dark" } } }
F.easel = { cat = "props", fp = { 2.0, 2.0 }, h = 5.0, surf = { "floor" }, slots = { { "frame", "dark" }, { "canvas", "light" }, { "paint", "main" } } }
F.toy_blocks = { cat = "props", fp = { 1.5, 1.5 }, h = 1.0, surf = { "floor" }, slots = { { "block_a", "main" }, { "block_b", "soft" }, { "block_c", "accent" } } }
F.record_player = { cat = "props", fp = { 1.5, 1.5 }, h = 1.0, surf = { "floor" }, slots = { { "base", "main" }, { "record", "dark" }, { "arm", "accent" } } }
F.arcade = { cat = "props", fp = { 2.5, 2.5 }, h = 6.0, surf = { "floor" }, slots = { { "cabinet", "main" }, { "screen", "glow" }, { "buttons", "accent" } } }
F.computer = { cat = "props", fp = { 2.0, 1.5 }, h = 1.5, surf = { "floor" }, slots = { { "monitor", "main" }, { "screen", "glow" }, { "keyboard", "dark" } } }
F.console = { cat = "props", fp = { 4.0, 2.0 }, h = 3.5, surf = { "floor" }, slots = { { "body", "main" }, { "panel", "glow" }, { "buttons", "accent" } } }
F.telescope = { cat = "props", fp = { 2.0, 2.0 }, h = 4.5, surf = { "floor" }, slots = { { "tripod", "dark" }, { "tube", "main" }, { "trim", "accent" } } }
F.plush = { cat = "props", fp = { 1.0, 1.0 }, h = 1.5, surf = { "floor" }, slots = { { "body", "main" }, { "belly", "light" }, { "eyes", "dark" } } }
F.ball = { cat = "props", fp = { 1.0, 1.0 }, h = 1.0, surf = { "floor" }, slots = { { "ball", "main" }, { "stripe", "light" } } }
F.dumbbell = { cat = "props", fp = { 1.5, 0.5 }, h = 0.5, surf = { "floor" }, slots = { { "bar", "dark" }, { "plates", "main" } } }
F.tombstone = { cat = "props", fp = { 2.0, 1.0 }, h = 2.5, surf = { "floor" }, slots = { { "stone", "main" }, { "moss", "accent" } } }
F.clock_tall = { cat = "props", fp = { 2.0, 1.5 }, h = 7.0, surf = { "floor" }, slots = { { "case", "main" }, { "face", "light" }, { "pendulum", "accent" } } }
F.column = { cat = "structure", fp = { 1.5, 1.5 }, h = 10.0, surf = { "floor" }, slots = { { "base", "dark" }, { "shaft", "main" }, { "capital", "dark" } } }
F.partition = { cat = "structure", fp = { 4.0, 0.5 }, h = 7.0, surf = { "floor" }, slots = { { "frame", "dark" }, { "panel", "light" } } }
F.platform = { cat = "structure", fp = { 6.0, 6.0 }, h = 0.5, surf = { "floor" }, slots = { { "deck", "main" }, { "edge", "dark" } } }
F.arch = { cat = "structure", fp = { 6.0, 1.0 }, h = 10.0, surf = { "floor" }, slots = { { "pillars", "main" }, { "keystone", "accent" } } }
F.railing = { cat = "structure", fp = { 4.0, 0.5 }, h = 3.0, surf = { "floor" }, slots = { { "posts", "dark" }, { "rail", "main" } } }
F.pipe_column = { cat = "structure", fp = { 1.5, 1.0 }, h = 10.0, surf = { "floor", "wall" }, slots = { { "pipes", "main" }, { "joints", "accent" }, { "valve", "accent" } } }
F.beam = { cat = "structure", fp = { 8.0, 1.0 }, h = 1.0, surf = { "ceiling" }, slots = { { "beam", "main" }, { "brackets", "dark" } } }
F.box = { cat = "props", fp = { 2, 2 }, h = 2, surf = { "floor" }, slots = { { "main", "main" } } }

-- wave 2 keys (docs/WAVE2.md); the 14 wave-2 keys that already existed above keep their slots
F.arcade_cabinet = { cat = "props", fp = { 2.5, 2.5 }, h = 6.5, surf = { "floor" }, slots = { { "cabinet", "main" }, { "trim", "dark" }, { "screen", "glow" }, { "buttons", "accent" } } }
F.piano = { cat = "props", fp = { 5, 2.5 }, h = 4.5, surf = { "floor" }, slots = { { "body", "main" }, { "keys", "light" }, { "sharps", "dark" }, { "trim", "accent" } } }
F.guitar_stand = { cat = "props", fp = { 1.5, 1.5 }, h = 4, surf = { "floor" }, slots = { { "stand", "dark" }, { "body", "main" }, { "neck", "accent" } } }
F.drum_kit = { cat = "props", fp = { 4.5, 3.5 }, h = 3.5, surf = { "floor" }, slots = { { "shells", "main" }, { "heads", "light" }, { "cymbals", "accent" }, { "stands", "dark" } } }
F.jukebox = { cat = "props", fp = { 2.5, 2 }, h = 5, surf = { "floor" }, slots = { { "cabinet", "main" }, { "glow", "glow" }, { "grille", "dark" }, { "trim", "accent" } } }
F.tv_retro = { cat = "props", fp = { 2.5, 2 }, h = 3, surf = { "floor" }, slots = { { "cabinet", "main" }, { "screen", "glow" }, { "knobs", "accent" }, { "legs", "dark" } } }
F.gaming_desk = { cat = "tables", fp = { 5.5, 2.5 }, h = 4.5, surf = { "floor" }, slots = { { "top", "main" }, { "frame", "dark" }, { "screen", "glow" }, { "accent", "accent" } } }
F.kitchen_island = { cat = "kitchen_bath", fp = { 6, 3 }, h = 3.25, surf = { "floor" }, slots = { { "base", "main" }, { "top", "light" }, { "handles", "accent" } } }
F.coffee_machine = { cat = "kitchen_bath", fp = { 1.5, 1 }, h = 1.75, surf = { "floor" }, slots = { { "body", "main" }, { "trim", "dark" }, { "cup", "light" }, { "accent", "accent" } } }
F.clawfoot_tub = { cat = "kitchen_bath", fp = { 5.5, 3 }, h = 3, surf = { "floor" }, slots = { { "tub", "light" }, { "shell", "main" }, { "feet", "accent" }, { "water", "soft" } } }
F.shower_glass = { cat = "kitchen_bath", fp = { 3, 3 }, h = 8, surf = { "floor" }, slots = { { "tray", "light" }, { "glass", "soft" }, { "frame", "accent" } } }
F.vanity = { cat = "kitchen_bath", fp = { 3.5, 2 }, h = 7, surf = { "floor" }, slots = { { "cabinet", "main" }, { "top", "light" }, { "mirror", "soft" }, { "trim", "accent" } } }
F.bunk_bed = { cat = "beds", fp = { 4, 7.5 }, h = 7, surf = { "floor" }, slots = { { "frame", "main" }, { "mattress", "light" }, { "blanket", "soft" }, { "pillow", "light" } } }
F.canopy_bed = { cat = "beds", fp = { 6, 7.5 }, h = 8, surf = { "floor" }, slots = { { "frame", "main" }, { "mattress", "light" }, { "blanket", "soft" }, { "pillow", "light" }, { "drape", "accent" } } }
F.crib_nook = { cat = "beds", fp = { 3.5, 5 }, h = 3.5, surf = { "floor" }, slots = { { "frame", "main" }, { "bars", "light" }, { "mattress", "soft" }, { "mobile", "accent" } } }
F.toy_chest = { cat = "storage", fp = { 3, 2 }, h = 2.25, surf = { "floor" }, slots = { { "body", "main" }, { "lid", "soft" }, { "trim", "accent" } } }
F.rocking_horse = { cat = "props", fp = { 3, 1.5 }, h = 3, surf = { "floor" }, slots = { { "body", "main" }, { "mane", "dark" }, { "rockers", "accent" }, { "saddle", "soft" } } }
F.dollhouse = { cat = "props", fp = { 3, 1.5 }, h = 3.5, surf = { "floor" }, slots = { { "walls", "light" }, { "roof", "main" }, { "trim", "accent" }, { "windows", "soft" } } }
F.sculpture_abstract = { cat = "props", fp = { 1.5, 1.5 }, h = 4, surf = { "floor" }, slots = { { "plinth", "light" }, { "form", "main" }, { "accent", "accent" } } }
F.room_divider = { cat = "structure", fp = { 5, 1 }, h = 6, surf = { "floor" }, slots = { { "frame", "main" }, { "panel", "light" }, { "trim", "accent" } } }
F.hammock = { cat = "seating", fp = { 7, 2.5 }, h = 4, surf = { "floor" }, slots = { { "stand", "dark" }, { "net", "main" }, { "pillow", "soft" } } }
F.egg_chair = { cat = "seating", fp = { 3, 3 }, h = 4.5, surf = { "floor" }, slots = { { "shell", "main" }, { "cushion", "soft" }, { "base", "dark" } } }
F.swing_chair = { cat = "seating", fp = { 3.5, 3.5 }, h = 7, surf = { "floor" }, slots = { { "stand", "dark" }, { "basket", "main" }, { "cushion", "soft" } } }
F.terrarium = { cat = "plants", fp = { 1.5, 1.5 }, h = 2, surf = { "floor" }, slots = { { "glass", "soft" }, { "plants", "main" }, { "base", "dark" } } }
F.bonsai = { cat = "plants", fp = { 1.5, 1 }, h = 1.5, surf = { "floor" }, slots = { { "pot", "accent" }, { "trunk", "dark" }, { "leaves", "main" } } }
F.cactus = { cat = "plants", fp = { 1, 1 }, h = 2.5, surf = { "floor" }, slots = { { "pot", "accent" }, { "cactus", "main" }, { "flower", "soft" } } }
F.tree_indoor = { cat = "plants", fp = { 3.5, 3.5 }, h = 8, surf = { "floor" }, slots = { { "pot", "accent" }, { "trunk", "dark" }, { "leaves", "main" } } }
F.holiday_tree = { cat = "plants", fp = { 4, 4 }, h = 9, surf = { "floor" }, slots = { { "pot", "accent" }, { "tree", "main" }, { "ornaments", "glow" }, { "star", "light" } }, light = true }
F.pumpkin_stack = { cat = "props", fp = { 2, 2 }, h = 3, surf = { "floor" }, slots = { { "pumpkin", "main" }, { "stem", "dark" }, { "leaves", "accent" } } }
F.snowman_plush = { cat = "props", fp = { 1.5, 1.5 }, h = 2.5, surf = { "floor" }, slots = { { "snow", "light" }, { "scarf", "main" }, { "hat", "dark" }, { "buttons", "accent" } } }
F.crystal_ball = { cat = "props", fp = { 1, 1 }, h = 1.5, surf = { "floor" }, slots = { { "stand", "dark" }, { "orb", "glow" }, { "trim", "accent" } } }
F.potion_shelf = { cat = "storage", fp = { 3, 1.5 }, h = 5, surf = { "floor" }, slots = { { "frame", "main" }, { "bottles", "glow" }, { "corks", "accent" } } }
F.robot_buddy = { cat = "props", fp = { 1.5, 1.5 }, h = 3, surf = { "floor" }, slots = { { "body", "main" }, { "face", "dark" }, { "eyes", "glow" }, { "accent", "accent" } } }
F.hologram_table = { cat = "tables", fp = { 3, 3 }, h = 4, surf = { "floor" }, slots = { { "base", "dark" }, { "top", "main" }, { "holo", "glow" } } }
F.server_rack = { cat = "props", fp = { 2, 2.5 }, h = 7, surf = { "floor" }, slots = { { "cabinet", "dark" }, { "panels", "main" }, { "leds", "glow" } } }
F.control_console = { cat = "props", fp = { 5, 2.5 }, h = 4, surf = { "floor" }, slots = { { "body", "main" }, { "panel", "dark" }, { "screens", "glow" }, { "buttons", "accent" } } }
F.treasure_chest = { cat = "storage", fp = { 3, 2 }, h = 2.25, surf = { "floor" }, slots = { { "body", "main" }, { "bands", "dark" }, { "lock", "accent" }, { "treasure", "glow" } } }
F.ship_wheel = { cat = "wall_decor", fp = { 3, 0.5 }, h = 3, surf = { "wall" }, slots = { { "wheel", "main" }, { "hub", "accent" } } }
F.disco_ball = { cat = "lighting", fp = { 2, 2 }, h = 3, surf = { "ceiling" }, slots = { { "ball", "light" }, { "cord", "dark" }, { "cap", "accent" } }, light = true }
F.neon_arch = { cat = "lighting", fp = { 6, 1 }, h = 8, surf = { "floor" }, slots = { { "frame", "dark" }, { "tube", "glow" } }, light = true }
F.trophy_case = { cat = "storage", fp = { 3, 1.5 }, h = 6, surf = { "floor" }, slots = { { "cabinet", "main" }, { "glass", "soft" }, { "shelves", "light" }, { "trophies", "accent" } } }
F.pinball = { cat = "props", fp = { 2.5, 5 }, h = 4.5, surf = { "floor" }, slots = { { "cabinet", "main" }, { "legs", "dark" }, { "playfield", "accent" }, { "backglass", "glow" } } }
F.bakery_display = { cat = "kitchen_bath", fp = { 5, 2.5 }, h = 4, surf = { "floor" }, slots = { { "case", "main" }, { "glass", "soft" }, { "treats", "accent" }, { "trim", "light" } } }
F.ice_cream_cart = { cat = "props", fp = { 4, 2.5 }, h = 6, surf = { "floor" }, slots = { { "cart", "main" }, { "umbrella", "soft" }, { "wheels", "dark" }, { "scoops", "accent" } } }
F.villain_chair = { cat = "seating", fp = { 3.5, 3.5 }, h = 5, surf = { "floor" }, slots = { { "shell", "main" }, { "cushion", "soft" }, { "base", "dark" }, { "trim", "accent" } } }
F.monitor_wall = { cat = "wall_decor", fp = { 6, 1 }, h = 4, surf = { "wall" }, slots = { { "frame", "dark" }, { "screens", "glow" } } }
F.fountain = { cat = "props", fp = { 4, 4 }, h = 3.5, surf = { "floor" }, slots = { { "basin", "main" }, { "water", "soft" }, { "spout", "accent" } } }
F.bird_cage = { cat = "props", fp = { 1.5, 1.5 }, h = 3.5, surf = { "floor" }, slots = { { "cage", "accent" }, { "base", "dark" }, { "bird", "main" } } }
F.pendant_cluster = { cat = "lighting", fp = { 3, 3 }, h = 3, surf = { "ceiling" }, slots = { { "canopy", "dark" }, { "cord", "dark" }, { "shade", "main" }, { "bulb", "glow" } }, light = true }
F.pouf = { cat = "seating", fp = { 1.5, 1.5 }, h = 1.25, surf = { "floor" }, slots = { { "body", "main" }, { "band", "accent" } } }
F.ottoman_round = { cat = "seating", fp = { 2.5, 2.5 }, h = 1.5, surf = { "floor" }, slots = { { "top", "soft" }, { "base", "main" }, { "legs", "dark" } } }
F.wall_shelf_floating = { cat = "wall_decor", fp = { 3, 1 }, h = 0.5, surf = { "wall" }, slots = { { "board", "main" }, { "edge", "accent" } } }
F.pegboard = { cat = "wall_decor", fp = { 4, 0.5 }, h = 3, surf = { "wall" }, slots = { { "board", "light" }, { "pegs", "dark" }, { "tools", "accent" } } }
F.coat_rack = { cat = "props", fp = { 1.5, 1.5 }, h = 6, surf = { "floor" }, slots = { { "pole", "main" }, { "hooks", "accent" }, { "base", "dark" } } }
F.umbrella_stand = { cat = "props", fp = { 1, 1 }, h = 2.5, surf = { "floor" }, slots = { { "stand", "main" }, { "umbrellas", "accent" }, { "handles", "dark" } } }
F.magazine_rack = { cat = "props", fp = { 1.5, 1 }, h = 1.5, surf = { "floor" }, slots = { { "frame", "main" }, { "magazines", "accent" } } }

-- wave 3 keys (tools/catalog/WAVE3_FAMILIES.md, slots verbatim)
F.track_light = { cat = "lighting", fp = { 6, 1 }, h = 1, surf = { "ceiling" }, slots = { { "rail", "dark" }, { "heads", "main" }, { "bulbs", "glow" } }, light = true }
F.spotlight = { cat = "lighting", fp = { 1.5, 1.5 }, h = 3, surf = { "floor" }, slots = { { "stand", "dark" }, { "can", "main" }, { "lens", "glow" } }, light = true }
F.wall_washer = { cat = "lighting", fp = { 3, 0.5 }, h = 1, surf = { "wall" }, slots = { { "housing", "dark" }, { "glow", "glow" } }, light = true }
F.fairy_curtain = { cat = "lighting", fp = { 6, 0.5 }, h = 8, surf = { "wall" }, slots = { { "wire", "dark" }, { "bulbs", "glow" } }, light = true }
F.star_projector = { cat = "lighting", fp = { 1, 1 }, h = 1, surf = { "floor", "mount" }, slots = { { "base", "main" }, { "dome", "glow" } }, light = true }
F.moon_lamp = { cat = "lighting", fp = { 1.5, 1.5 }, h = 2, surf = { "floor", "mount" }, slots = { { "stand", "dark" }, { "moon", "glow" } }, light = true }
F.mushroom_lamp = { cat = "lighting", fp = { 1, 1 }, h = 1.5, surf = { "floor", "mount" }, slots = { { "stem", "light" }, { "cap", "main" }, { "spots", "glow" } }, light = true }
F.neon_shape = { cat = "lighting", fp = { 2.5, 0.5 }, h = 2.5, surf = { "wall" }, slots = { { "backing", "dark" }, { "tube", "glow" } }, light = true }
F.pendant_dome = { cat = "lighting", fp = { 2.5, 2.5 }, h = 2.5, surf = { "ceiling" }, slots = { { "cord", "dark" }, { "shade", "main" }, { "bulb", "glow" } }, light = true }
F.lantern_hanging = { cat = "lighting", fp = { 1.5, 1.5 }, h = 2.5, surf = { "ceiling" }, slots = { { "chain", "dark" }, { "frame", "main" }, { "glass", "glow" } }, light = true }
F.desk_lamp_arm = { cat = "lighting", fp = { 1.5, 1 }, h = 2.5, surf = { "floor", "mount" }, slots = { { "base", "dark" }, { "arm", "main" }, { "bulb", "glow" } }, light = true }
F.globe_lamp = { cat = "lighting", fp = { 1.5, 1.5 }, h = 2, surf = { "floor", "mount" }, slots = { { "base", "dark" }, { "globe", "glow" } }, light = true }
F.candle_jar = { cat = "lighting", fp = { 1, 1 }, h = 0.5, surf = { "floor", "mount" }, slots = { { "jar", "light" }, { "wax", "main" }, { "flame", "glow" } }, light = true }
F.torch_stand = { cat = "lighting", fp = { 1.5, 1.5 }, h = 6, surf = { "floor" }, slots = { { "pole", "dark" }, { "bowl", "accent" }, { "flame", "glow" } }, light = true }
F.led_panel = { cat = "lighting", fp = { 4, 0.5 }, h = 3, surf = { "wall" }, slots = { { "frame", "dark" }, { "panel", "glow" } }, light = true }
F.tripod_lamp = { cat = "lighting", fp = { 2, 2 }, h = 6, surf = { "floor" }, slots = { { "legs", "dark" }, { "shade", "main" }, { "bulb", "glow" } }, light = true }
F.tiki_torch = { cat = "lighting", fp = { 1, 1 }, h = 6, surf = { "floor" }, slots = { { "pole", "main" }, { "cup", "accent" }, { "flame", "glow" } }, light = true }
F.rope_light = { cat = "lighting", fp = { 6, 0.5 }, h = 0.5, surf = { "floor", "wall" }, slots = { { "rope", "light" }, { "glow", "glow" } }, light = true }
F.lightbox_sign = { cat = "lighting", fp = { 3, 0.5 }, h = 2, surf = { "wall" }, slots = { { "frame", "dark" }, { "face", "glow" }, { "letters", "main" } }, light = true }
F.ceiling_fan = { cat = "lighting", fp = { 4, 4 }, h = 2, surf = { "ceiling" }, slots = { { "motor", "dark" }, { "blades", "main" }, { "bulb", "glow" } }, light = true }
F.jellyfish_lamp = { cat = "lighting", fp = { 1.5, 1.5 }, h = 3, surf = { "ceiling" }, slots = { { "bell", "glow" }, { "tentacles", "soft" } }, light = true }
F.fire_pit = { cat = "lighting", fp = { 4, 4 }, h = 1.5, surf = { "floor" }, slots = { { "ring", "dark" }, { "stones", "main" }, { "fire", "glow" } }, light = true }
F.garden_light = { cat = "lighting", fp = { 1, 1 }, h = 1.5, surf = { "floor" }, slots = { { "post", "dark" }, { "lamp", "glow" } }, light = true }
F.blinds_roller = { cat = "textiles", fp = { 4, 0.5 }, h = 6, surf = { "wall" }, slots = { { "roller", "dark" }, { "shade", "main" } } }
F.blinds_venetian = { cat = "textiles", fp = { 4, 0.5 }, h = 6, surf = { "wall" }, slots = { { "rail", "dark" }, { "slats", "main" } } }
F.curtain_cafe = { cat = "textiles", fp = { 4, 0.5 }, h = 4, surf = { "wall" }, slots = { { "rod", "dark" }, { "fabric", "main" } } }
F.valance = { cat = "textiles", fp = { 4, 0.5 }, h = 1.5, surf = { "wall" }, slots = { { "rod", "dark" }, { "fabric", "main" }, { "trim", "accent" } } }
F.curtain_beaded = { cat = "textiles", fp = { 3, 0.5 }, h = 7, surf = { "wall" }, slots = { { "rod", "dark" }, { "beads", "main" }, { "accent", "accent" } } }
F.drape_swag = { cat = "textiles", fp = { 5, 0.5 }, h = 7, surf = { "wall" }, slots = { { "rod", "dark" }, { "fabric", "main" }, { "tassel", "accent" } } }
F.shutters = { cat = "wall_decor", fp = { 4, 0.5 }, h = 6, surf = { "wall" }, slots = { { "frame", "main" }, { "louvres", "light" } } }
F.sill_planter = { cat = "plants", fp = { 3, 1 }, h = 1.5, surf = { "floor", "mount" }, slots = { { "box", "accent" }, { "leaves", "main" }, { "blooms", "soft" } } }
F.wall_planter = { cat = "plants", fp = { 1.5, 1 }, h = 1.5, surf = { "wall" }, slots = { { "pot", "accent" }, { "leaves", "main" } } }
F.planter_box = { cat = "plants", fp = { 4, 1.5 }, h = 2.5, surf = { "floor" }, slots = { { "box", "accent" }, { "leaves", "main" }, { "blooms", "soft" } } }
F.curio_shelf = { cat = "wall_decor", fp = { 3, 1 }, h = 3, surf = { "wall" }, slots = { { "frame", "main" }, { "back", "light" }, { "curios", "accent" } } }
F.map_wall = { cat = "wall_decor", fp = { 4, 0.5 }, h = 3, surf = { "wall" }, slots = { { "frame", "dark" }, { "map", "light" }, { "ink", "main" } } }
F.mirror_round = { cat = "wall_decor", fp = { 2.5, 0.5 }, h = 2.5, surf = { "wall" }, slots = { { "frame", "accent" }, { "glass", "light" } } }
F.mirror_arched = { cat = "wall_decor", fp = { 2.5, 0.5 }, h = 5, surf = { "wall" }, slots = { { "frame", "accent" }, { "glass", "light" } } }
F.mirror_sunburst = { cat = "wall_decor", fp = { 3, 0.5 }, h = 3, surf = { "wall" }, slots = { { "rays", "accent" }, { "glass", "light" } } }
F.plate_wall = { cat = "wall_decor", fp = { 3, 0.5 }, h = 2, surf = { "wall" }, slots = { { "plates", "light" }, { "pattern", "main" } } }
F.mask_wall = { cat = "wall_decor", fp = { 1.5, 0.5 }, h = 2, surf = { "wall" }, slots = { { "face", "main" }, { "paint", "accent" } } }
F.pennant_banner = { cat = "wall_decor", fp = { 6, 0.5 }, h = 1.5, surf = { "wall" }, slots = { { "string", "dark" }, { "flags", "main" }, { "flags_alt", "accent" } } }
F.clock_cuckoo = { cat = "wall_decor", fp = { 1.5, 1 }, h = 2.5, surf = { "wall" }, slots = { { "house", "main" }, { "face", "light" }, { "roof", "dark" } } }
F.wall_hooks = { cat = "wall_decor", fp = { 3, 0.5 }, h = 1, surf = { "wall" }, slots = { { "board", "main" }, { "hooks", "accent" } } }
F.gallery_grid = { cat = "wall_decor", fp = { 4, 0.5 }, h = 3, surf = { "wall" }, slots = { { "frames", "accent" }, { "prints", "main" }, { "mats", "light" } } }
F.wall_sword = { cat = "wall_decor", fp = { 3, 0.5 }, h = 3, surf = { "wall" }, slots = { { "blade", "light" }, { "hilt", "accent" }, { "plaque", "dark" } } }
F.shield_crest = { cat = "wall_decor", fp = { 2, 0.5 }, h = 2.5, surf = { "wall" }, slots = { { "shield", "main" }, { "crest", "accent" } } }
F.corkboard = { cat = "wall_decor", fp = { 3, 0.5 }, h = 2, surf = { "wall" }, slots = { { "frame", "dark" }, { "cork", "soft" }, { "notes", "accent" } } }
F.chalkboard = { cat = "wall_decor", fp = { 4, 0.5 }, h = 3, surf = { "wall" }, slots = { { "frame", "main" }, { "board", "dark" } } }
F.record_display = { cat = "wall_decor", fp = { 3, 0.5 }, h = 3, surf = { "wall" }, slots = { { "records", "dark" }, { "labels", "accent" } } }
F.macrame_hanger = { cat = "wall_decor", fp = { 2, 0.5 }, h = 4, surf = { "wall" }, slots = { { "cord", "light" }, { "beads", "accent" } } }
F.porthole_mirror = { cat = "wall_decor", fp = { 2, 0.5 }, h = 2, surf = { "wall" }, slots = { { "rim", "accent" }, { "glass", "soft" } } }
F.skateboard_wall = { cat = "wall_decor", fp = { 3, 0.5 }, h = 1, surf = { "wall" }, slots = { { "deck", "main" }, { "wheels", "accent" } } }
F.stocking_set = { cat = "wall_decor", fp = { 4, 0.5 }, h = 2, surf = { "wall" }, slots = { { "hooks", "dark" }, { "stockings", "main" }, { "cuffs", "light" } } }
F.wreath = { cat = "wall_decor", fp = { 2, 0.5 }, h = 2, surf = { "wall" }, slots = { { "ring", "main" }, { "bow", "accent" } } }
F.clock_digital = { cat = "props", fp = { 1.5, 1 }, h = 0.75, surf = { "floor", "mount" }, slots = { { "case", "main" }, { "digits", "glow" } } }
F.board_games = { cat = "props", fp = { 2, 1.5 }, h = 0.75, surf = { "floor", "mount" }, slots = { { "box_a", "main" }, { "box_b", "accent" }, { "box_c", "soft" } } }
F.chess_set = { cat = "props", fp = { 1.5, 1.5 }, h = 0.75, surf = { "floor", "mount" }, slots = { { "board", "light" }, { "pieces", "dark" } } }
F.harp = { cat = "props", fp = { 2, 1.5 }, h = 5, surf = { "floor" }, slots = { { "frame", "main" }, { "strings", "light" } } }
F.keyboard_synth = { cat = "props", fp = { 4, 1.5 }, h = 3, surf = { "floor" }, slots = { { "stand", "dark" }, { "body", "main" }, { "keys", "light" } } }
F.microphone_stand = { cat = "props", fp = { 1, 1 }, h = 5, surf = { "floor" }, slots = { { "stand", "dark" }, { "mic", "accent" } } }
F.toy_train_set = { cat = "props", fp = { 4, 3 }, h = 1, surf = { "floor" }, slots = { { "track", "dark" }, { "train", "main" }, { "cars", "accent" } } }
F.teddy_giant = { cat = "props", fp = { 2.5, 2 }, h = 4, surf = { "floor" }, slots = { { "body", "main" }, { "belly", "light" }, { "bow", "accent" } } }
F.play_tent = { cat = "props", fp = { 4, 4 }, h = 5, surf = { "floor" }, slots = { { "frame", "dark" }, { "canvas", "main" }, { "flag", "accent" } } }
F.ball_pit = { cat = "props", fp = { 4, 4 }, h = 1.5, surf = { "floor" }, slots = { { "tub", "main" }, { "balls", "accent" } } }
F.laptop = { cat = "props", fp = { 1.5, 1 }, h = 1, surf = { "floor", "mount" }, slots = { { "base", "dark" }, { "screen", "glow" }, { "lid", "main" } } }
F.game_console = { cat = "props", fp = { 1.5, 1 }, h = 0.5, surf = { "floor", "mount" }, slots = { { "console", "main" }, { "controller", "accent" }, { "light", "glow" } } }
F.speaker_tower = { cat = "props", fp = { 1.5, 1.5 }, h = 4, surf = { "floor" }, slots = { { "cabinet", "dark" }, { "cones", "main" }, { "grille", "accent" } } }
F.food_platter = { cat = "props", fp = { 1.5, 1 }, h = 0.75, surf = { "floor", "mount" }, slots = { { "plate", "light" }, { "food", "main" }, { "garnish", "accent" } } }
F.fruit_bowl = { cat = "props", fp = { 1, 1 }, h = 0.75, surf = { "floor", "mount" }, slots = { { "bowl", "main" }, { "fruit", "accent" } } }
F.tea_set = { cat = "props", fp = { 1.5, 1 }, h = 0.75, surf = { "floor", "mount" }, slots = { { "tray", "main" }, { "pot", "light" }, { "cups", "accent" } } }
F.rubber_ducks = { cat = "props", fp = { 1, 1 }, h = 0.5, surf = { "floor", "mount" }, slots = { { "ducks", "main" }, { "beaks", "accent" } } }
F.sports_rack = { cat = "props", fp = { 3, 1.5 }, h = 4, surf = { "floor" }, slots = { { "rack", "dark" }, { "balls", "main" }, { "bats", "accent" } } }
F.treadmill = { cat = "props", fp = { 2.5, 5 }, h = 4, surf = { "floor" }, slots = { { "deck", "dark" }, { "frame", "main" }, { "screen", "glow" } } }
F.sewing_machine = { cat = "props", fp = { 1.5, 1 }, h = 1, surf = { "floor", "mount" }, slots = { { "body", "main" }, { "wheel", "accent" } } }
F.craft_cart = { cat = "props", fp = { 2, 1.5 }, h = 3, surf = { "floor" }, slots = { { "cart", "main" }, { "bins", "accent" }, { "wheels", "dark" } } }
F.pottery_wheel = { cat = "props", fp = { 2, 2 }, h = 2.5, surf = { "floor" }, slots = { { "base", "dark" }, { "wheel", "light" }, { "clay", "main" } } }
F.model_rocket = { cat = "props", fp = { 1, 1 }, h = 3, surf = { "floor", "mount" }, slots = { { "body", "light" }, { "fins", "main" }, { "nose", "accent" } } }
F.snow_globe = { cat = "props", fp = { 1, 1 }, h = 1, surf = { "floor", "mount" }, slots = { { "base", "main" }, { "globe", "soft" }, { "scene", "accent" } } }
F.scarecrow = { cat = "props", fp = { 2, 1 }, h = 6, surf = { "floor" }, slots = { { "body", "main" }, { "hat", "dark" }, { "straw", "accent" } } }
F.egg_basket = { cat = "props", fp = { 1.5, 1.5 }, h = 1, surf = { "floor", "mount" }, slots = { { "basket", "main" }, { "eggs", "accent" } } }
F.pet_bed = { cat = "props", fp = { 3, 2.5 }, h = 1, surf = { "floor" }, slots = { { "base", "main" }, { "cushion", "soft" } } }
F.fish_bowl = { cat = "props", fp = { 1, 1 }, h = 1.5, surf = { "floor", "mount" }, slots = { { "bowl", "soft" }, { "fish", "accent" }, { "gravel", "light" } } }
F.cat_tower = { cat = "props", fp = { 2.5, 2.5 }, h = 6, surf = { "floor" }, slots = { { "posts", "light" }, { "platforms", "main" }, { "toy", "accent" } } }
F.dog_house = { cat = "props", fp = { 3, 3 }, h = 3.5, surf = { "floor" }, slots = { { "walls", "main" }, { "roof", "accent" }, { "door", "dark" } } }
F.hamster_habitat = { cat = "props", fp = { 2.5, 1.5 }, h = 2, surf = { "floor" }, slots = { { "base", "main" }, { "cage", "light" }, { "tubes", "accent" } } }
F.pet_bowl = { cat = "props", fp = { 1, 1 }, h = 0.5, surf = { "floor" }, slots = { { "bowl", "main" }, { "food", "accent" } } }
F.patio_umbrella = { cat = "props", fp = { 5, 5 }, h = 8, surf = { "floor" }, slots = { { "pole", "dark" }, { "canopy", "main" }, { "fringe", "accent" } } }
F.garden_gnome = { cat = "props", fp = { 1, 1 }, h = 2, surf = { "floor" }, slots = { { "body", "main" }, { "hat", "accent" }, { "beard", "light" } } }
F.bird_bath = { cat = "props", fp = { 2, 2 }, h = 3, surf = { "floor" }, slots = { { "bowl", "main" }, { "pedestal", "light" } } }
F.wind_chimes = { cat = "props", fp = { 1, 1 }, h = 2.5, surf = { "ceiling" }, slots = { { "top", "dark" }, { "tubes", "light" } } }
F.pot_rack = { cat = "kitchen_bath", fp = { 4, 1.5 }, h = 2, surf = { "ceiling" }, slots = { { "rack", "dark" }, { "pots", "main" } } }
F.spice_rack = { cat = "kitchen_bath", fp = { 2, 0.5 }, h = 2, surf = { "wall" }, slots = { { "shelf", "main" }, { "jars", "accent" } } }
F.dish_rack = { cat = "kitchen_bath", fp = { 1.5, 1 }, h = 1, surf = { "floor", "mount" }, slots = { { "rack", "dark" }, { "dishes", "light" } } }
F.towel_rack = { cat = "kitchen_bath", fp = { 2, 0.5 }, h = 3, surf = { "wall" }, slots = { { "rail", "dark" }, { "towels", "main" } } }
F.laundry_basket = { cat = "kitchen_bath", fp = { 1.5, 1.5 }, h = 2, surf = { "floor" }, slots = { { "basket", "main" }, { "laundry", "soft" } } }
F.bbq_grill = { cat = "kitchen_bath", fp = { 3, 2 }, h = 3.5, surf = { "floor" }, slots = { { "body", "dark" }, { "lid", "main" }, { "handles", "accent" } } }
F.hot_tub = { cat = "kitchen_bath", fp = { 6, 6 }, h = 3, surf = { "floor" }, slots = { { "shell", "main" }, { "water", "soft" }, { "trim", "accent" } } }
F.stairs = { cat = "structure", fp = { 3, 6 }, h = 5, surf = { "floor" }, slots = { { "treads", "main" }, { "stringers", "dark" }, { "rail", "accent" } } }
F.half_wall = { cat = "structure", fp = { 4, 0.5 }, h = 3.5, surf = { "floor" }, slots = { { "wall", "main" }, { "cap", "light" } } }
F.balustrade = { cat = "structure", fp = { 4, 1 }, h = 3.5, surf = { "floor" }, slots = { { "rail", "main" }, { "balusters", "light" } } }
F.pillar_round = { cat = "structure", fp = { 1.5, 1.5 }, h = 10, surf = { "floor" }, slots = { { "base", "dark" }, { "shaft", "main" }, { "capital", "accent" } } }
F.arch_round = { cat = "structure", fp = { 6, 1 }, h = 9, surf = { "floor" }, slots = { { "frame", "main" }, { "trim", "accent" } } }
F.pergola = { cat = "structure", fp = { 8, 8 }, h = 9, surf = { "floor" }, slots = { { "posts", "main" }, { "slats", "dark" }, { "vines", "accent" } } }
F.step_platform = { cat = "structure", fp = { 4, 4 }, h = 1.5, surf = { "floor" }, slots = { { "deck", "main" }, { "edge", "dark" } } }
F.fence_picket = { cat = "structure", fp = { 4, 0.5 }, h = 3, surf = { "floor" }, slots = { { "pickets", "light" }, { "rails", "main" } } }
F.trellis = { cat = "structure", fp = { 4, 1 }, h = 8, surf = { "floor", "wall" }, slots = { { "frame", "light" }, { "vines", "main" } } }
F.bookshelf_builtin = { cat = "storage", fp = { 6, 1.5 }, h = 9, surf = { "floor" }, slots = { { "frame", "main" }, { "shelves", "light" }, { "books", "accent" } } }
F.cubby_shelf = { cat = "storage", fp = { 4, 1.5 }, h = 3, surf = { "floor" }, slots = { { "frame", "main" }, { "bins", "accent" } } }
F.locker = { cat = "storage", fp = { 2, 2 }, h = 7, surf = { "floor" }, slots = { { "body", "main" }, { "vents", "dark" } } }
F.window_seat = { cat = "seating", fp = { 5, 2 }, h = 2, surf = { "floor" }, slots = { { "base", "main" }, { "cushion", "soft" }, { "pillows", "accent" } } }
F.lounge_chair = { cat = "seating", fp = { 2.5, 6 }, h = 2, surf = { "floor" }, slots = { { "frame", "main" }, { "cushion", "soft" } } }
F.deck_chair = { cat = "seating", fp = { 2.5, 3 }, h = 3, surf = { "floor" }, slots = { { "frame", "main" }, { "slats", "light" } } }
F.daybed = { cat = "beds", fp = { 6, 3 }, h = 2.5, surf = { "floor" }, slots = { { "frame", "main" }, { "mattress", "light" }, { "bolsters", "soft" } } }
F.loft_bed = { cat = "beds", fp = { 4, 7.5 }, h = 8, surf = { "floor" }, slots = { { "frame", "main" }, { "mattress", "light" }, { "blanket", "soft" }, { "desk", "accent" } } }
F.console_table = { cat = "tables", fp = { 4, 1.5 }, h = 2.75, surf = { "floor" }, slots = { { "top", "main" }, { "legs", "dark" } } }
F.nesting_tables = { cat = "tables", fp = { 2.5, 2 }, h = 2, surf = { "floor" }, slots = { { "tops", "main" }, { "legs", "dark" } } }
F.bar_cart = { cat = "tables", fp = { 2.5, 1.5 }, h = 3, surf = { "floor" }, slots = { { "frame", "accent" }, { "trays", "main" }, { "bottles", "light" } } }
F.picnic_table = { cat = "tables", fp = { 5, 5 }, h = 2.5, surf = { "floor" }, slots = { { "top", "main" }, { "benches", "dark" } } }
F.rug_shape = { cat = "rugs", fp = { 5, 4 }, h = 0.1, surf = { "floor" }, slots = { { "field", "main" }, { "border", "accent" } } }
F.rug_oval = { cat = "rugs", fp = { 6, 4 }, h = 0.1, surf = { "floor" }, slots = { { "field", "main" }, { "pattern", "accent" }, { "border", "light" } } }

-- reference palette for previews and tests (the "cozy" flavor)
local ROLE_HEX: { [string]: string } = {
	main = "#C98B5A",
	soft = "#E9D3B4",
	accent = "#B5523B",
	dark = "#5A3B28",
	light = "#F3E6C8",
	glow = "#FFB25A",
}
-- stylua: ignore end

-- slot-name colour hints so reference previews read naturally (leaves green, water blue)
local SLOT_HINT: { [string]: string } = {
	leaves = "#6FA35A",
	plants = "#6FA35A",
	cactus = "#5E9B4A",
	tree = "#4E8F44",
	moss = "#6E8B4E",
	water = "#7FC8E8",
	glass = "#BFE3F0",
	snow = "#F7F7F2",
	screen = "#7FE6FF",
	screens = "#7FE6FF",
	holo = "#7FE6FF",
	keys = "#FAF6EE",
	sharps = "#2A2A2A",
	pumpkin = "#E8742A",
}

local M = {}
M.families = F
M.ROLE_HEX = ROLE_HEX

-- the procedural family keys introduced by docs/WAVE2.md
M.WAVE2 = {
	"fireplace",
	"aquarium",
	"arcade_cabinet",
	"piano",
	"guitar_stand",
	"drum_kit",
	"record_player",
	"jukebox",
	"tv_retro",
	"gaming_desk",
	"fridge",
	"stove",
	"kitchen_island",
	"coffee_machine",
	"clawfoot_tub",
	"shower_glass",
	"vanity",
	"bunk_bed",
	"canopy_bed",
	"crib_nook",
	"toy_chest",
	"rocking_horse",
	"dollhouse",
	"telescope",
	"sculpture_abstract",
	"room_divider",
	"bean_bag",
	"hammock",
	"egg_chair",
	"swing_chair",
	"terrarium",
	"hanging_plant",
	"bonsai",
	"cactus",
	"tree_indoor",
	"holiday_tree",
	"pumpkin_stack",
	"snowman_plush",
	"cauldron",
	"crystal_ball",
	"potion_shelf",
	"robot_buddy",
	"hologram_table",
	"server_rack",
	"control_console",
	"treasure_chest",
	"ship_wheel",
	"surfboard",
	"lava_lamp",
	"disco_ball",
	"neon_arch",
	"trophy_case",
	"pinball",
	"bakery_display",
	"cake_stand",
	"ice_cream_cart",
	"villain_chair",
	"monitor_wall",
	"fountain",
	"bird_cage",
	"chandelier",
	"pendant_cluster",
	"floor_cushion",
	"pouf",
	"ottoman_round",
	"wall_shelf_floating",
	"pegboard",
	"coat_rack",
	"umbrella_stand",
	"magazine_rack",
}

-- the procedural family keys introduced by tools/catalog/WAVE3_FAMILIES.md
M.WAVE3 = {
	"track_light",
	"spotlight",
	"wall_washer",
	"fairy_curtain",
	"star_projector",
	"moon_lamp",
	"mushroom_lamp",
	"neon_shape",
	"pendant_dome",
	"lantern_hanging",
	"desk_lamp_arm",
	"globe_lamp",
	"candle_jar",
	"torch_stand",
	"led_panel",
	"tripod_lamp",
	"tiki_torch",
	"rope_light",
	"lightbox_sign",
	"ceiling_fan",
	"jellyfish_lamp",
	"fire_pit",
	"garden_light",
	"blinds_roller",
	"blinds_venetian",
	"curtain_cafe",
	"valance",
	"curtain_beaded",
	"drape_swag",
	"shutters",
	"sill_planter",
	"wall_planter",
	"planter_box",
	"curio_shelf",
	"map_wall",
	"mirror_round",
	"mirror_arched",
	"mirror_sunburst",
	"plate_wall",
	"mask_wall",
	"pennant_banner",
	"clock_cuckoo",
	"wall_hooks",
	"gallery_grid",
	"wall_sword",
	"shield_crest",
	"corkboard",
	"chalkboard",
	"record_display",
	"macrame_hanger",
	"porthole_mirror",
	"skateboard_wall",
	"stocking_set",
	"wreath",
	"clock_digital",
	"board_games",
	"chess_set",
	"harp",
	"keyboard_synth",
	"microphone_stand",
	"toy_train_set",
	"teddy_giant",
	"play_tent",
	"ball_pit",
	"laptop",
	"game_console",
	"speaker_tower",
	"food_platter",
	"fruit_bowl",
	"tea_set",
	"rubber_ducks",
	"sports_rack",
	"treadmill",
	"sewing_machine",
	"craft_cart",
	"pottery_wheel",
	"model_rocket",
	"snow_globe",
	"scarecrow",
	"egg_basket",
	"pet_bed",
	"fish_bowl",
	"cat_tower",
	"dog_house",
	"hamster_habitat",
	"pet_bowl",
	"patio_umbrella",
	"garden_gnome",
	"bird_bath",
	"wind_chimes",
	"pot_rack",
	"spice_rack",
	"dish_rack",
	"towel_rack",
	"laundry_basket",
	"bbq_grill",
	"hot_tub",
	"stairs",
	"half_wall",
	"balustrade",
	"pillar_round",
	"arch_round",
	"pergola",
	"step_platform",
	"fence_picket",
	"trellis",
	"bookshelf_builtin",
	"cubby_shelf",
	"locker",
	"window_seat",
	"lounge_chair",
	"deck_chair",
	"daybed",
	"loft_bed",
	"console_table",
	"nesting_tables",
	"bar_cart",
	"picnic_table",
	"rug_shape",
	"rug_oval",
}

-- ------------------------------------------------------------------ wave 4: material roles

-- Slot name -> material role. A role is a MaterialKey (wood, fabric, metal,
-- glass, stone, tile, marble, leather, plastic, plaster, brick, neon) or a
-- texture-only refinement listed in data/materials.json "roles" (carpet,
-- grass, rubber, cardboard, concrete, sand, pebble, granite, slate, planks,
-- velvet, knit, foil, diamondplate, clay_tiles, shingles), which maps to a
-- built-in textured Enum.Material and a base MaterialKey.
local SLOT_ROLE: { [string]: string } = {
	-- textiles
	cushion = "fabric",
	cushions = "fabric",
	seat = "fabric",
	mattress = "fabric",
	blanket = "knit",
	pillow = "fabric",
	pillows = "fabric",
	bolsters = "fabric",
	fabric = "fabric",
	bag = "fabric",
	patch = "fabric",
	net = "fabric",
	drape = "velvet",
	towels = "knit",
	laundry = "fabric",
	scarf = "knit",
	cuffs = "knit",
	stockings = "knit",
	tuft = "fabric",
	canvas = "fabric",
	shade = "fabric",
	flags = "fabric",
	flags_alt = "fabric",
	louvres = "wood",
	saddle = "leather",
	tassel = "fabric",
	beads = "plastic",
	cord = "fabric",
	rope = "fabric",
	tentacles = "fabric",
	mane = "knit",
	belly = "fabric",
	hat = "fabric",
	straw = "fabric",
	umbrella = "fabric",
	fringe = "fabric", -- rugs
	field = "carpet",
	border = "carpet",
	pattern = "carpet",
	-- wood
	frame = "wood",
	legs = "wood",
	top = "wood",
	tops = "wood",
	body = "wood",
	drawers = "wood",
	drawer = "wood",
	doors = "wood",
	shelves = "wood",
	shelf = "wood",
	board = "wood",
	brackets = "wood",
	rack = "wood",
	posts = "wood",
	slats = "wood",
	treads = "planks",
	stringers = "wood",
	deck = "planks",
	case = "wood",
	lid = "wood",
	rockers = "wood",
	pickets = "wood",
	rails = "wood",
	box = "wood",
	cabinet = "wood",
	base = "wood",
	plinth = "marble",
	pedestal = "wood",
	wheel = "wood",
	keys = "plastic",
	sharps = "plastic",
	beam = "wood",
	pillars = "stone",
	keystone = "stone",
	shaft = "marble",
	capital = "marble",
	walls = "wood",
	roof = "shingles",
	door = "wood",
	dishes = "tile",
	cart = "wood",
	bins = "plastic",
	crate = "wood",
	trays = "wood",
	benches = "wood",
	balusters = "wood",
	trunk = "wood",
	stems = "wood",
	stand = "wood",
	tripod = "metal",
	easel = "wood",
	-- metal
	handles = "metal",
	handle = "metal",
	knobs = "metal",
	pole = "metal",
	faucet = "metal",
	bar = "metal",
	chain = "metal",
	hooks = "metal",
	rail = "metal",
	rod = "metal",
	wire = "metal",
	housing = "metal",
	plate = "metal",
	arm = "metal",
	canopy = "metal",
	motor = "metal",
	hub = "metal",
	rim = "metal",
	trim = "metal",
	bands = "metal",
	lock = "metal",
	stringer = "metal",
	grille = "metal",
	cymbals = "foil",
	stands = "metal",
	pipes = "metal",
	joints = "metal",
	valve = "metal",
	blades = "wood",
	spout = "metal",
	hilt = "metal",
	blade = "metal",
	plates = "metal",
	monitor = "plastic",
	keyboard = "plastic",
	console = "plastic",
	controller = "plastic",
	-- stone & ceramics
	stone = "stone",
	stones = "stone",
	rock = "stone",
	basin = "stone",
	tub = "tile",
	shell = "plastic",
	pot = "plaster",
	pots = "metal",
	vase = "tile",
	bowl = "tile",
	jar = "glass",
	jars = "glass",
	tray = "wood",
	plates_wall = "tile",
	cup = "tile",
	cups = "tile",
	ring = "stone",
	bones = "plaster",
	-- glass & water
	glass = "glass",
	water = "glass",
	globe = "glass",
	lens = "glass",
	screen = "glass",
	screens = "glass",
	-- nature
	leaves = "grass",
	tree = "grass",
	plants = "grass",
	vines = "grass",
	moss = "grass",
	cactus = "grass",
	sand = "sand",
	gravel = "pebble",
	soil = "pebble",
	coral = "plaster",
	branches = "plaster",
	-- misc
	books = "cardboard",
	cover_a = "cardboard",
	cover_b = "cardboard",
	cover_c = "cardboard",
	map = "cardboard",
	paper = "cardboard",
	print = "cardboard",
	poster = "cardboard",
	cork = "cardboard",
	notes = "cardboard",
	records = "plastic",
	wheels = "rubber",
	treadmill = "rubber",
}

-- per-family overrides where a slot name means something else
local FAMILY_ROLE: { [string]: { [string]: string } } = {
	plate_wall = { plates = "tile" },
	dumbbell = { plates = "metal" },
	chalkboard = { board = "slate" },
	pegboard = { board = "wood" },
	fountain = { basin = "stone" },
	column = { base = "marble" },
	pillar_round = { base = "marble" },
	hot_tub = { shell = "wood" },
	clawfoot_tub = { shell = "metal" },
	fire_pit = { ring = "metal", stones = "stone" },
	snowman = { snow = "plaster" },
	pumpkin = { pumpkin = "plastic" },
	bathtub = { tub = "tile" },
	sink = { basin = "tile" },
	coffee_machine = { body = "metal" },
	fridge = { body = "metal" },
	stove = { body = "metal" },
	server_rack = { cabinet = "metal" },
	locker = { body = "metal" },
	arcade = { cabinet = "wood" },
	treadmill = { deck = "rubber" },
	bench = { seat = "wood" },
	stool = { seat = "wood" },
	bench_beach = { seat = "wood" },
}

function M.materialRole(key: string, slot: string): string
	local fam = FAMILY_ROLE[key]
	if fam and fam[slot] then
		return fam[slot]
	end
	return SLOT_ROLE[slot] or "plastic"
end

-- Part budget class (docs/WAVE4.md): hero / standard / small
local HERO = {
	sofa_box = true,
	armchair = true,
	throne = true,
	bed = true,
	bunk_bed = true,
	canopy_bed = true,
	loft_bed = true,
	daybed = true,
	wardrobe = true,
	bookshelf = true,
	bookshelf_builtin = true,
	dresser = true,
	desk = true,
	gaming_desk = true,
	table = true,
	kitchen_island = true,
	counter = true,
	fireplace = true,
	piano = true,
	arcade_cabinet = true,
	arcade = true,
	jukebox = true,
	egg_chair = true,
	villain_chair = true,
	swing_chair = true,
	hammock = true,
	crib_nook = true,
	clawfoot_tub = true,
	bathtub = true,
	vanity = true,
	bakery_display = true,
	potion_shelf = true,
	trophy_case = true,
	pinball = true,
	ice_cream_cart = true,
	stairs = true,
	pergola = true,
	hot_tub = true,
	canopy = true,
	control_console = true,
	console = true,
	drum_kit = true,
	cat_tower = true,
	picnic_table = true,
	window_seat = true,
	tree_indoor = true,
	holiday_tree = true,
	fridge = true,
	stove = true,
	curtain_beaded = true,
	fairy_curtain = true,
	aquarium = true,
	partition = true,
	room_divider = true,
}

function M.budgetClass(key: string, w: number, d: number, h: number): string
	if HERO[key] then
		return "hero"
	end
	if math.max(w, d) <= 2 and h <= 2.5 then
		return "small"
	end
	return "standard"
end

function M.get(key: string): Family?
	return F[key]
end

-- A synthetic ItemDef for `key` at footprint {w, d} and height h (defaults:
-- the reference size), coloured with the reference palette.
function M.sampleDef(key: string, w: number?, d: number?, h: number?): any
	local fam = F[key]
	assert(fam, "no family " .. key)
	local slots, colors = {}, {}
	for _, s in fam.slots do
		table.insert(slots, s[1])
		colors[s[1]] = SLOT_HINT[s[1]] or ROLE_HEX[s[2]] or "#D8D8D8"
	end
	return {
		id = "sample_" .. key,
		name = key,
		family = key,
		category = fam.cat,
		footprint = { w or fam.fp[1], d or fam.fp[2] },
		height = h or fam.h,
		surfaces = fam.surf,
		colorSlots = slots,
		defaultColors = colors,
		materialOptions = {},
		mountPoints = {},
		tags = {},
		themeTags = {},
		light = if fam.light
			then { kind = "point", brightness = 1, range = 12, defaultColor = "#FFD9A0" }
			else nil,
		asset = { status = "procedural", fallback = key },
	}
end

return M
