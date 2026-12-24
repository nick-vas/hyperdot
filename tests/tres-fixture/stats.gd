class_name EnemyStats
extends Resource
# Was "spead" until it was renamed to "speed"; bad.tres still has the old key.

@export var speed := 1.0
@export var health := 10
var armour: int = 1  # no longer exported: the file's value still reaches it
