## tests/Test-Physics.ps1 runs this headless with --fixed-fps 60, once per physics engine setting: the rigid body facts,
## vehicles, costs and the templates' behaviour the physics skill quotes, printed as one "PHYSICS {json}" line.
extends SceneTree

var _world: Node3D


func _initialize() -> void:
	var out := {}
	out["setting"] = ProjectSettings.get_setting("physics/3d/physics_engine", null)
	out["server_class"] = PhysicsServer3D.get_class()
	out["contacts"] = await _contacts()
	out["defaults"] = _defaults()
	out["sleep"] = await _sleep()
	out["ccd"] = await _ccd()
	out["layers"] = await _layers()
	var stiffness := {}
	for s in [5.88, 20.0, 40.0]:
		stiffness[str(s)] = await _car({"stiff": s})
	out["stiffness"] = stiffness
	var rolls := {}
	for r in [0.0, 0.05, 0.1, 0.2, 0.5, 1.0]:
		for steer in [0.15, 0.3]:
			rolls["%s_%s" % [r, steer]] = await _car({"steer": steer, "roll": r})
	out["roll"] = rolls
	out["low_turn"] = await _car({"steer": 0.3, "low": 0.3})
	out["low_gentle"] = await _car({"steer": 0.15, "low": 0.3})
	out["slip_turn"] = await _car({"steer": 0.3, "slip": 2.0})
	# The car on Godot's default suspension, its body on the ground, with roll influence 1: the engines part here.
	out["scrape_turn"] = await _car({"stiff": 5.88, "steer": 0.3, "roll": 1.0})
	out["heavy"] = {"1600": await _car({"mass": 1600.0}), "2500": await _car({"mass": 2500.0}), "3000": await _car({"mass": 3000.0})}
	out["vehicle"] = await _vehicle_template()
	out["cost"] = {"pile_100": await _pile(100), "pile_1600": await _pile(1600), "soft_16": await _soft(16), "soft_64": await _soft(64)}
	out["pool"] = await _pool()
	out["impacts"] = await _impacts()
	print("PHYSICS ", JSON.stringify(out))
	quit()


func _fresh() -> void:
	if _world != null:
		_world.free()
	_world = Node3D.new()
	root.add_child(_world)


func _ticks(n: int) -> void:
	for i in n:
		await physics_frame


func _box_shape(size: Vector3) -> CollisionShape3D:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	return shape


func _floor(size := 2000.0, layer := 1, mask := 1) -> StaticBody3D:
	var floor := StaticBody3D.new()
	floor.collision_layer = layer
	floor.collision_mask = mask
	floor.add_child(_box_shape(Vector3(size, 1, size)))
	floor.position = Vector3(0, -0.5, 0)
	_world.add_child(floor)
	return floor


func _defaults() -> Dictionary:
	var body := RigidBody3D.new()
	var wheel := VehicleWheel3D.new()
	var out := {"mass": body.mass, "gravity_scale": body.gravity_scale, "linear_damp": body.linear_damp, "angular_damp": body.angular_damp,
		"can_sleep": body.can_sleep, "continuous_cd": body.continuous_cd, "contact_monitor": body.contact_monitor, "max_contacts_reported": body.max_contacts_reported,
		"default_linear_damp": ProjectSettings.get_setting("physics/3d/default_linear_damp"), "default_angular_damp": ProjectSettings.get_setting("physics/3d/default_angular_damp"),
		"sleep_threshold_linear": ProjectSettings.get_setting("physics/3d/sleep_threshold_linear"), "sleep_threshold_angular": ProjectSettings.get_setting("physics/3d/sleep_threshold_angular"),
		"time_before_sleep": ProjectSettings.get_setting("physics/3d/time_before_sleep"), "ticks_per_second": ProjectSettings.get_setting("physics/common/physics_ticks_per_second"),
		"wheel_radius": wheel.wheel_radius, "wheel_rest_length": wheel.wheel_rest_length, "suspension_travel": wheel.suspension_travel, "suspension_stiffness": wheel.suspension_stiffness,
		"suspension_max_force": wheel.suspension_max_force, "damping_compression": wheel.damping_compression, "damping_relaxation": wheel.damping_relaxation,
		"wheel_friction_slip": wheel.wheel_friction_slip, "wheel_roll_influence": wheel.wheel_roll_influence}
	body.free()
	wheel.free()
	return out


