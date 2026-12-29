# 0002. Rivals follow the player's rules

Status: Accepted
Date: 2026-10-03
Feature: F3
Autoloads: none

## Context

A rival can be made harder by cheating or by playing better. Playtesters forgave a hard rival and never a cheating one.

## Decision

A rival gets the same kindling each turn, draws the same number of cards and pays the same costs as the player. What makes a
rival harder is its row in `data/rivals.json`: its light, its deck (legal like the player's) and its AI's weights.

## Consequences

`Duel` treats both seats alike and never asks which rival sits there.

## Checks

Check: review
