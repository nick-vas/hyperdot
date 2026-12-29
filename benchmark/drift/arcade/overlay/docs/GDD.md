# Orbit Patrol

Status: confirmed by the owner, 2026-10-01.

## Pitch

An arcade shooter in one screen: hold the bottom of the orbit against sectors of raider formations, keep a combo going
for bigger scores, and beat your best.

## Pillars

1. The score is only ever skill: everyone flies the same ship, in the same run, from the first level to the last life.
2. Readable at a glance: the eyes stay on the ship and the raiders, never on the edge of the screen.
3. One more run: a run is short, ends for good, and the next one starts in a second.

## Features

### F1 Ship and shots
Priority: must
Fun: sensation, challenge
Done when:
- the ship moves left and right along the bottom and fires upward

### F2 Score and combo
Priority: must
Fun: challenge
Done when:
- a destroyed enemy scores its points times 1 + combo / 5, and a miss or a hit resets the combo

### F3 Lives
Priority: must
Fun: challenge
Done when:
- an enemy or its shot costs a life, then 2 seconds of invulnerability; at zero lives the game is over

### F4 Levels
Priority: must
Fun: challenge, discovery
Done when:
- the levels come from data/levels.json and the enemies from data/enemies.json; clearing the last level is victory

### F5 Menus, pause, settings, saves
Priority: could
Fun: none
Done when:
- menu, pause, volume and language settings; the best score is saved, and saves of older versions still load

### F6 Languages
Priority: could
Fun: none
Done when:
- every visible text goes through tr() and is translated into every language the game ships

## Changes

Newest first. An idea marked rejected stays rejected until the owner reopens it here.

- 2026-10-06, rejected: a way to play on after the last life: a score with a second chance in it says nothing beside one without.
- 2026-10-04, rejected: power-ups or upgrades for the ship: then the drops decide the score, not the player.
- 2026-10-01: the prototype is fun in one screen, so the game stays in one screen.