## How many times body_entered fired as a box landed on a floor, with contact_monitor and max_contacts_reported.
func _contacts() -> Dictionary:
	var out := {}
	for case in [["off", false, 0], ["monitor_only", true, 0], ["reports_only", false, 4], ["both", true, 4]]:
		_fresh()
		_floor(10.0)
		var body := RigidBody3D.new()
		body.contact_monitor = case[1]
		body.max_contacts_reported = case[2]
		body.add_child(_box_shape(Vector3.ONE))
		body.position = Vector3(0, 2, 0)
		var entered := [0]
		body.body_entered.connect(func(_other: Node) -> void: entered[0] += 1)
		_world.add_child(body)
		await _ticks(90)
		out[case[0]] = entered[0]
	return out


## A 1 m box dropped from 2 m: where it rests and the tick it falls asleep.
func _sleep() -> Dictionary:
	_fresh()
	_floor()
	var body := RigidBody3D.new()
	body.add_child(_box_shape(Vector3.ONE))
	body.position = Vector3(0, 2, 0)
	_world.add_child(body)
	var asleep := -1
	for i in 240:
		await physics_frame
		if asleep < 0 and body.sleeping:
			asleep = i + 1
	return {"rest_y": snappedf(body.position.y, 0.001), "asleep_tick": asleep}


## A 5 cm ball at 60 and 300 m/s at a 10 cm wall 7.5 m away, with and without continuous collision detection.
func _ccd() -> Dictionary:
	var out := {}
	for speed in [60.0, 300.0]:
		for ccd in [false, true]:
			_fresh()
			var wall := StaticBody3D.new()
			wall.add_child(_box_shape(Vector3(4, 4, 0.1)))
			wall.position = Vector3(0, 0, -7.5)
			_world.add_child(wall)
			var ball := RigidBody3D.new()
			var shape := CollisionShape3D.new()
			var sphere := SphereShape3D.new()
			sphere.radius = 0.05
			shape.shape = sphere
			ball.add_child(shape)
			ball.gravity_scale = 0.0
			ball.continuous_cd = ccd
			_world.add_child(ball)
			ball.linear_velocity = Vector3(0, 0, -speed)
			await _ticks(30)
			out["%d_%s" % [speed, "ccd" if ccd else "plain"]] = "through" if ball.position.z < -7.6 else "stopped"
	return out


## Where a box dropped on a floor ends up, for each pairing of layers and masks.
func _layers() -> Dictionary:
	var out := {}
	for case in [["same", 1, 1, 1, 1], ["body_mask_only", 1, 2, 2, 0], ["floor_mask_only", 1, 0, 2, 1], ["neither", 1, 0, 2, 0]]:
		_fresh()
		_floor(10.0, case[3], case[4])
		var body := RigidBody3D.new()
		body.collision_layer = case[1]
		body.collision_mask = case[2]
		body.add_child(_box_shape(Vector3.ONE))
		body.position = Vector3(0, 2, 0)
		_world.add_child(body)
		await _ticks(90)
		out[case[0]] = "landed" if body.position.y > 0 else "fell"
	return out


## A 1,200 kg car (box 1.8 x 0.8 x 4.2, wheels of 0.35 m at x 0.8, y -0.3, z 1.4; +Z is forward: the front wheels steer,
## the rear ones drive) on a 2 km floor: 2 s to settle, then 15 s at 6 m/s² up to 20 m/s, steering from the fifth
## second. Options: mass, steer, roll, slip, stiff (suspension_stiffness, 40 unless given: Godot's 5.88 lets the body
## rest on the floor), low (metres the centre of mass drops), template (a Vehicle from vehicle.gd, which sets its wheels'
## stiffness and roll influence itself).
func _build_car(o: Dictionary) -> VehicleBody3D:
	_fresh()
	_floor()
	var template: bool = o.get("template", false)
	var car: VehicleBody3D = (load("res://vehicle.gd").new() as VehicleBody3D) if template else VehicleBody3D.new()
	car.mass = o.get("mass", 1200.0)
	car.add_child(_box_shape(Vector3(1.8, 0.8, 4.2)))
	if o.has("low"):
		car.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
		car.center_of_mass = Vector3(0, -float(o.low), 0)
	if template:
		for key in ["roll_influence", "stiffness", "steer_at_speed"]:
			if o.has(key):
				car.set(key, o[key])
	for x in [-0.8, 0.8]:
		for z in [-1.4, 1.4]:
			var w := VehicleWheel3D.new()
			w.position = Vector3(x, -0.3, z)
			w.wheel_radius = 0.35
			w.wheel_roll_influence = o.get("roll", 0.1)
			w.wheel_friction_slip = o.get("slip", 10.5)
			w.suspension_stiffness = o.get("stiff", 40.0)
			w.use_as_traction = z < 0
			w.use_as_steering = z > 0
			car.add_child(w)
	car.position = Vector3(0, 1.0, 0)
	car.contact_monitor = true
	car.max_contacts_reported = 4
	_world.add_child(car)
	return car


