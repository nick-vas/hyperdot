## Rillwake's water behind the kit's WaterWaves, so buoyancy.gd floats a body on it: height_at() reads the simulated
## water, current_at() is what carries the body along. Falls back to the kit's waves where the solver cannot start
## (Compatibility, --headless).
class_name FlowingWater
extends WaterWaves

const SOLVER := preload("res://addons/regatta_water/shallow_water.glsl")

@export var cells := Vector2i(96, 48)
@export var cell := Vector2(0.25, 0.25)   ## Metres.
@export var max_depth := 1.5              ## Bounds for the time step: the solver does not measure them.
@export var max_speed := 6.0

var solver := ShallowWater.new()
var bed := PackedFloat32Array()           ## Four floats a cell: height, Manning n, two feeds.
var water := PackedFloat32Array()         ## Depth, depth times speed along, across, foam.
var _sample := RegattaSample.new()


## Where the grid's corner is, in the world. Columns run along +X, rows along +Z.
@export var origin := Vector3.ZERO


func begin(bed_map: PackedFloat32Array, state: PackedFloat32Array) -> bool:
	bed = bed_map
	water = state
	if not solver.start(cells.x, cells.y, SOLVER):
		push_warning("FlowingWater: no compute shader here, so the kit's waves are used")
		return false
	var aux := PackedFloat32Array()
	aux.resize(bed.size())
	solver.set_maps(bed, aux)
	solver.set_water(state)
	return true


func _physics_process(delta: float) -> void:
	if solver.is_running():
		var steps := ShallowWater.substeps(cell, delta, max_depth, max_speed)
		water = solver.step(ShallowWater.parameters(cell, delta / steps), steps).to_float32_array()


func height_at(x: float, z: float) -> float:
	if not solver.is_running():
		return super.height_at(x, z)
	_sample.read(water, bed, cells, cell, Vector2(x - origin.x, z - origin.z))
	return origin.y + _sample.surface_y


## The water's speed at a world point, metres a second.
func current_at(x: float, z: float) -> Vector3:
	if not solver.is_running():
		return Vector3.ZERO
	_sample.read(water, bed, cells, cell, Vector2(x - origin.x, z - origin.z))
	return Vector3(_sample.current.x, 0.0, _sample.current.y)


func _exit_tree() -> void:
	solver.stop()
