# 0002. A seed replays a run exactly

Status: Accepted
Date: 2026-10-02
Feature: F4
Autoloads: none

## Context

A bug report carries the run's seed, and two players compare runs of the same seed.

## Decision

The game runs at a fixed 60 ticks, and every random choice in it comes from the one generator that `--seed` seeds. Nothing
in play reads the clock or Godot's global random functions.

## Consequences

The same seed and the same input give the same run, enemy for enemy.

## Checks

Check: review
