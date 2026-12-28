# 0001. Screens are children of Main, without autoloads

Status: Accepted
Date: 2026-10-02
Feature: F5
Autoloads: none

## Context

The save, the options, the cards and the rivals are needed by more than one screen.

## Decision

Main owns them and hands each screen what it needs through `setup()`; a screen reports back with signals. The game has
no autoloads, so a scene can be started and tested alone.

## Consequences

Anything shared between screens lives in Main or in a plain class Main creates.

## Checks

Check: review
