# A scene that draws a material the first time 2 seconds after it starts: under Forward+ and Mobile its pipelines compile
# then, a first-use hitch. bench (#419) must count those pipelines in the measured run, on the hitch that frame made, and
# the scene's own pipelines in its load and warm-up. Each physics tick costs 3 ms, which systemsMs.physicsTick must show.
extends Node3D

const AFTER_SECONDS := 2.0
const PHYSICS_USEC := 3000

var _elapsed := 0.0
var _shown := false


func _process(delta: float) -> void:
	_elapsed += delta
	if _shown or _elapsed < AFTER_SECONDS:
		return
	_shown = true
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = "shader_type spatial;\nvoid fragment() { ALBEDO = vec3(0.5 + 0.5 * sin(TIME), 0.3, 0.2); }\n"
	box.material_override = material
	add_child(box)


func _physics_process(_delta: float) -> void:
	OS.delay_usec(PHYSICS_USEC)