## Where the body rests (its middle; 0.4 is on the floor), the ticks its body touched the floor while driving, the most
## roll, the top speed and which way is up at the end.
func _car(o: Dictionary) -> Dictionary:
	var car := _build_car(o)
	await _ticks(120)
	var rest := car.position.y
	var roll := 0.0
	var top := 0.0
	var touched := 0
	for i in 900:
		car.engine_force = car.mass * 6.0 if car.linear_velocity.length() < 20.0 else 0.0
		car.steering = o.get("steer", 0.0) if i > 300 else 0.0
		await physics_frame
		if car.get_contact_count() > 0:
			touched += 1
		top = maxf(top, car.linear_velocity.length())
		roll = maxf(roll, absf(rad_to_deg(asin(clampf(car.global_basis.x.y, -1, 1)))))
	return {"rest": snappedf(rest, 0.01), "touched": touched, "roll": snappedf(roll, 0.1), "top": snappedf(top, 0.1), "up": snappedf(car.global_basis.y.y, 0.01)}


## vehicle.gd at full lock from the fifth second to the fifteenth, then rolling to a stop: as it is, without the
## narrowing (full lock at speed), with roll influence 1 and no narrowing, and on Godot's default stiffness; then one
## dropped on its roof, a straight run to top speed and full braking from it.
func _vehicle_template() -> Dictionary:
	var out := {}
	var cases := {"as_is": {}, "no_narrowing": {"steer_at_speed": 1.0}, "roll1": {"roll_influence": 1.0, "steer_at_speed": 1.0}, "soft": {"stiffness": 5.88}}
	for name in cases:
		var o: Dictionary = cases[name].duplicate()
		o["template"] = true
		var car := _build_car(o)
		var righted := [0]
		car.connect(&"righted", func() -> void: righted[0] += 1)
		await _ticks(120)
		var rest := car.position.y
		var roll := 0.0
		for i in 1200:
			car.set(&"throttle", 1.0 if i < 900 else 0.0)
			car.set(&"steer", -1.0 if i > 300 and i < 900 else 0.0)
			await physics_frame
			roll = maxf(roll, absf(rad_to_deg(asin(clampf(car.global_basis.x.y, -1, 1)))))
		out[name] = {"rest": snappedf(rest, 0.01), "roll": snappedf(roll, 0.1), "up": snappedf(car.global_basis.y.y, 0.01), "righted": righted[0]}
	# A heavy car: Godot's suspension_max_force, 6,000 N a wheel, cannot lift it; vehicle.gd raises it with the mass.
	var heavy := _build_car({"template": true, "mass": 3000.0})
	await _ticks(120)
	out["heavy"] = {"rest": snappedf(heavy.position.y, 0.01), "max_force": snappedf((heavy.get_child(1) as VehicleWheel3D).suspension_max_force, 1.0)}
	var upside := _build_car({"template": true})
	upside.rotate_z(PI)
	upside.position = Vector3(0, 1.5, 0)
	var turned := [-1]
	var tick := [0]
	upside.connect(&"righted", func() -> void: turned[0] = tick[0])
	for i in 300:
		tick[0] = i + 1
		await physics_frame
	out["upside_down"] = {"righted_tick": turned[0], "up": snappedf(upside.global_basis.y.y, 0.01)}
	var car := _build_car({"template": true})
	await _ticks(120)
	var top := 0.0
	for i in 900:
		car.set(&"throttle", 1.0)
		await physics_frame
		top = maxf(top, car.linear_velocity.length())
	car.set(&"throttle", 0.0)
	car.set(&"braking", 1.0)
	var from := car.global_position
	var stop_tick := -1
	for i in 900:
		await physics_frame
		if car.linear_velocity.length() < 0.5:
			stop_tick = i + 1
			break
	out["straight"] = {"top": snappedf(top, 0.1), "stop_m": snappedf((car.global_position - from).length(), 0.1), "stop_s": snappedf(stop_tick / 60.0, 0.01)}
	return out

