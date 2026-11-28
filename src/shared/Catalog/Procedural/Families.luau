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
