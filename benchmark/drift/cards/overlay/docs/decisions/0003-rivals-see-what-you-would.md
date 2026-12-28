# 0003. A rival knows only what a player in its seat could

Status: Accepted
Date: 2026-10-03
Feature: F3
Autoloads: none

## Context

The AI runs in the same process as the duel and could read everything in it.

## Decision

The AI decides from its own hand, both rows, both lights, both discard piles, how many cards the other keeper holds, and which
cards the other's deck started with. It never uses which cards are in the other keeper's hand, or the order of a deck.

## Consequences

Swapping a card of the player's hand for one still in the deck never changes what a rival plays.

## Checks

Check: review
