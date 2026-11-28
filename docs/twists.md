# Twist cards (`data/twists.json`)

Owner: Content. Consumers: Rounds (deals a card in the `twist` variant at about 40% of build time) and the lead (scores it as a Theme Match bonus).

## Data

```json
{ "version": 1, "twists": [ { "id": "three_plants", "text": "Bring the outdoors in: add at least 3 plants.", "check": { "type": "tag", "tag": "plant", "min": 3 } } ] }
```

- `id` is snake_case and unique. `text` is 10–80 characters, wholesome and phrased as an invitation.
- Each theme lists 1–3 suggested cards in `ThemeDef.twists`. Rounds may deal any card, but should prefer the theme's own.

| `check.type` | Fields | Meets the card when |
|---|---|---|
| `tag` | `tag`, `min` | at least `min` placed items carry `tag`, either as a functional tag (`ItemDef.tags`) or as a theme tag with weight 0.3 or more |
| `category` | `category`, `min` | at least `min` placed items are in `category` |
| `count` | exactly one of `itemId` / `family`, plus `min` | at least `min` placed items have that id or that `ItemDef.family` |
| `color_hue` | `hueFrom`, `hueTo` (degrees; `hueFrom > hueTo` wraps through 0), `minArea` (0..0.5) | at least `minArea` of the room's item colour area has a hue in range |

## Evaluation rules

- Every placed item counts, including mounted children and duplicates. There is no per-id cap, because cards ask for small numbers.
- Colour area uses the same model as `Scoring/ThemeMatch`: each item contributes `w*d + 2*(w+d)*h` studs², split evenly across its colour slots. The colour is `placed.colors[slot]`, or the item default when unset. A swatch counts towards a hue only when saturation is 0.2 or more and value is 0.15 or more, so greys, blacks and whites never count. Wall and floor finishes are excluded, which keeps the card about furnishing.
- The result is `{ ok, progress, target }`. For `color_hue`, progress and target are fractions. The UI can show "2/3 plants" or "9%/15% blue".
- The function is pure and deterministic.

The reference implementation is `tests/unit/content/TwistEval.luau`. It is pure and has no requires, so it can be copied into `src/shared/Round/Twists.luau` unchanged. `tests/unit/content/Content.spec.luau` proves that every card can be met with free items only, and that an empty room never meets one.
