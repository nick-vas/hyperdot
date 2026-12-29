# What balance_sim.gd asks of a game. Extend it in res://tools/balance/<game>_rules.gd and call the game's own rule code.
extends RefCounted

const Luck := preload("luck.gd")


## A new game; `settings` is the scenario's "set". Refuse a key you do not
## know with push_error(), which stops the run: the simulation cannot tell.
func start(_settings: Dictionary, _luck: Luck) -> Variant:
	return {}


## What can be done now; never empty while the game goes on.
func actions(_state: Variant) -> Array:
	return []


func act(_state: Variant, _action: Variant, _luck: Luck) -> void:
	pass


## "" while the game goes on, then "win", "lose" or another word of the game's own ("draw").
func result(_state: Variant) -> String:
	return "lose"


## Numbers to keep from a finished game: health left, gold, seconds of play. "turns" is counted for you.
func metrics(_state: Variant) -> Dictionary:
	return {}


## The bot of that name: func(state, actions: Array, luck) -> action.
func bot(_name: String) -> Callable:
	return anything


func anything(_state: Variant, possible: Array, luck: Luck) -> Variant:
	return possible[luck.below(possible.size())]
