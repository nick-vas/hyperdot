# {{NUMBER}}. {{TITLE}}

Status: Proposed
Date: {{DATE}}
Feature: {{FEATURE}}
Autoloads: none

<!-- Autoloads: every autoload this decision allows, by name (Shop, Music), or none. Only the owner sets Status: Accepted.
     Once it is accepted, a change to this text is shown to the owner; to change the decision, write a new one. -->

## Context

What the game needs and what makes it hard: the forces, in a few sentences, with the files involved.

## Options

1. **Option A.** How it works in this project, which pattern it is (patterns), what it costs.
2. **Option B.** ...

## Decision

The option chosen, and why it wins here.

## Consequences

What becomes easier, what becomes harder, what must now stay true.

## Checks

What keeps the decision, one `Check:` line each: `GDD:F<n>` (a tagged test), a `.flow.json` file, `architecture <rule>` (set to
error in architecture.json) or `review` (only a person can tell). `status` warns about one that names nothing.

Check:
