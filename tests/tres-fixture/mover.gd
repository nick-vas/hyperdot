class_name TresMover
extends Node2D
# "max_speed" was called "speed" until it was renamed; the bad_*.tscn scenes still have the old key.

@export var max_speed := 5.0
@export var stats: EnemyStats
@export var target: Node
@export_multiline var notes := ""
var plain := 1  # no longer exported: the scene's value still reaches it
var leader: Node  # the same, saved as a path
