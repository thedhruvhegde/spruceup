#!/usr/bin/env python3
"""Spruce Up theme writer (Content agent, wave 2).

Deterministic: running it twice produces byte-identical data/themes/*.json.

    python3 tools/catalog/themes_gen.py           # write data/themes/
    python3 tools/catalog/themes_gen.py --check   # exit 1 if data/themes/ is out of date

NEW            the wave-2 themes, written in full from the table below.
OLD_TWISTS     twist-card ids (data/twists.json) added to the 40 hand-authored
               wave-1 themes, which are otherwise left as they are.
OLD_RECURRING  yearly `availability.recurring` windows that replace the wave-1
               seasonal themes' one-off dates.

Tags must come from tools/catalog/TAGS.md. After editing, run the theme linter
(`lune run tools/theme-linter/lint`) and the scoring simulator.
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
THEMES = ROOT / "data" / "themes"
TEMPLATES = ROOT / "data" / "templates"


def T(id, title, blurb, family, req, bonus, off, hues, sat, bright, warm, diff, template, twists, recurring=None):
    return dict(id=id, title=title, blurb=blurb, family=family, req=req, bonus=bonus, off=off, hues=hues, sat=sat,
                bright=bright, warm=warm, diff=diff, template=template, twists=twists, recurring=recurring)


NEW = [
    # ---- fantasy
    T("fairy_mushroom_grove", "A Fairy Mushroom Grove", "Toadstool chairs, firefly lights and tiny doors.", "fantasy",
      {"fantasy": 1.0, "forest": 0.7, "cute": 0.5}, {"plants": 0.4, "glow": 0.3}, {"industrial": -0.5, "office": -0.4},
      [[100, 160], [300, 345]], [0.2, 0.6], [0.4, 0.75], [0.45, 0.8], 2, "treehouse", ["three_plants", "sparkle_glow"]),
    T("knights_great_hall", "A Knight's Great Hall", "Banners, a long feast table and a roaring hearth.", "fantasy",
      {"medieval": 1.0, "stone": 0.7, "wood": 0.5}, {"candlelight": 0.4, "fire": 0.3}, {"neon": -0.5, "modern": -0.4},
      [[20, 50], [340, 360]], [0.15, 0.6], [0.3, 0.6], [0.55, 0.9], 3, "castle_hall", ["fireside", "seat_for_four"]),
    T("crystal_cavern", "A Crystal Cavern Hideout", "Glowing geodes and a seer's crystal ball.", "fantasy",
      {"crystal": 1.0, "arcane": 0.7, "glow": 0.5}, {"stone": 0.3, "fantasy": 0.3}, {"kitchen": -0.4, "sports": -0.4},
      [[200, 290]], [0.3, 0.75], [0.15, 0.5], [0.2, 0.55], 3, "round_tower", ["purple_reign", "sparkle_glow"]),
    T("sky_castle_library", "A Sky Castle Library", "A tower of spellbooks above the clouds.", "fantasy",
      {"books": 1.0, "fantasy": 0.7, "arcane": 0.5}, {"study": 0.4, "candlelight": 0.3}, {"beach": -0.5, "sports": -0.4},
      [[220, 280], [30, 50]], [0.2, 0.6], [0.3, 0.65], [0.4, 0.8], 2, "library_tower", ["bookworm", "shelf_life"]),
    # ---- scifi
    T("starship_cabin", "A Starship Crew Cabin", "Bunks, a porthole view and a helpful droid.", "scifi",
      {"scifi": 1.0, "space": 0.7, "tech": 0.5}, {"robots": 0.3, "sleep": 0.3}, {"rustic": -0.5, "floral": -0.4},
      [[190, 240]], [0.2, 0.7], [0.4, 0.75], [0.15, 0.45], 2, "spaceship_cabin", ["something_blue", "screen_time"]),
    T("moon_base_canteen", "A Moon Base Canteen", "Space snacks, a galley and Earth in the window.", "scifi",
      {"space": 1.0, "kitchen": 0.7, "scifi": 0.5}, {"tech": 0.3, "coffee": 0.3}, {"rustic": -0.4, "gothic": -0.4},
      [[200, 250], [30, 50]], [0.2, 0.7], [0.5, 0.85], [0.2, 0.5], 3, "split_level", ["kitchen_crew", "seat_for_four"]),
    T("hacker_server_room", "A Hacker's Server Room", "Blinking racks, monitor walls and neon cables.", "scifi",
      {"tech": 1.0, "neon": 0.7, "scifi": 0.5}, {"gaming": 0.3, "glow": 0.3}, {"floral": -0.5, "rustic": -0.4},
      [[170, 210], [280, 320]], [0.4, 0.85], [0.15, 0.45], [0.1, 0.4], 3, "basement_den", ["screen_time", "teal_dream"]),
    T("robot_workshop", "A Friendly Robot Workshop", "Pegboards, spare parts and a very helpful robot pal.", "scifi",
      {"robots": 1.0, "tech": 0.7, "industrial": 0.4}, {"metal": 0.3, "toys": 0.3}, {"velvet": -0.4, "floral": -0.4},
      [[190, 220], [25, 45]], [0.15, 0.7], [0.45, 0.8], [0.25, 0.6], 2, "studio_apartment", ["orange_crush", "tiny_things"]),
    # ---- cozy
    T("window_seat_nook", "A Window-Seat Nook", "Cushions, a blanket and the rain outside.", "cozy",
      {"cozy": 1.0, "soft": 0.7, "books": 0.5}, {"warm": 0.3, "plush": 0.3}, {"industrial": -0.5, "neon": -0.4},
      [[20, 45]], [0.2, 0.6], [0.35, 0.65], [0.6, 0.95], 1, "cozy_nook", ["pillow_party", "cozy_reading"]),
    T("corner_coffee_shop", "A Corner Coffee Shop", "Espresso, pastries and mismatched chairs.", "cozy",
      {"coffee": 1.0, "cozy": 0.7, "pastry": 0.4}, {"books": 0.3, "plants": 0.3}, {"spooky": -0.5, "villain": -0.4},
      [[15, 40], [140, 170]], [0.2, 0.6], [0.45, 0.75], [0.6, 0.95], 2, "l_shape", ["seat_for_four", "bake_sale"]),
    T("knitting_attic", "Grandpa's Knitting Attic", "Yarn baskets, quilts and a rocking chair.", "cozy",
      {"soft": 1.0, "vintage": 0.7, "cozy": 0.5}, {"rustic": 0.3, "warm": 0.3}, {"neon": -0.5, "scifi": -0.4},
      [[10, 45], [340, 360]], [0.2, 0.6], [0.35, 0.65], [0.6, 0.95], 2, "attic_slanted", ["textile_touch", "soft_touch"]),
    T("hygge_studio", "A Hygge Studio Flat", "Candles, sheepskin and calm wood.", "cozy",
      {"cozy": 1.0, "candlelight": 0.6, "minimal": 0.5}, {"wood": 0.3, "soft": 0.3}, {"neon": -0.5, "colorful": -0.4},
      [[25, 45]], [0.05, 0.4], [0.35, 0.65], [0.6, 0.95], 2, "studio_apartment", ["candle_glow", "wood_works"]),
    # ---- luxury
    T("yacht_suite", "A Yacht Owner's Suite", "Navy, brass and a captain's wheel.", "luxury",
      {"luxury": 1.0, "ocean": 0.7, "gold": 0.4}, {"modern": 0.3, "chrome": 0.3}, {"rustic": -0.4, "spooky": -0.5},
      [[200, 230], [35, 50]], [0.3, 0.75], [0.55, 0.9], [0.4, 0.7], 3, "split_level", ["something_blue", "gold_touch"]),
    T("velvet_jazz_lounge", "A Velvet Jazz Lounge", "A baby grand, low light and plum velvet.", "luxury",
      {"music": 1.0, "velvet": 0.7, "luxury": 0.5}, {"gold": 0.3, "candlelight": 0.3}, {"kids": -0.5, "sports": -0.4},
      [[320, 350], [35, 50]], [0.4, 0.8], [0.2, 0.5], [0.55, 0.9], 3, "long_rect", ["piano_player", "music_corner"]),
    T("marble_bathhouse", "A Marble Bathhouse", "Clawfoot tubs, columns and fluffy towels.", "luxury",
      {"bath": 1.0, "luxury": 0.7, "stone": 0.5}, {"gold": 0.3, "plants": 0.3}, {"gaming": -0.4, "toys": -0.4},
      [[160, 200], [35, 50]], [0.1, 0.5], [0.55, 0.9], [0.4, 0.75], 3, "square_small", ["mirror_mirror", "three_plants"]),
    T("rooftop_cocktail_terrace", "A Rooftop Garden Terrace", "City lights, string bulbs and potted olives.", "luxury",
      {"luxury": 0.8, "garden": 0.8, "glow": 0.5}, {"plants": 0.3, "modern": 0.3}, {"spooky": -0.5, "office": -0.4},
      [[90, 150], [35, 55]], [0.2, 0.65], [0.3, 0.65], [0.55, 0.9], 3, "rooftop_terrace", ["three_plants", "light_trio"]),
    # ---- spooky
    T("haunted_library", "A Haunted Library", "Floating books and whispering shelves.", "spooky",
      {"spooky": 1.0, "books": 0.8, "gothic": 0.5}, {"candlelight": 0.3, "clock": 0.3}, {"beach": -0.5, "toys": -0.4},
      [[260, 300], [80, 110]], [0.2, 0.6], [0.1, 0.35], [0.3, 0.7], 3, "library_tower", ["bookworm", "candle_glow"]),
    T("ghost_ship_cabin", "A Ghost Ship Cabin", "Creaky planks, a spectral captain and lost treasure.", "spooky",
      {"pirate": 1.0, "spooky": 0.7, "treasure": 0.5}, {"ocean": 0.3, "candlelight": 0.3}, {"modern": -0.4, "candy": -0.5},
      [[25, 45], [90, 130]], [0.25, 0.65], [0.1, 0.35], [0.4, 0.8], 3, "long_rect", ["treasure_hunt", "candle_glow"]),
    T("creepy_dollhouse", "A Creepy Dollhouse Attic", "Tiny houses, rocking horses... did that one move?", "spooky",
      {"toys": 1.0, "spooky": 0.8, "vintage": 0.7}, {"gothic": 0.3, "clock": 0.3}, {"neon": -0.4, "beach": -0.5},
      [[270, 300], [80, 110]], [0.2, 0.6], [0.15, 0.4], [0.3, 0.7], 3, "attic_slanted", ["toy_box", "tick_tock"]),
    T("basement_seance", "A Basement Séance", "Candles, a crystal ball and a very polite ghost.", "spooky",
      {"spooky": 1.0, "candlelight": 0.7, "arcane": 0.5}, {"crystal": 0.3, "velvet": 0.3}, {"sports": -0.4, "beach": -0.5},
      [[260, 300], [20, 40]], [0.2, 0.6], [0.05, 0.3], [0.4, 0.8], 3, "basement_den", ["candle_glow", "purple_reign"]),
    # ---- kids
    T("treehouse_clubhouse", "A Treehouse Clubhouse", "Secret password: snacks. Bean bags and comics.", "kids",
      {"kids": 1.0, "toys": 0.7, "forest": 0.5}, {"wood": 0.3, "plush": 0.3}, {"luxury": -0.4, "gothic": -0.5},
      [[90, 140], [20, 45]], [0.35, 0.85], [0.5, 0.85], [0.4, 0.75], 1, "treehouse", ["toy_box", "go_green"]),
    T("pirate_bunk_room", "A Pirate Bunk Room", "Ship-shape bunks and a treasure map rug.", "kids",
      {"pirate": 1.0, "kids": 0.7, "sleep": 0.5}, {"treasure": 0.3, "ocean": 0.3}, {"office": -0.4, "gothic": -0.5},
      [[20, 45], [195, 225]], [0.35, 0.8], [0.5, 0.85], [0.4, 0.75], 2, "long_rect", ["treasure_hunt", "sleepover"]),
    T("space_cadet_bedroom", "A Space Cadet's Bedroom", "Rocket bunks and glow-in-the-dark stars.", "kids",
      {"space": 1.0, "kids": 0.7, "sleep": 0.5}, {"robots": 0.3, "toys": 0.3}, {"rustic": -0.4, "gothic": -0.5},
      [[210, 250], [40, 60]], [0.35, 0.85], [0.45, 0.8], [0.25, 0.6], 2, "spaceship_cabin", ["starry_night", "cuddly_crew"]),
    T("art_class_studio", "A Kids' Art Class", "Easels, paint splats and a gallery wall.", "kids",
      {"art": 1.0, "kids": 0.7, "colorful": 0.6}, {"toys": 0.3, "study": 0.3}, {"gothic": -0.5, "spooky": -0.4},
      [[0, 60], [190, 230]], [0.4, 0.9], [0.6, 0.9], [0.4, 0.75], 1, "square_small", ["wall_gallery", "sunshine_yellow"]),
    # ---- nature
    T("greenhouse_conservatory", "A Greenhouse Conservatory", "Ferns, a fountain and sunlight through glass.", "nature",
      {"plants": 1.0, "garden": 0.7, "floral": 0.5}, {"nature": 0.3, "glass": 0.3}, {"neon": -0.4, "office": -0.4},
      [[80, 150]], [0.25, 0.7], [0.6, 0.95], [0.4, 0.75], 2, "greenhouse", ["three_plants", "fountain_feature"]),
    T("desert_cactus_lodge", "A Desert Cactus Lodge", "Terracotta, kilim rugs and a saguaro or three.", "nature",
      {"summer": 0.8, "rustic": 0.8, "plants": 0.6}, {"nature": 0.3, "warm": 0.3}, {"winter": -0.5, "neon": -0.4},
      [[15, 45], [90, 120]], [0.25, 0.7], [0.55, 0.9], [0.6, 0.95], 2, "square_small", ["orange_crush", "rug_layers"]),
    T("tropical_beach_hut", "A Tropical Beach Hut", "Hammocks, palms and a surfboard by the door.", "nature",
      {"beach": 1.0, "tropical": 0.7, "ocean": 0.5}, {"summer": 0.3, "plants": 0.3}, {"gothic": -0.5, "winter": -0.4},
      [[160, 200], [30, 50]], [0.25, 0.7], [0.6, 0.95], [0.5, 0.85], 1, "beach_hut", ["teal_dream", "three_plants"]),
    T("garden_gazebo", "A Garden Gazebo", "Blossoms, a bird cage and tea for two.", "nature",
      {"garden": 1.0, "floral": 0.7, "spring": 0.5}, {"plants": 0.3, "vintage": 0.3}, {"industrial": -0.5, "tech": -0.4},
      [[90, 140], [330, 360]], [0.2, 0.6], [0.6, 0.95], [0.45, 0.8], 2, "hex_gazebo", ["flower_power", "think_pink"]),
    # ---- retro
    T("disco_roller_rink", "A Disco Roller Rink", "Mirror balls, a light-up floor and a jukebox.", "retro",
      {"disco": 1.0, "seventies": 0.7, "glow": 0.5}, {"music": 0.3, "festive": 0.3}, {"rustic": -0.4, "zen": -0.4},
      [[260, 320], [35, 55]], [0.4, 0.85], [0.3, 0.65], [0.4, 0.8], 2, "long_rect", ["disco_fever", "purple_reign"]),
    T("eighties_basement_den", "An Eighties Basement Den", "Pinball, a tube TV and a radical poster.", "retro",
      {"eighties": 1.0, "gaming": 0.7, "retro": 0.5}, {"neon": 0.3, "music": 0.3}, {"luxury": -0.4, "zen": -0.4},
      [[170, 200], [320, 345]], [0.4, 0.85], [0.25, 0.6], [0.3, 0.7], 2, "basement_den", ["screen_time", "think_pink"]),
    T("vintage_tv_lounge", "A Vintage TV Lounge", "Console TVs, a groovy sofa and shag carpet.", "retro",
      {"retro": 1.0, "vintage": 0.7, "seventies": 0.5}, {"soft": 0.3, "music": 0.3}, {"scifi": -0.4, "neon": -0.3},
      [[20, 50]], [0.3, 0.8], [0.35, 0.7], [0.55, 0.9], 2, "studio_apartment", ["screen_time", "orange_crush"]),
    T("jukebox_soda_fountain", "A Jukebox Soda Fountain", "Ice cream, chrome stools and doo-wop.", "retro",
      {"music": 1.0, "retro": 0.7, "candy": 0.5}, {"chrome": 0.3, "pastry": 0.3}, {"gothic": -0.5, "rustic": -0.3},
      [[340, 360], [0, 15], [170, 200]], [0.35, 0.8], [0.55, 0.9], [0.4, 0.75], 2, "l_shape", ["music_corner", "red_alert"]),
    # ---- seasonal (recurring yearly windows, UTC)
    T("snowy_sleepover", "A Snowy Sleepover", "Blanket forts, cocoa and snowmen outside.", "seasonal",
      {"winter": 1.0, "soft": 0.7, "sleep": 0.5}, {"plush": 0.3, "holiday": 0.3}, {"beach": -0.5, "summer": -0.4},
      [[190, 230], [350, 10]], [0.15, 0.6], [0.4, 0.75], [0.5, 0.85], 2, "cozy_nook", ["sleepover", "snow_day"],
      {"month": 12, "dayFrom": 15, "monthTo": 2, "dayTo": 28}),
    T("sweetheart_bakery", "A Sweetheart Bakery", "Heart cakes, pink frosting and kindness notes.", "seasonal",
      {"pastry": 1.0, "cute": 0.7, "pastel": 0.5}, {"floral": 0.3, "bakery": 0.3}, {"spooky": -0.5, "villain": -0.4},
      [[330, 360], [0, 10]], [0.2, 0.65], [0.55, 0.9], [0.5, 0.85], 2, "square_small", ["think_pink", "bake_sale"],
      {"month": 2, "dayFrom": 1, "dayTo": 21}),
    T("summer_splash_party", "A Summer Splash Party", "Ice cream carts, beach balls and sunshine.", "seasonal",
      {"summer": 1.0, "beach": 0.7, "festive": 0.5}, {"tropical": 0.3, "candy": 0.3}, {"winter": -0.5, "gothic": -0.4},
      [[170, 210], [40, 60]], [0.4, 0.85], [0.65, 0.95], [0.5, 0.85], 1, "beach_hut", ["sunshine_yellow", "teal_dream"],
      {"month": 6, "dayFrom": 15, "monthTo": 8, "dayTo": 31}),
    T("back_to_school_study", "A Back-to-School Study", "Fresh notebooks, a globe and a good desk lamp.", "seasonal",
      {"study": 1.0, "books": 0.7, "kids": 0.4}, {"art": 0.3, "globe": 0.3}, {"spooky": -0.4, "villain": -0.4},
      [[200, 230], [0, 20], [40, 60]], [0.3, 0.75], [0.6, 0.9], [0.4, 0.75], 1, "studio_apartment", ["table_talk", "cozy_reading"],
      {"month": 8, "dayFrom": 15, "monthTo": 9, "dayTo": 20}),
    T("pumpkin_patch_parlor", "A Pumpkin Patch Parlor", "Pumpkin stacks, hay-bale seats and cider.", "seasonal",
      {"halloween": 1.0, "autumn": 0.8, "rustic": 0.4}, {"candlelight": 0.3, "spooky": 0.3}, {"beach": -0.5, "scifi": -0.4},
      [[15, 40], [80, 110]], [0.35, 0.8], [0.2, 0.55], [0.6, 0.95], 2, "hex_gazebo", ["orange_crush", "candle_glow"],
      {"month": 10, "dayFrom": 1, "dayTo": 31}),
    # ---- weird
    T("underwater_library", "An Underwater Library", "Books in bubbles, coral shelves and a reading octopus.", "weird",
      {"underwater": 1.0, "books": 0.7, "ocean": 0.5}, {"study": 0.3, "plush": 0.3}, {"fire": -0.5, "winter": -0.3},
      [[180, 220], [5, 25]], [0.3, 0.75], [0.35, 0.7], [0.25, 0.6], 3, "library_tower", ["fishy_friends", "bookworm"]),
    T("robot_spa", "A Spa Day for Robots", "Oil baths, polishing towels and calm beeps.", "weird",
      {"robots": 1.0, "bath": 0.7, "zen": 0.5}, {"plants": 0.3, "chrome": 0.3}, {"spooky": -0.4, "gaming": -0.4},
      [[170, 210]], [0.1, 0.5], [0.5, 0.85], [0.3, 0.65], 3, "square_small", ["teal_dream", "three_plants"]),
    T("villains_daycare", "A Villain's Daycare", "Tiny capes, nap time and a strict snack schedule.", "weird",
      {"villain": 1.0, "kids": 0.7, "toys": 0.5}, {"plush": 0.3, "tech": 0.3}, {"zen": -0.4, "floral": -0.4},
      [[340, 360], [0, 15], [230, 260]], [0.35, 0.85], [0.45, 0.8], [0.35, 0.7], 3, "l_shape", ["toy_box", "red_alert"]),
    T("disco_dungeon", "A Disco Dungeon", "Castle stones, a mirror ball and dancing knights.", "weird",
      {"medieval": 1.0, "disco": 0.8, "stone": 0.4}, {"glow": 0.3, "festive": 0.3}, {"office": -0.4, "beach": -0.4},
      [[260, 310], [30, 50]], [0.3, 0.8], [0.25, 0.6], [0.35, 0.75], 4, "castle_hall", ["disco_fever", "light_trio"]),
    # ---- wave 3 (new content: pets, outdoor, crafts, boho, cottage, clockwork, ice, jungle, moon)
    T("ice_palace", "An Ice Palace Throne Room", "Frosted columns, ice crystals and a chilly throne.", "fantasy",
      {"crystal": 1.0, "winter": 0.7, "glass": 0.5}, {"fantasy": 0.3, "glow": 0.3}, {"fire": -0.5, "beach": -0.4},
      [[180, 220]], [0.15, 0.55], [0.55, 0.9], [0.2, 0.6], 3, "castle_hall", ["something_blue", "sparkle_glow"]),
    T("moonlit_fairy_garden", "A Moonlit Fairy Garden", "Glowing mushrooms, a wishing well and fireflies.", "fantasy",
      {"fantasy": 1.0, "garden": 0.7, "glow": 0.5}, {"plants": 0.3, "cute": 0.3}, {"office": -0.5, "industrial": -0.4},
      [[100, 160], [240, 280]], [0.2, 0.6], [0.25, 0.6], [0.4, 0.75], 2, "hex_gazebo", ["three_plants", "sparkle_glow"]),
    T("clockwork_inventor_lab", "A Clockwork Inventor's Lab", "Brass gears, a cuckoo clock and a telescope.", "scifi",
      {"industrial": 1.0, "vintage": 0.7, "gold": 0.5}, {"clock": 0.3, "science": 0.3}, {"candy": -0.5, "floral": -0.4},
      [[25, 45]], [0.25, 0.7], [0.35, 0.7], [0.3, 0.75], 3, "basement_den", ["tick_tock", "gold_touch"]),
    T("zero_g_arcade", "A Zero-G Space Arcade", "Pinball among the stars and a neon portal.", "scifi",
      {"gaming": 1.0, "space": 0.7, "neon": 0.5}, {"glow": 0.3, "retro": 0.3}, {"rustic": -0.5, "floral": -0.4},
      [[220, 260], [300, 330]], [0.4, 0.85], [0.2, 0.55], [0.15, 0.45], 3, "spaceship_cabin", ["game_on", "screen_time"]),
    T("cottagecore_kitchen", "A Cottagecore Kitchen", "Gingham curtains, a plate wall and fresh bread.", "cozy",
      {"floral": 1.0, "kitchen": 0.7, "vintage": 0.5}, {"cozy": 0.3, "garden": 0.3}, {"neon": -0.5, "scifi": -0.4},
      [[340, 360], [0, 20], [90, 130]], [0.15, 0.55], [0.55, 0.85], [0.55, 0.9], 2, "studio_apartment", ["kitchen_crew", "flower_power"]),
    T("pet_lovers_lounge", "A Pet Lover's Lounge", "A cat tower, a cozy dog bed and paw-print rugs.", "cozy",
      {"pets": 1.0, "cozy": 0.7, "soft": 0.5}, {"cute": 0.3, "plush": 0.3}, {"gothic": -0.4, "villain": -0.5},
      [[20, 45], [200, 220]], [0.2, 0.65], [0.5, 0.85], [0.55, 0.9], 1, "square_small", ["pet_pals", "pillow_party"]),
    T("orangery_tea_room", "An Orangery Tea Room", "Potted citrus, a tea set and wicker under glass.", "luxury",
      {"classic": 1.0, "garden": 0.7, "luxury": 0.5}, {"plants": 0.3, "kitchen": 0.3}, {"neon": -0.5, "spooky": -0.4},
      [[90, 140], [30, 50]], [0.2, 0.6], [0.6, 0.95], [0.45, 0.8], 3, "greenhouse", ["three_plants", "seat_for_four"]),
    T("boho_luxe_suite", "A Boho Luxe Suite", "Rattan, macramé, a canopy bed and a sunburst mirror.", "luxury",
      {"boho": 1.0, "luxury": 0.6, "plants": 0.5}, {"soft": 0.3, "gold": 0.3}, {"neon": -0.4, "office": -0.4},
      [[15, 45], [80, 120]], [0.2, 0.6], [0.5, 0.85], [0.55, 0.9], 3, "split_level", ["boho_vibes", "mirror_mirror"]),
    T("haunted_greenhouse", "A Haunted Greenhouse", "Gnarled trees, creepy terrariums and whispering vines.", "spooky",
      {"spooky": 1.0, "plants": 0.7, "gothic": 0.4}, {"nature": 0.3, "glass": 0.3}, {"candy": -0.5, "sports": -0.4},
      [[80, 130], [270, 300]], [0.2, 0.6], [0.1, 0.35], [0.25, 0.6], 3, "greenhouse", ["three_plants", "go_green"]),
    T("witchy_pet_shop", "A Witchy Pet Shop", "Black-cat beds, a crystal ball and potions for pets.", "spooky",
      {"pets": 1.0, "spooky": 0.7, "arcane": 0.5}, {"candlelight": 0.3, "crystal": 0.3}, {"beach": -0.5, "office": -0.4},
      [[260, 300], [20, 40]], [0.2, 0.65], [0.15, 0.4], [0.35, 0.75], 3, "cozy_nook", ["pet_pals", "candle_glow"]),
    T("craft_club", "An After-School Craft Club", "Craft carts, pegboards and glitter everywhere.", "kids",
      {"crafts": 1.0, "kids": 0.7, "colorful": 0.5}, {"art": 0.3, "toys": 0.3}, {"gothic": -0.5, "spooky": -0.4},
      [[0, 60], [190, 230]], [0.4, 0.9], [0.6, 0.9], [0.4, 0.75], 1, "studio_apartment", ["craft_time", "wall_gallery"]),
    T("backyard_campout", "A Backyard Campout", "A play tent, a fire pit and marshmallows.", "kids",
      {"outdoor": 1.0, "kids": 0.7, "toys": 0.5}, {"fire": 0.3, "garden": 0.3}, {"luxury": -0.4, "office": -0.5},
      [[90, 140], [20, 45]], [0.35, 0.8], [0.4, 0.8], [0.45, 0.85], 2, "hex_gazebo", ["outdoor_living", "toy_box"]),
    T("jungle_canopy_loft", "A Jungle Canopy Loft", "Monstera, hanging vines and a bird of paradise.", "nature",
      {"tropical": 1.0, "plants": 0.8, "nature": 0.5}, {"wood": 0.3, "outdoor": 0.3}, {"industrial": -0.5, "winter": -0.4},
      [[90, 150], [30, 50]], [0.3, 0.75], [0.5, 0.85], [0.45, 0.8], 2, "treehouse", ["plant_parade", "go_green"]),
    T("rooftop_veggie_garden", "A Rooftop Veggie Garden", "Planter boxes, a trellis and a picnic table.", "nature",
      {"garden": 1.0, "outdoor": 0.8, "plants": 0.5}, {"rustic": 0.3, "summer": 0.3}, {"neon": -0.5, "gothic": -0.4},
      [[90, 140], [20, 45]], [0.25, 0.7], [0.65, 0.95], [0.45, 0.8], 2, "rooftop_terrace", ["outdoor_living", "three_plants"]),
    T("boho_seventies_lounge", "A Boho Seventies Lounge", "Bead curtains, macramé and a sunken pouf pit.", "retro",
      {"boho": 1.0, "seventies": 0.7, "plants": 0.4}, {"soft": 0.3, "music": 0.3}, {"scifi": -0.4, "office": -0.4},
      [[15, 45], [80, 110]], [0.3, 0.75], [0.35, 0.7], [0.6, 0.95], 2, "l_shape", ["boho_vibes", "orange_crush"]),
    T("fifties_kitchen", "A Fifties Kitchen", "Chrome stools, a jukebox and a checkerboard floor.", "retro",
      {"kitchen": 1.0, "retro": 0.7, "chrome": 0.5}, {"music": 0.3, "pastry": 0.3}, {"gothic": -0.5, "rustic": -0.3},
      [[340, 360], [0, 15], [170, 200]], [0.35, 0.8], [0.6, 0.9], [0.4, 0.75], 2, "l_shape", ["kitchen_crew", "red_alert"]),
    T("spring_egg_hunt", "A Spring Egg Hunt", "Painted eggs, blossoms and a bunny-sized picnic.", "seasonal",
      {"spring": 1.0, "pastel": 0.7, "garden": 0.5}, {"floral": 0.3, "outdoor": 0.3}, {"spooky": -0.5, "winter": -0.4},
      [[90, 140], [320, 350], [45, 60]], [0.2, 0.6], [0.6, 0.95], [0.45, 0.8], 1, "hex_gazebo", ["flower_power", "think_pink"],
      {"month": 3, "dayFrom": 20, "monthTo": 4, "dayTo": 30}),
    T("winter_ice_rink", "A Winter Ice Rink Lodge", "Skates by the door, cocoa and twinkly lights.", "seasonal",
      {"winter": 1.0, "festive": 0.7, "glow": 0.5}, {"soft": 0.3, "crystal": 0.3}, {"beach": -0.5, "summer": -0.4},
      [[190, 230], [350, 10]], [0.15, 0.6], [0.45, 0.8], [0.35, 0.7], 2, "long_rect", ["snow_day", "light_trio"],
      {"month": 1, "dayFrom": 7, "monthTo": 2, "dayTo": 14}),
    T("space_cat_cafe", "A Space Cat Café", "Cats in tiny helmets, espresso and a star projector.", "weird",
      {"pets": 1.0, "space": 0.7, "coffee": 0.5}, {"glow": 0.3, "cute": 0.3}, {"rustic": -0.4, "gothic": -0.4},
      [[220, 260], [20, 45]], [0.3, 0.75], [0.35, 0.7], [0.3, 0.6], 3, "spaceship_cabin", ["pet_pals", "starry_night"]),
    T("bakery_on_the_moon", "A Bakery on the Moon", "Crater cakes, moon lamps and low-gravity sprinkles.", "weird",
      {"pastry": 1.0, "space": 0.7, "glow": 0.4}, {"cute": 0.3, "kitchen": 0.3}, {"rustic": -0.4, "spooky": -0.4},
      [[230, 260], [330, 350], [45, 60]], [0.25, 0.7], [0.4, 0.75], [0.3, 0.6], 3, "split_level", ["moon_glow", "bake_sale"]),
]

# twists for the 40 wave-1 themes
OLD_TWISTS = {
    "alchemist_lab": ["shelf_life", "sparkle_glow"], "alien_greenhouse": ["three_plants", "go_green"],
    "art_deco_ballroom": ["gold_touch", "mirror_mirror"], "autumn_harvest_porch": ["orange_crush", "textile_touch"],
    "beach_shack": ["teal_dream", "surf_shack"], "candy_playroom": ["think_pink", "toy_box"],
    "clock_museum": ["tick_tock", "wall_gallery"], "cozy_cabin": ["fireside", "wood_works"],
    "cyberpunk_hideout": ["screen_time", "think_pink"], "dinosaur_bedroom": ["go_green", "cuddly_crew"],
    "dragon_lair": ["treasure_hunt", "red_alert"], "eighties_arcade": ["screen_time", "lots_of_light"],
    "elven_treehouse": ["three_plants", "sparkle_glow"], "flower_shop": ["flower_power", "think_pink"],
    "ghost_gym": ["seat_for_four", "purple_reign"], "grandmas_kitchen": ["kitchen_crew", "bake_sale"],
    "halloween_party": ["orange_crush", "candle_glow"], "haunted_parlor": ["tick_tock", "candle_glow"],
    "holiday_workshop": ["toy_box", "snow_day"], "jungle_hut": ["three_plants", "go_green"],
    "mad_scientist_basement": ["shelf_life", "teal_dream"], "penthouse_lounge": ["gold_touch", "light_trio"],
    "rainy_day_bedroom": ["pillow_party", "cozy_reading"], "reading_nook": ["bookworm", "pillow_party"],
    "retro_diner": ["red_alert", "seat_for_four"], "robot_repair_shop": ["robot_friend", "tiny_things"],
    "royal_suite": ["gold_touch", "curtain_call"], "seventies_den": ["orange_crush", "rug_layers"],
    "spa_retreat": ["three_plants", "candle_glow"], "space_station_lounge": ["starry_night", "something_blue"],
    "spring_garden_party": ["flower_power", "think_pink"], "superhero_hq": ["screen_time", "red_alert"],
    "toy_workshop": ["toy_box", "cuddly_crew"], "underwater_bakery": ["fishy_friends", "bake_sale"],
    "vampire_crypt": ["candle_glow", "red_alert"], "villains_break_room": ["kitchen_crew", "seat_for_four"],
    "vintage_record_shop": ["music_corner", "shelf_life"], "witchs_cottage": ["three_plants", "candle_glow"],
    "wizard_study": ["bookworm", "candle_glow"], "zen_garden_room": ["three_plants", "go_green"],
}
# wave-1 seasonal themes move to yearly windows (ThemePicker supports `recurring`)
OLD_RECURRING = {
    "autumn_harvest_porch": {"month": 9, "dayFrom": 15, "monthTo": 11, "dayTo": 30},
    "halloween_party": {"month": 10, "dayFrom": 1, "monthTo": 11, "dayTo": 1},
    "holiday_workshop": {"month": 12, "dayFrom": 1, "monthTo": 1, "dayTo": 6},
    "spring_garden_party": {"month": 3, "dayFrom": 1, "monthTo": 5, "dayTo": 31},
}


def dump(d):
    return json.dumps(d, indent=2, ensure_ascii=False) + "\n"


def render() -> dict[str, str]:
    """Every theme file this tool owns: path name -> exact file text."""
    out: dict[str, str] = {}
    for t in NEW:
        if not (TEMPLATES / f"{t['template']}.json").exists():
            raise SystemExit(f"{t['id']}: unknown template {t['template']}")
        d = {
            "id": t["id"], "title": t["title"], "blurb": t["blurb"], "family": t["family"],
            "requiredTags": t["req"], "bonusTags": t["bonus"], "offThemeTags": t["off"],
            "palette": {"hueRanges": t["hues"], "saturation": t["sat"]},
            "mood": {"brightness": t["bright"], "warmth": t["warm"]},
            "difficulty": t["diff"], "template": t["template"],
        }
        if t["recurring"]:
            d["availability"] = {"recurring": t["recurring"]}
        d["twists"] = t["twists"]
        out[f"{t['id']}.json"] = dump(d)
    for tid, tw in OLD_TWISTS.items():
        d = json.loads((THEMES / f"{tid}.json").read_text())
        if tid in OLD_RECURRING:
            d["availability"] = {"recurring": OLD_RECURRING[tid]}
        d["twists"] = tw
        out[f"{tid}.json"] = dump(d)
    return out


def main() -> int:
    want = render()
    if "--check" in sys.argv:
        diff = [n for n, txt in want.items() if not (THEMES / n).exists() or (THEMES / n).read_text() != txt]
        if diff:
            print(f"themes out of date: {', '.join(sorted(diff))}")
            return 1
        print(f"themes up to date ({len(NEW)} generated, {len(OLD_TWISTS)} patched)")
        return 0
    for n, txt in want.items():
        (THEMES / n).write_text(txt)
    print(f"wrote {len(NEW)} new themes, patched {len(OLD_TWISTS)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
