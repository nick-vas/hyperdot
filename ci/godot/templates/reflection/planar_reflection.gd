## Planar reflection (#408): a second camera, mirrored in a horizontal plane, renders into a SubViewport every frame,
## and the plane's planar_reflection.gdshader samples that picture where the plane is on screen. Copied from the kit's
## templates/reflection; PlanarReflection.cs is its C# twin. tests/Test-Shadows.ps1 checks it draws the mirror image in
## the right place under Forward+, Mobile and Compatibility, and what it costs.
##
## Put the reflecting plane on a render layer of its own and leave that layer out of reflect_layers, or the mirrored
## camera draws the plane over everything. Godot's Camera3D has no oblique near plane, so what is under the plane can
## show in the reflection: keep the plane's underside empty, or the scene's floor above it.
class_name PlanarReflection
extends Node3D

## The camera whose view is mirrored; the viewport's current 3D camera when unset.
@export var main_camera: Camera3D
## The reflecting plane: a horizontal mesh whose material is a ShaderMaterial with planar_reflection.gdshader.
@export var mirror: MeshInstance3D
## What the mirrored camera draws.
@export_flags_3d_render var reflect_layers := 1
## The reflection's size against the screen: 0.5 renders a quarter of the pixels.
@export_range(0.25, 1.0) var resolution_scale := 0.5

var viewport: SubViewport
var mirror_camera: Camera3D


func _init() -> void:
	# After the camera's own controller has moved it this frame (process_priority 0 by default), or the reflection lags
	# a frame behind.
	process_priority = 100


func _ready() -> void:
	viewport = SubViewport.new()
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	mirror_camera = Camera3D.new()
	viewport.add_child(mirror_camera)
	if mirror == null:
		push_warning("PlanarReflection %s: set mirror to the reflecting MeshInstance3D" % get_path())
		set_process(false)
		return
	var material := mirror.get_active_material(0) as ShaderMaterial
	if material == null:
		push_warning("PlanarReflection %s: %s needs a ShaderMaterial with planar_reflection.gdshader" % [get_path(), mirror.name])
		set_process(false)
		return
	material.set_shader_parameter("reflection", viewport.get_texture())
	sync()


func _process(_delta: float) -> void:
	sync()


## Follows the main camera: the same lens, mirrored in the plane, at the screen's shape.
func sync() -> void:
	var camera := main_camera if main_camera else get_viewport().get_camera_3d()
	if camera == null or mirror == null or mirror_camera == null:
		return
	var screen := get_viewport().get_visible_rect().size
	viewport.size = Vector2i(maxi(1, int(screen.x * resolution_scale)), maxi(1, int(screen.y * resolution_scale)))
	mirror_camera.cull_mask = reflect_layers
	mirror_camera.projection = camera.projection
	mirror_camera.fov = camera.fov
	mirror_camera.size = camera.size
	mirror_camera.near = camera.near
	mirror_camera.far = camera.far
	mirror_camera.keep_aspect = camera.keep_aspect
	mirror_camera.h_offset = camera.h_offset
	mirror_camera.v_offset = camera.v_offset
	mirror_camera.environment = _mirror_environment(camera)
	# The SubViewport shares the scene's World3D, so without attributes of its own the mirror takes the WorldEnvironment's
	# exposure. Forward+ and Mobile expose the floor's emission again, so the mirror draws unexposed there; Compatibility
	# does not, so there it keeps the scene's (tests/Test-Shadows.ps1 measures both).
	mirror_camera.attributes = null if _compatibility else _neutral_exposure
	mirror_camera.global_transform = reflect(camera.global_transform, mirror.global_position.y)


# The grade the main camera applies to the whole frame, the reflection included: the mirror leaves it out.
const GRADE := [&"tonemap_mode", &"tonemap_exposure", &"tonemap_white", &"glow_enabled", &"adjustment_enabled"]

var _graded: Environment
var _graded_from: Environment
var _copied: Array[StringName] = []
var _neutral_exposure := CameraAttributesPractical.new()
var _compatibility := RenderingServer.get_current_rendering_method() == "gl_compatibility"


# The picture the floor shows is tonemapped and glows again by the main camera: the mirror draws with the scene's
# Environment but linear tonemapping and no glow, so the grade applies once. Copied every frame, so a change made at run
# time (a time of day moving the sky, the fog or the ambient light) reaches the reflection.
func _mirror_environment(camera: Camera3D) -> Environment:
	var source := camera.environment
	if source == null and camera.get_world_3d() != null:
		source = camera.get_world_3d().environment
	if source == null:
		return null
	if source != _graded_from:
		_graded_from = source
		_graded = Environment.new()
		_copied.clear()
		for property in source.get_property_list():
			var key: StringName = property["name"]
			if int(property["usage"]) & PROPERTY_USAGE_STORAGE and key not in GRADE and key != &"script" and not String(key).begins_with("resource_"):
				_copied.append(key)
	for key in _copied:
		_graded.set(key, source.get(key))
	return _graded

## A camera transform mirrored in the plane y = height. Mirroring flips the basis to left-handed; negating X makes it
## right-handed again, which mirrors the picture left to right (the shader flips it back).
static func reflect(view: Transform3D, height: float) -> Transform3D:
	var x := view.basis.x
	var y := view.basis.y
	var z := view.basis.z
	var turned := Basis(Vector3(-x.x, x.y, -x.z), Vector3(y.x, -y.y, y.z), Vector3(z.x, -z.y, z.z))
	return Transform3D(turned, Vector3(view.origin.x, 2.0 * height - view.origin.y, view.origin.z))
