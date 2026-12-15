# Screenshot tolerances

`shot -Baseline <folder>` compares each new picture with the one of the same name in the folder. This page covers how
it counts what changed, and `shot-tolerances.json`, which sets how much change each picture may have and why
(issue 393).

## What a comparison reports

Each shot with a baseline gets `compare` in `-Json` ([json.md](json.md)):

- **`bands`**: pixels counted at full resolution by how far they moved, as the largest change of the three colour
  channels (0 to 255; alpha is ignored). Bands are 1 to 15 one by one, then `16-31`, `32-63`, `64-127` and `128+`, and only the non-empty
  ones are listed. An empty `bands` means no pixel moved. The pixels are read by `ci/godot/tools/Palette.cs`
  (`PictureDiff`), in the picture pass that already decodes each screenshot, so a 1920x1080 pair costs one more PNG read.
- **`changedPercent`**: the older count, unchanged. `shot.gd` shrinks both pictures to a quarter of their size and counts
  a pixel when a channel moved by more than 0.1. A single pixel turned bright red moves its 4x4 block by about 16/255,
  under that line, so this count misses small bugs. `compare.image` (before, after and the changes in red) is drawn at
  that size too.

`renderer` says what drew the pictures: `driver`, `method` (`Forward+`, `Mobile` or `Compatibility`; Godot prints Mobile as `Forward Mobile`) and `device`, all
from Godot's renderer line. The method is the one that drew, not the one asked for: on a machine without Vulkan,
Godot 4.8 prints `Compatibility` for every rendering method.

## shot-tolerances.json

The file sits in the `-Baseline` folder, beside the pictures it judges. Baselines from another GPU or renderer differ
anyway, so give each its own folder of pictures and rules, as s&box does with its golden images per platform, API and
device. Comments are allowed.

```jsonc
{
  "rules": [
    // Unseeded particles land elsewhere every run.
    { "shot": "boss_fight", "allow": { "1-2": 5000, "3-15": 200, "16+": 40 }, "reason": "spark particles are not seeded" },
    // CI draws with llvmpipe, whose anti-aliasing differs by a step or two from a GPU's.
    { "shot": "default", "device": "*llvmpipe*", "allow": { "1-2": 2000, "3+": 0 }, "reason": "llvmpipe rounds edges differently" },
    { "shot": "menu.fr", "method": "Compatibility", "allow": { "3-15": 30 }, "reason": "the French title wraps a pixel differently in GL" }
  ]
}
```

A rule has these keys:

- **`shot`**: the picture's name without `.png` and without the `.WxH` that `-NameBySize` adds, so `main.1920x1080.png`
  is `main` and a locale pass is `main.fr`. `*` and `?` are wildcards, case-insensitive: write `main*` for one rule over `main` and its locale passes. `"default"`
  (lower case, exactly) is reserved and covers every picture.
- **`method`** and **`device`** (optional, wildcards): the rule holds only when this run's `renderer.method` or
  `renderer.device` matches. Device names carry driver versions (`Mesa - llvmpipe (LLVM 20.1.2, 256 bits)`), so match
  them with `*`.
- **`allow`**: bands to the number of pixels allowed in each. A band is `"5"` (exactly 5 off), `"3-15"` or `"16+"`,
  within 1 to 255. A difference of 3 or more that no band of the rule names is allowed no pixel, so `{ "1-2": 500 }`
  does not let a red pixel through. Differences of 1 and 2 that no band names are free.
- **`reason`** (required): why the picture needs it. It is in the failure message and in the JSON, so the next person
  can tell whether the rule is still needed.

Matching:

- **Precedence:** the most specific matching rule wins. `device` counts 8, `method` 4 and a named `shot` 1; `"default"`
  counts 0. On a tie, the first rule in the file wins.
- **No rule matches:** the picture is held to `-MaxChangedPercent` when that is given, otherwise to the strict
  default, no pixel 3 or more off.
- **Without the file:** nothing changes. `-MaxChangedPercent` judges every picture by `changedPercent`, and `bands` is
  only reported.

A picture that changed size fails whatever the rules say. A malformed file, an unknown key, a band outside 1-255 or a
rule without a `reason` stops the run before Godot starts, with `invalid-arguments`.

## What the run says

Each judged shot gets `compare.tolerance`:

- **`by`**: `rule`, `max-changed-percent` or `strict`.
- **`rule`**: `index` (1-based, in file order), `shot`, `method` and `device`; `null` when no rule matched.
- **`reason`**.
- **`bands`**: each band of the allowance with its `pixels`, `allowed` and `over`. This is the headroom: how close the
  picture came to each limit. Differences no band names show as `other 3+`.
- **`ok`** and **`failure`**.

A picture over its allowance fails the run with `shot-changed`. The message names the picture, the band, the count and
the rule with its reason, for example `swatches.png: 1 pixel(s) 3+ off, 0 allowed (no rule matches, so no pixel may be 3
or more off)`.

`shotTolerances` holds the file's path, the number of rules and `stale[]`. A rule is stale when it applies to this
run's method and device but its `shot` matches no picture in the `-Baseline` folder, as after a scene was renamed or
removed. It is a warning, not a failure. A rule for another renderer, or for a scene this run left out with `-Scene`, is
not stale: the folder still has that scene's picture.

## Why not art.json

`art.json` rejects keys it does not know, and its `tolerance` is already a CIEDE2000 distance for the palette check.
Rules about baselines belong with the baselines: a folder made on one machine carries its own rules, and moving or
deleting it takes them along.

## Not covered

GPU validation messages have their own allow-list, `HYPERDOT_IGNORE_ERRORS`, a single regular expression without
reasons. Its gap, messages with no VUID, is in [roadmap.md](roadmap.md).
