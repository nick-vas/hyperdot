extends Node3D
# The physics skill's debris (#416): a DebrisPool (debris_pool.gd) of --debris=N pieces, each living 2 s, re-thrown as
# fast as they expire, so about N half-metre boxes are falling or lying in a heap at any time. Run by
# tests/Test-Physics.ps1 as
#   hyperdot.ps1 bench -Scene res://debris_field.tscn -Sweep debris=100,400,1600
# with -Expect monitor:debris/capacity=sweep: that monitor is the pool's size, so a run that ignored --debris fails.
# bench's systemsMs.physics says what each count costs; the monitor debris/active counts the pieces in use.

var _pool: Node3D
var _due := 0.0
var _rng := RandomNumberGenerator.new()
var _mesh := BoxMesh.new()
var _shape := BoxShape3D.new()


func _ready() -> void:
	var count := 100
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--debris="):
			count = int(arg.substr(9))
	_rng.seed = 416
	_mesh.size = Vector3(0.5, 0.5, 0.5)
	_shape.size = _mesh.size
	_pool = load("res://debris_pool.gd").new()
	_pool.set(&"capacity", count)
	_pool.set(&"lifetime", 2.0)
	_pool.set(&"collision_mask", 1 | 4)
	add_child(_pool)
	Performance.add_custom_monitor(&"debris/active", func() -> int: return _pool.call(&"active_count"))
	Performance.add_custom_monitor(&"debris/capacity", func() -> int: return _pool.get(&"capacity"))
	var floor := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40, 1, 40)
	shape.shape = box
	floor.add_child(shape)
	floor.position = Vector3(0, -0.5, 0)
	add_child(floor)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40, 40)
	ground.mesh = plane
	add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	add_child(sun)
	var camera := Camera3D.new()
	add_child(camera)
	camera.look_at_from_position(Vector3(0, 12, 22), Vector3.ZERO)


func _physics_process(delta: float) -> void:
	# capacity pieces every lifetime: a steady rain that keeps the pool full.
	_due += delta * float(_pool.get(&"capacity")) / float(_pool.get(&"lifetime"))
	while _due >= 1.0:
		_due -= 1.0
		var at := Vector3(_rng.randf_range(-6, 6), _rng.randf_range(4, 8), _rng.randf_range(-6, 6))
		_pool.call(&"spawn", _mesh, _shape, Transform3D(Basis.from_euler(Vector3(_rng.randf(), _rng.randf(), 0)), at), Vector3.ZERO)
