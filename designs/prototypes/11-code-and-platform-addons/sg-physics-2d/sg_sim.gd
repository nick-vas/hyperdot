# SG Physics 2D bodies as a simulation SyncTest can check: every saved value is an int.
class_name SgSim
extends RefCounted

const ONE := 65536
var bodies: Array[Node2D] = []
var vel: Array = []            # [x, y] per body, fixed point
var fault := ""                # "" | "no_sync" | "no_velocity": the two usual mistakes, for the negative controls
var hits := 0                  # not state: only shows that the run had collisions
var _fixed: Object = Engine.get_singleton("SGFixed")

func _init(parent: Node, count: int) -> void:
	for i in count:
		var body: Node2D = ClassDB.instantiate("SGCharacterBody2D")
		var shape: Node2D = ClassDB.instantiate("SGCollisionShape2D")
		var circle: Resource = ClassDB.instantiate("SGCircleShape2D")
		circle.radius = 8 * ONE
		shape.shape = circle
		body.add_child(shape)
		parent.add_child(body)
		body.fixed_position_x = (i % 10) * 30 * ONE
		body.fixed_position_y = (i / 10) * 30 * ONE
		body.sync_to_physics_engine()
		bodies.append(body)
		vel.append([((i * 7) % 5 - 2) * ONE, ((i * 11) % 7 - 3) * ONE])

func step(input: int) -> void:
	vel[0][0] = input * ONE                                   # body 0 is the player
	for i in bodies.size():
		var hit: Object = bodies[i].move_and_collide(_fixed.vector2(vel[i][0], vel[i][1]))
		if hit:
			hits += 1
			vel[i] = [-vel[i][0], -vel[i][1]]

func save() -> Dictionary:
	var pos := []
	for b in bodies:
		pos.append([b.fixed_position_x, b.fixed_position_y])
	return {"pos": pos} if fault == "no_velocity" else {"pos": pos, "vel": vel.duplicate(true)}

func load_state(s: Dictionary) -> void:
	if s.has("vel"):
		vel = s.vel
	for i in bodies.size():
		bodies[i].fixed_position_x = s.pos[i][0]
		bodies[i].fixed_position_y = s.pos[i][1]
		if fault != "no_sync":
			bodies[i].sync_to_physics_engine()                # the engine keeps its own copy of the position
