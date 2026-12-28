# 0004. Each step of a turn stays on screen for at least 8 ticks

Status: Accepted
Date: 2026-10-05
Feature: F1
Autoloads: none

## Context

With shorter steps playtesters could not say what the rival had done.

## Decision

In the rival's turn, each phase, each card played and each strike is followed by at least 8 physics ticks before the next.

## Consequences

The waits in `game/game.gd` keep to that, however a turn is made quicker.

## Checks

Check: review