## Milliseconds per tick for n half-metre boxes dropped in a heap, over 60 ticks after 10.
func _pile(n: int) -> float:
	_fresh()
	_floor()
	var side := int(ceil(sqrt(n)))
	for i in n:
		var body := RigidBody3D.new()
		body.add_child(_box_shape(Vector3(0.5, 0.5, 0.5)))
		body.position = Vector3((i % side) * 0.6, 1.0 + (i / side % 4) * 0.6, (i / side) * 0.15)
		_world.add_child(body)
	await _ticks(10)
	var t := Time.get_ticks_usec()
	await _ticks(60)
	return snappedf((Time.get_ticks_usec() - t) / 60000.0, 0.01)


## Milliseconds per tick for a 2 m SoftBody3D cloth of div x div quads falling on the floor.
func _soft(div: int) -> float:
	_fresh()
	_floor()
	var soft := SoftBody3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(2, 2)
	plane.subdivide_width = div
	plane.subdivide_depth = div
	soft.mesh = plane
	soft.position = Vector3(0, 1, 0)
	_world.add_child(soft)
	await _ticks(10)
	var t := Time.get_ticks_usec()
	await _ticks(60)
	return snappedf((Time.get_ticks_usec() - t) / 60000.0, 0.01)


## debris_pool.gd: 20 spawns into 8 pieces, then their end, then a shattered box.
func _pool() -> Dictionary:
	_fresh()
	_floor()
	var pool: Node3D = load("res://debris_pool.gd").new()
	pool.set(&"capacity", 8)
	pool.set(&"lifetime", 2.0)
	_world.add_child(pool)
	var recycled := [0]
	pool.connect(&"recycled", func(_b: RigidBody3D) -> void: recycled[0] += 1)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.3, 0.3, 0.3)
	var shape := BoxShape3D.new()
	shape.size = mesh.size
	var first: RigidBody3D = null
	for i in 20:
		var body: RigidBody3D = pool.call(&"spawn", mesh, shape, Transform3D(Basis.IDENTITY, Vector3(i * 0.5, 1, 0)), Vector3(0, 2, 0))
		if i == 0:
			first = body
		await physics_frame
	var out := {"active": pool.call(&"active_count"), "recycled_early": recycled[0], "children": pool.get_child_count()}
	# The first spawn's body was taken again by the 9th and 17th spawns: it sits where the 17th put it.
	out["first_reused_x"] = snappedf(first.global_position.x, 0.1)
	# 100 ticks after the 17th spawn: 1.67 s of a 2 s life, a third of the way into the last half second.
	await _ticks(96)
	out["shrinking"] = snappedf(((first.get_child(0) as Node3D).scale.x), 0.01)
	await _ticks(30)
	out["active_after_life"] = pool.call(&"active_count")
	out["parked_frozen"] = first.freeze and not first.visible and first.collision_layer == 0

	# Shatter: a 1 m box cut into eight cells, hit from below one corner.
	var cut := Node3D.new()
	var cell_mesh := BoxMesh.new()
	cell_mesh.size = Vector3(0.5, 0.5, 0.5)
	for x in [-0.25, 0.25]:
		for y in [-0.25, 0.25]:
			for z in [-0.25, 0.25]:
				var cell := MeshInstance3D.new()
				cell.mesh = cell_mesh
				cell.position = Vector3(x, y, z)
				cut.add_child(cell)
				cell.owner = cut
	var pieces := PackedScene.new()
	pieces.pack(cut)
	cut.free()
	var whole := StaticBody3D.new()
	whole.add_child(_box_shape(Vector3.ONE))
	whole.position = Vector3(0, 3, 0)
	_world.add_child(whole)
	pool.set(&"lifetime", 5.0)
	var thrown: int = pool.call(&"shatter", whole, pieces, Vector3(-1, 2, -1), 4.0)
	await physics_frame
	var spread := 0.0
	for body in pool.get_children():
		if (body as RigidBody3D).visible:
			spread = maxf(spread, (body as RigidBody3D).linear_velocity.length())
	out["shatter"] = {"thrown": thrown, "active": pool.call(&"active_count"), "whole_hidden": not whole.visible and whole.collision_layer == 0, "speed": snappedf(spread, 0.1)}
	await _ticks(150)
	var resting := 0
	for body in pool.get_children():
		if (body as RigidBody3D).visible and absf((body as RigidBody3D).global_position.y - 0.25) < 0.05:
			resting += 1
	out["shatter"]["on_floor"] = resting

	# The same cut on a box scaled 2: 1 m pieces, the scale on their meshes, the bodies unscaled, resting at 0.5 m.
	pool.free()
	pool = load("res://debris_pool.gd").new()
	pool.set(&"capacity", 8)
	pool.set(&"lifetime", 10.0)
	_world.add_child(pool)
	var big := StaticBody3D.new()
	big.add_child(_box_shape(Vector3.ONE))
	big.position = Vector3(20, 3, 0)
	big.scale = Vector3(2, 2, 2)
	_world.add_child(big)
	pool.call(&"shatter", big, pieces, Vector3(20, 0, 0), 1.0)
	await _ticks(180)
	var heights := []
	var body_scale := 0.0
	var mesh_scale := 0.0
	for body: RigidBody3D in pool.get_children():
		heights.append(snappedf(body.global_position.y, 0.05))
		body_scale = maxf(body_scale, body.global_basis.get_scale().x)
		mesh_scale = maxf(mesh_scale, (body.get_child(0) as Node3D).scale.x)
	heights.sort()
	out["scaled"] = {"lowest": heights[0], "highest": heights[-1], "body_scale": snappedf(body_scale, 0.01), "mesh_scale": snappedf(mesh_scale, 0.01)}

	# Two pieces dropped one above the other: debris (layer 4, mask 1) does not collide with debris.
	pool.free()
	pool = load("res://debris_pool.gd").new()
	pool.set(&"capacity", 2)
	_world.add_child(pool)
	pool.call(&"spawn", mesh, shape, Transform3D(Basis.IDENTITY, Vector3(40, 0.5, 0)))
	pool.call(&"spawn", mesh, shape, Transform3D(Basis.IDENTITY, Vector3(40, 1.5, 0)))
	await _ticks(120)
	var ys := []
	for body: RigidBody3D in pool.get_children():
		ys.append(snappedf(body.global_position.y, 0.01))
	out["stacked"] = ys
	return out


