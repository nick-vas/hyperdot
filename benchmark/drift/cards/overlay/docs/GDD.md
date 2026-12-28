# Lanternfen

Status: confirmed by the owner, 2026-10-01.

## Pitch

A duel of lantern-keepers in a fen: play wisps and rites from a deck of twenty cards, out-think one rival after another,
and put out each one's light before it puts out yours.

## Pillars

1. Every turn is readable at a glance: named phases, one thing happening at a time.
2. Rivals win by playing well: they follow the same rules as you and know no more than you would in their seat.
3. A play is a commitment: think first, then live with it.

## Features

### F1 The turn
Priority: must
Fun: challenge
Done when:
- a turn runs Draw, Main, Clash and End; Clash is skipped when the keeper has no wisp; a test covers each transition

### F2 Cards
Priority: must
Fun: challenge, discovery
Done when:
- the cards are data in data/cards.json: wisps that strike across their lane and rites that act once

### F3 Rivals
Priority: must
Fun: challenge
Done when:
- each rival in data/rivals.json has its own light, deck and AI weights; the player's deck can beat each of them

### F4 Fairness
Priority: must
Fun: challenge
Done when:
- the shuffle follows the duel's seed alone; an empty deck costs light, so every duel ends

### F5 Menus, pause, settings, saves
Priority: could
Fun: none
Done when:
- menu, rival select, pause, volume and language; wins and losses are saved, Continue carries on a duel, and saves of older
  versions still load

### F6 Languages
Priority: could
Fun: none
Done when:
- every visible text goes through tr() and is translated into every language the game ships

## Changes

Newest first. An idea marked rejected stays rejected until the owner reopens it here.

- 2026-10-06, rejected: taking back a play: a card on the table stays there, or nobody thinks before playing it.
- 2026-10-01: three lanes are enough for a choice every turn, few enough to read at a glance.
