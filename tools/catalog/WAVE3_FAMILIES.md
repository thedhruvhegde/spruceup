# Wave 3 procedural family keys (Content → Art)

Content uses each key below as `asset.fallback`; Art builds it in `Catalog/Procedural` and adds it to `Families.luau`.
`generate.py --check` enforces that items match `Families.luau` exactly (slots in this order, category), so please copy
the slots verbatim. Footprint `W × D` and height `H` are studs at the reference size; items may vary by about ±25%.
Light = the builder sets an emissive part and a light anchor. No wave-3 light family sits outside `lighting`.

120 new keys. Existing wave-1/2 keys are reused unchanged.

| key | category | W × D | H | surfaces | slots (slot:role, builder order) | light | what it is |
|---|---|---|---|---|---|---|---|
| `track_light` | lighting | 6 × 1 | 1 | ceiling | `rail:dark`, `heads:main`, `bulbs:glow` | yes | ceiling rail with 3 spot heads |
| `spotlight` | lighting | 1.5 × 1.5 | 3 | floor | `stand:dark`, `can:main`, `lens:glow` | yes | tripod stage spot |
| `wall_washer` | lighting | 3 × 0.5 | 1 | wall | `housing:dark`, `glow:glow` | yes | slim up-light bar |
| `fairy_curtain` | lighting | 6 × 0.5 | 8 | wall | `wire:dark`, `bulbs:glow` | yes | vertical strands of tiny bulbs |
| `star_projector` | lighting | 1 × 1 | 1 | floor, mount | `base:main`, `dome:glow` | yes | domed night projector |
| `moon_lamp` | lighting | 1.5 × 1.5 | 2 | floor, mount | `stand:dark`, `moon:glow` | yes | glowing moon sphere on a stand |
| `mushroom_lamp` | lighting | 1 × 1 | 1.5 | floor, mount | `stem:light`, `cap:main`, `spots:glow` | yes | toadstool lamp |
| `neon_shape` | lighting | 2.5 × 0.5 | 2.5 | wall | `backing:dark`, `tube:glow` | yes | neon heart/star/cloud outline |
| `pendant_dome` | lighting | 2.5 × 2.5 | 2.5 | ceiling | `cord:dark`, `shade:main`, `bulb:glow` | yes | big dome pendant |
| `lantern_hanging` | lighting | 1.5 × 1.5 | 2.5 | ceiling | `chain:dark`, `frame:main`, `glass:glow` | yes | hanging lantern on chain |
| `desk_lamp_arm` | lighting | 1.5 × 1 | 2.5 | floor, mount | `base:dark`, `arm:main`, `bulb:glow` | yes | anglepoise lamp |
| `globe_lamp` | lighting | 1.5 × 1.5 | 2 | floor, mount | `base:dark`, `globe:glow` | yes | frosted ball lamp |
| `candle_jar` | lighting | 1 × 1 | 0.5 | floor, mount | `jar:light`, `wax:main`, `flame:glow` | yes | candle in a jar |
| `torch_stand` | lighting | 1.5 × 1.5 | 6 | floor | `pole:dark`, `bowl:accent`, `flame:glow` | yes | standing brazier torch |
| `led_panel` | lighting | 4 × 0.5 | 3 | wall | `frame:dark`, `panel:glow` | yes | glowing wall panel |
| `tripod_lamp` | lighting | 2 × 2 | 6 | floor | `legs:dark`, `shade:main`, `bulb:glow` | yes | tripod floor lamp |
| `tiki_torch` | lighting | 1 × 1 | 6 | floor | `pole:main`, `cup:accent`, `flame:glow` | yes | outdoor tiki torch |
| `rope_light` | lighting | 6 × 0.5 | 0.5 | floor, wall | `rope:light`, `glow:glow` | yes | glowing rope |
| `lightbox_sign` | lighting | 3 × 0.5 | 2 | wall | `frame:dark`, `face:glow`, `letters:main` | yes | cinema lightbox |
| `ceiling_fan` | lighting | 4 × 4 | 2 | ceiling | `motor:dark`, `blades:main`, `bulb:glow` | yes | fan with light kit |
| `jellyfish_lamp` | lighting | 1.5 × 1.5 | 3 | ceiling | `bell:glow`, `tentacles:soft` | yes | hanging jellyfish |
| `fire_pit` | lighting | 4 × 4 | 1.5 | floor | `ring:dark`, `stones:main`, `fire:glow` | yes | outdoor fire pit |
| `garden_light` | lighting | 1 × 1 | 1.5 | floor | `post:dark`, `lamp:glow` | yes | path light post |
| `blinds_roller` | textiles | 4 × 0.5 | 6 | wall | `roller:dark`, `shade:main` | no | roller blind |
| `blinds_venetian` | textiles | 4 × 0.5 | 6 | wall | `rail:dark`, `slats:main` | no | slatted blind |
| `curtain_cafe` | textiles | 4 × 0.5 | 4 | wall | `rod:dark`, `fabric:main` | no | half-height café curtain |
| `valance` | textiles | 4 × 0.5 | 1.5 | wall | `rod:dark`, `fabric:main`, `trim:accent` | no | pelmet/valance |
| `curtain_beaded` | textiles | 3 × 0.5 | 7 | wall | `rod:dark`, `beads:main`, `accent:accent` | no | bead curtain |
| `drape_swag` | textiles | 5 × 0.5 | 7 | wall | `rod:dark`, `fabric:main`, `tassel:accent` | no | swagged drapes |
| `shutters` | wall_decor | 4 × 0.5 | 6 | wall | `frame:main`, `louvres:light` | no | pair of louvred shutters |
| `sill_planter` | plants | 3 × 1 | 1.5 | floor, mount | `box:accent`, `leaves:main`, `blooms:soft` | no | windowsill planter box |
| `wall_planter` | plants | 1.5 × 1 | 1.5 | wall | `pot:accent`, `leaves:main` | no | wall-hung pot |
| `planter_box` | plants | 4 × 1.5 | 2.5 | floor | `box:accent`, `leaves:main`, `blooms:soft` | no | long outdoor planter |
| `curio_shelf` | wall_decor | 3 × 1 | 3 | wall | `frame:main`, `back:light`, `curios:accent` | no | shadow-box shelf of curios |
| `map_wall` | wall_decor | 4 × 0.5 | 3 | wall | `frame:dark`, `map:light`, `ink:main` | no | framed map |
| `mirror_round` | wall_decor | 2.5 × 0.5 | 2.5 | wall | `frame:accent`, `glass:light` | no | round mirror |
| `mirror_arched` | wall_decor | 2.5 × 0.5 | 5 | wall | `frame:accent`, `glass:light` | no | arched mirror |
| `mirror_sunburst` | wall_decor | 3 × 0.5 | 3 | wall | `rays:accent`, `glass:light` | no | sunburst mirror |
| `plate_wall` | wall_decor | 3 × 0.5 | 2 | wall | `plates:light`, `pattern:main` | no | plate cluster |
| `mask_wall` | wall_decor | 1.5 × 0.5 | 2 | wall | `face:main`, `paint:accent` | no | decorative mask |
| `pennant_banner` | wall_decor | 6 × 0.5 | 1.5 | wall | `string:dark`, `flags:main`, `flags_alt:accent` | no | bunting |
| `clock_cuckoo` | wall_decor | 1.5 × 1 | 2.5 | wall | `house:main`, `face:light`, `roof:dark` | no | cuckoo clock |
| `wall_hooks` | wall_decor | 3 × 0.5 | 1 | wall | `board:main`, `hooks:accent` | no | hook rail |
| `gallery_grid` | wall_decor | 4 × 0.5 | 3 | wall | `frames:accent`, `prints:main`, `mats:light` | no | grid of small frames |
| `wall_sword` | wall_decor | 3 × 0.5 | 3 | wall | `blade:light`, `hilt:accent`, `plaque:dark` | no | prop sword plaque (blunt, decor) |
| `shield_crest` | wall_decor | 2 × 0.5 | 2.5 | wall | `shield:main`, `crest:accent` | no | heraldic shield |
| `corkboard` | wall_decor | 3 × 0.5 | 2 | wall | `frame:dark`, `cork:soft`, `notes:accent` | no | pin board |
| `chalkboard` | wall_decor | 4 × 0.5 | 3 | wall | `frame:main`, `board:dark` | no | chalkboard |
| `record_display` | wall_decor | 3 × 0.5 | 3 | wall | `records:dark`, `labels:accent` | no | wall of records |
| `macrame_hanger` | wall_decor | 2 × 0.5 | 4 | wall | `cord:light`, `beads:accent` | no | macramé hanging |
| `porthole_mirror` | wall_decor | 2 × 0.5 | 2 | wall | `rim:accent`, `glass:soft` | no | porthole |
| `skateboard_wall` | wall_decor | 3 × 0.5 | 1 | wall | `deck:main`, `wheels:accent` | no | skateboard rack |
| `stocking_set` | wall_decor | 4 × 0.5 | 2 | wall | `hooks:dark`, `stockings:main`, `cuffs:light` | no | holiday stockings |
| `wreath` | wall_decor | 2 × 0.5 | 2 | wall | `ring:main`, `bow:accent` | no | door wreath |
| `clock_digital` | props | 1.5 × 1 | 0.75 | floor, mount | `case:main`, `digits:glow` | no | alarm clock |
| `board_games` | props | 2 × 1.5 | 0.75 | floor, mount | `box_a:main`, `box_b:accent`, `box_c:soft` | no | stack of game boxes |
| `chess_set` | props | 1.5 × 1.5 | 0.75 | floor, mount | `board:light`, `pieces:dark` | no | chess board |
| `harp` | props | 2 × 1.5 | 5 | floor | `frame:main`, `strings:light` | no | harp |
| `keyboard_synth` | props | 4 × 1.5 | 3 | floor | `stand:dark`, `body:main`, `keys:light` | no | keyboard on stand |
| `microphone_stand` | props | 1 × 1 | 5 | floor | `stand:dark`, `mic:accent` | no | mic stand |
| `toy_train_set` | props | 4 × 3 | 1 | floor | `track:dark`, `train:main`, `cars:accent` | no | train on oval track |
| `teddy_giant` | props | 2.5 × 2 | 4 | floor | `body:main`, `belly:light`, `bow:accent` | no | giant teddy |
| `play_tent` | props | 4 × 4 | 5 | floor | `frame:dark`, `canvas:main`, `flag:accent` | no | teepee play tent |
| `ball_pit` | props | 4 × 4 | 1.5 | floor | `tub:main`, `balls:accent` | no | ball pit |
| `laptop` | props | 1.5 × 1 | 1 | floor, mount | `base:dark`, `screen:glow`, `lid:main` | no | open laptop |
| `game_console` | props | 1.5 × 1 | 0.5 | floor, mount | `console:main`, `controller:accent`, `light:glow` | no | console + pad |
| `speaker_tower` | props | 1.5 × 1.5 | 4 | floor | `cabinet:dark`, `cones:main`, `grille:accent` | no | speaker |
| `food_platter` | props | 1.5 × 1 | 0.75 | floor, mount | `plate:light`, `food:main`, `garnish:accent` | no | plate of snacks |
| `fruit_bowl` | props | 1 × 1 | 0.75 | floor, mount | `bowl:main`, `fruit:accent` | no | fruit bowl |
| `tea_set` | props | 1.5 × 1 | 0.75 | floor, mount | `tray:main`, `pot:light`, `cups:accent` | no | teapot and cups |
| `rubber_ducks` | props | 1 × 1 | 0.5 | floor, mount | `ducks:main`, `beaks:accent` | no | bath ducks |
| `sports_rack` | props | 3 × 1.5 | 4 | floor | `rack:dark`, `balls:main`, `bats:accent` | no | ball/bat rack |
| `treadmill` | props | 2.5 × 5 | 4 | floor | `deck:dark`, `frame:main`, `screen:glow` | no | treadmill |
| `sewing_machine` | props | 1.5 × 1 | 1 | floor, mount | `body:main`, `wheel:accent` | no | sewing machine |
| `craft_cart` | props | 2 × 1.5 | 3 | floor | `cart:main`, `bins:accent`, `wheels:dark` | no | rolling craft cart |
| `pottery_wheel` | props | 2 × 2 | 2.5 | floor | `base:dark`, `wheel:light`, `clay:main` | no | pottery wheel |
| `model_rocket` | props | 1 × 1 | 3 | floor, mount | `body:light`, `fins:main`, `nose:accent` | no | model rocket |
| `snow_globe` | props | 1 × 1 | 1 | floor, mount | `base:main`, `globe:soft`, `scene:accent` | no | snow globe |
| `scarecrow` | props | 2 × 1 | 6 | floor | `body:main`, `hat:dark`, `straw:accent` | no | friendly scarecrow |
| `egg_basket` | props | 1.5 × 1.5 | 1 | floor, mount | `basket:main`, `eggs:accent` | no | basket of painted eggs |
| `pet_bed` | props | 3 × 2.5 | 1 | floor | `base:main`, `cushion:soft` | no | pet bed |
| `fish_bowl` | props | 1 × 1 | 1.5 | floor, mount | `bowl:soft`, `fish:accent`, `gravel:light` | no | fish bowl |
| `cat_tower` | props | 2.5 × 2.5 | 6 | floor | `posts:light`, `platforms:main`, `toy:accent` | no | cat tree |
| `dog_house` | props | 3 × 3 | 3.5 | floor | `walls:main`, `roof:accent`, `door:dark` | no | indoor dog house |
| `hamster_habitat` | props | 2.5 × 1.5 | 2 | floor | `base:main`, `cage:light`, `tubes:accent` | no | hamster cage with tubes |
| `pet_bowl` | props | 1 × 1 | 0.5 | floor | `bowl:main`, `food:accent` | no | pet bowl |
| `patio_umbrella` | props | 5 × 5 | 8 | floor | `pole:dark`, `canopy:main`, `fringe:accent` | no | patio umbrella |
| `garden_gnome` | props | 1 × 1 | 2 | floor | `body:main`, `hat:accent`, `beard:light` | no | garden gnome |
| `bird_bath` | props | 2 × 2 | 3 | floor | `bowl:main`, `pedestal:light` | no | bird bath |
| `wind_chimes` | props | 1 × 1 | 2.5 | ceiling | `top:dark`, `tubes:light` | no | wind chimes |
| `pot_rack` | kitchen_bath | 4 × 1.5 | 2 | ceiling | `rack:dark`, `pots:main` | no | hanging pot rack |
| `spice_rack` | kitchen_bath | 2 × 0.5 | 2 | wall | `shelf:main`, `jars:accent` | no | wall spice rack |
| `dish_rack` | kitchen_bath | 1.5 × 1 | 1 | floor, mount | `rack:dark`, `dishes:light` | no | dish drainer |
| `towel_rack` | kitchen_bath | 2 × 0.5 | 3 | wall | `rail:dark`, `towels:main` | no | towel rail |
| `laundry_basket` | kitchen_bath | 1.5 × 1.5 | 2 | floor | `basket:main`, `laundry:soft` | no | laundry basket |
| `bbq_grill` | kitchen_bath | 3 × 2 | 3.5 | floor | `body:dark`, `lid:main`, `handles:accent` | no | outdoor grill |
| `hot_tub` | kitchen_bath | 6 × 6 | 3 | floor | `shell:main`, `water:soft`, `trim:accent` | no | hot tub |
| `stairs` | structure | 3 × 6 | 5 | floor | `treads:main`, `stringers:dark`, `rail:accent` | no | straight stair run |
| `half_wall` | structure | 4 × 0.5 | 3.5 | floor | `wall:main`, `cap:light` | no | pony wall |
| `balustrade` | structure | 4 × 1 | 3.5 | floor | `rail:main`, `balusters:light` | no | balustrade |
| `pillar_round` | structure | 1.5 × 1.5 | 10 | floor | `base:dark`, `shaft:main`, `capital:accent` | no | round pillar |
| `arch_round` | structure | 6 × 1 | 9 | floor | `frame:main`, `trim:accent` | no | round-top arch |
| `pergola` | structure | 8 × 8 | 9 | floor | `posts:main`, `slats:dark`, `vines:accent` | no | outdoor pergola |
| `step_platform` | structure | 4 × 4 | 1.5 | floor | `deck:main`, `edge:dark` | no | raised step |
| `fence_picket` | structure | 4 × 0.5 | 3 | floor | `pickets:light`, `rails:main` | no | picket fence |
| `trellis` | structure | 4 × 1 | 8 | floor, wall | `frame:light`, `vines:main` | no | vine trellis |
| `bookshelf_builtin` | storage | 6 × 1.5 | 9 | floor | `frame:main`, `shelves:light`, `books:accent` | no | floor-to-ceiling shelves |
| `cubby_shelf` | storage | 4 × 1.5 | 3 | floor | `frame:main`, `bins:accent` | no | cubby storage with bins |
| `locker` | storage | 2 × 2 | 7 | floor | `body:main`, `vents:dark` | no | school locker |
| `window_seat` | seating | 5 × 2 | 2 | floor | `base:main`, `cushion:soft`, `pillows:accent` | no | bench seat under a window |
| `lounge_chair` | seating | 2.5 × 6 | 2 | floor | `frame:main`, `cushion:soft` | no | sun lounger |
| `deck_chair` | seating | 2.5 × 3 | 3 | floor | `frame:main`, `slats:light` | no | Adirondack chair |
| `daybed` | beds | 6 × 3 | 2.5 | floor | `frame:main`, `mattress:light`, `bolsters:soft` | no | daybed |
| `loft_bed` | beds | 4 × 7.5 | 8 | floor | `frame:main`, `mattress:light`, `blanket:soft`, `desk:accent` | no | loft bed with desk |
| `console_table` | tables | 4 × 1.5 | 2.75 | floor | `top:main`, `legs:dark` | no | slim hall table |
| `nesting_tables` | tables | 2.5 × 2 | 2 | floor | `tops:main`, `legs:dark` | no | nest of side tables |
| `bar_cart` | tables | 2.5 × 1.5 | 3 | floor | `frame:accent`, `trays:main`, `bottles:light` | no | drinks/tea trolley |
| `picnic_table` | tables | 5 × 5 | 2.5 | floor | `top:main`, `benches:dark` | no | picnic table with benches |
| `rug_shape` | rugs | 5 × 4 | 0.1 | floor | `field:main`, `border:accent` | no | shaped rug (star/cloud/heart) |
| `rug_oval` | rugs | 6 × 4 | 0.1 | floor | `field:main`, `pattern:accent`, `border:light` | no | oval rug |

Roles are the palette roles of `generate.py` (main, soft, accent, dark, light, glow). Surfaces listed as `mount` mean the item can also sit on a mount point (a shelf or tabletop).