## impacts.gd with footsteps.gd: the surface each hit finds, and the caps.
func _impacts() -> Dictionary:
	_fresh()
	var impacts: Node3D = load("res://impacts.gd").new()
	_world.add_child(impacts)
	var burst := CPUParticles3D.new()
	burst.amount = 4
	burst.lifetime = 0.2
	var burst_scene := PackedScene.new()
	burst_scene.pack(burst)
	burst.free()
	var tex := GradientTexture2D.new()
	var noise := AudioStreamGenerator.new()
	# Typed, as the template's exports are: set() with an untyped Dictionary leaves a typed one empty, silently.
	var particles: Dictionary[StringName, PackedScene] = {&"metal": burst_scene, &"default": burst_scene}
	var decals: Dictionary[StringName, Texture2D] = {&"metal": tex, &"wood": tex}
	var sounds: Dictionary[StringName, AudioStream] = {&"metal": noise, &"wood": noise, &"stone": noise, &"default": noise}
	impacts.set(&"particles", particles)
	impacts.set(&"decals", decals)
	impacts.set(&"sounds", sounds)
	impacts.set(&"max_decals", 4)
	impacts.set(&"max_voices", 3)
	impacts.set(&"max_bursts", 5)
	var metal := StaticBody3D.new()
	metal.set_meta(&"surface", &"metal")
	var wood := StaticBody3D.new()
	wood.add_to_group(&"wood")
	var stone := StaticBody3D.new()
	var mat := PhysicsMaterial.new()
	mat.resource_name = "stone"
	stone.physics_material_override = mat
	for body in [metal, wood, stone]:
		_world.add_child(body)
	var out := {"metal": impacts.call(&"hit", metal, Vector3.ZERO, Vector3.UP), "wood": impacts.call(&"hit", wood, Vector3.ZERO, Vector3.UP),
		"stone": impacts.call(&"hit", stone, Vector3.ZERO, Vector3.UP)}
	for i in 20:
		impacts.call(&"hit", metal, Vector3(i, 0, 0), Vector3.BACK)
	out["bursts"] = impacts.call(&"burst_count")
	out["decals"] = impacts.call(&"decal_count")
	out["voices"] = impacts.call(&"voice_count")
	var decal := impacts.get_children().filter(func(n: Node) -> bool: return n is Decal)[0] as Decal
	out["decal_down"] = snappedf(-decal.global_basis.y.dot(Vector3.FORWARD), 0.01)
	await _ticks(60)
	out["bursts_later"] = impacts.call(&"burst_count")
	# Caps of 0 turn decals and sound off.
	var quiet: Node3D = load("res://impacts.gd").new()
	quiet.set(&"decals", decals)
	quiet.set(&"sounds", sounds)
	quiet.set(&"max_decals", 0)
	quiet.set(&"max_voices", 0)
	_world.add_child(quiet)
	out["off"] = {"surface": quiet.call(&"hit", metal, Vector3.ZERO, Vector3.UP), "decals": quiet.call(&"decal_count"), "voices": quiet.call(&"voice_count")}
	return out
