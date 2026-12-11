# bench -Expect's 3D scene. The camera looks down -Z; --wigs=<n> puts n wigs (group "wig") in front of it, 2 by default,
# and one more wig for each way of being there but not drawn: behind the camera, hidden, fully see-through, shadow-only,
# beyond its visibility range, and on a layer the camera does not draw. "crowd" has a member drawn through its child mesh,
# one whose only mesh is hidden, one whose mesh is hidden beside a light and a screen notifier (which draw nothing), and an
# empty MultiMeshInstance3D: 1 drawn of 4. The game's own count is the "fixture/wigs" monitor. --hide-after=<s> hides the wigs
# in view that many seconds after _ready, so only part of the run has them.
extends Node3D

var wigs := 2
var hide_after := -1.0
var _shown: Array[Node3D] = []
var _age := 0.0


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--wigs="):
			wigs = int(arg.trim_prefix("--wigs="))
		elif arg.begins_with("--hide-after="):
			hide_after = float(arg.trim_prefix("--hide-after="))
	var camera := Camera3D.new()
	camera.cull_mask = 1
	add_child(camera)
	camera.make_current()
	for i in wigs:
		_shown.append(_wig(Vector3(i * 0.6 - wigs * 0.3, 0.0, -5.0)))
	_wig(Vector3(0.0, 0.0, 5.0))
	_wig(Vector3(0.0, 0.5, -5.0)).visible = false
	_wig(Vector3(0.0, -0.5, -5.0)).transparency = 1.0
	_wig(Vector3(0.5, 0.5, -5.0)).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	_wig(Vector3(0.0, 0.0, -30.0)).visibility_range_end = 20.0
	_wig(Vector3(-0.5, 0.5, -5.0)).layers = 2
	for hidden in [false, true]:
		var member := Node3D.new()
		member.add_to_group("crowd")
		member.position = Vector3(1.0 if hidden else -1.0, -1.0, -6.0)
		var body := MeshInstance3D.new()
		body.mesh = BoxMesh.new()
		body.visible = not hidden
		member.add_child(body)
		add_child(member)
	var lit := Node3D.new()
	lit.add_to_group("crowd")
	lit.position = Vector3(0.0, 1.0, -6.0)
	lit.add_child(OmniLight3D.new())
	lit.add_child(VisibleOnScreenNotifier3D.new())
	var unlit_body := MeshInstance3D.new()
	unlit_body.mesh = BoxMesh.new()
	unlit_body.visible = false
	lit.add_child(unlit_body)
	add_child(lit)
	var empty := MultiMeshInstance3D.new()
	empty.add_to_group("crowd")
	empty.position = Vector3(0.0, -1.0, -6.0)
	add_child(empty)
	Performance.add_custom_monitor("fixture/wigs", func() -> int: return _shown.filter(func(w: Node3D) -> bool: return w.visible).size())


func _process(delta: float) -> void:
	_age += delta
	if hide_after >= 0.0 and _age >= hide_after:
		for wig in _shown:
			wig.visible = false


func _wig(where: Vector3) -> MeshInstance3D:
	var wig := MeshInstance3D.new()
	wig.mesh = BoxMesh.new()
	(wig.mesh as BoxMesh).size = Vector3(0.3, 0.3, 0.3)
	wig.position = where
	wig.add_to_group("wig")
	add_child(wig)
	return wig
