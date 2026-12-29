# 0003. Score, lives and Pause are the only text during play

Status: Accepted
Date: 2026-10-05
Feature: F2
Autoloads: none

## Context

Playtesters who read a fuller HUD lost lives while reading it.

## Decision

While a run is on, the screen holds the score, the lives and the Pause button. No other text, number or gauge appears, in
those labels, beside them or over the field. Any other state is shown on the ship, the raiders or the background, by
colour, size or movement, or is heard.

## Consequences

New state needs an effect, not a label. The screens between runs may say as much as they like.

## Checks

Check: review
