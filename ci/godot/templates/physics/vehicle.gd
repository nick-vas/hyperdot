## A VehicleBody3D that stays on its wheels (#416). Add VehicleWheel3D children (front ones use_as_steering, driven ones
## use_as_traction) and a CollisionShape3D; +Z is forward. Set throttle, steer and braking from input each frame.
## What it fixes, measured in tests/Test-Physics.ps1 under GodotPhysics (Jolt rolled less in every case):
##   - wheel_roll_influence works backwards from what its name suggests: 1.0 rolled a car onto its roof in a 20 m/s turn,
##     0.5 leaned it 10 degrees, 0.1 (Godot's default) and 0 kept it flat; this keeps every wheel at roll_influence;
##   - a centre of mass below the body's middle (centre_drop) kept even a roll influence of 1.0 upright;
##   - steering eases in (steer_speed) and narrows with speed (steer_at_speed), so a full lock at speed cannot snap;
##   - a car on its side or roof for righting_time seconds, slower than 1 m/s, is put back on its wheels.
## Vehicle.cs is the C# twin. .agents/skills/physics/SKILL.md.
class_name Vehicle
extends VehicleBody3D

## Put back on its wheels.
signal righted

## Forward push in metres a second squared at full throttle (engine_force = mass * acceleration).
@export var acceleration := 6.0
## No push above this speed, metres a second.
@export var top_speed := 20.0
## Brake force per kilogram at full braking (Godot suggests 25 to 30 for a 1,000 kg car braking hard).
@export var brake_strength := 0.03
## Wheel angle at full lock, radians.
@export var max_steer := 0.45
## Radians a second the wheels turn towards the input.
@export var steer_speed := 2.0
## Share of max_steer left at top_speed.
@export var steer_at_speed := 0.4
## Metres the centre of mass sits below the body's origin.
@export var centre_drop := 0.3
## Given to every wheel's wheel_roll_influence on ready.
@export var roll_influence := 0.1
## Seconds upside down or on its side before it is righted; 0 or less never.
@export var righting_time := 2.0

## -1 to 1: reverse to full throttle.
var throttle := 0.0
## -1 to 1: right to left.
var steer := 0.0
## 0 to 1.
var braking := 0.0
var _upset := 0.0


func _ready() -> void:
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -centre_drop, 0)
	for child in get_children():
		if child is VehicleWheel3D:
			(child as VehicleWheel3D).wheel_roll_influence = roll_influence


func _physics_process(delta: float) -> void:
	var speed := linear_velocity.length()
	var reach := max_steer * lerpf(1.0, steer_at_speed, clampf(speed / top_speed, 0.0, 1.0))
	steering = move_toward(steering, clampf(steer, -1.0, 1.0) * reach, steer_speed * delta)
	engine_force = clampf(throttle, -1.0, 1.0) * acceleration * mass if speed < top_speed else 0.0
	brake = clampf(braking, 0.0, 1.0) * brake_strength * mass
	if righting_time <= 0.0:
		return
	if global_basis.y.y < 0.3 and speed < 1.0:
		_upset += delta
		if _upset >= righting_time:
			right()
	else:
		_upset = 0.0


## Back on its wheels where it is, facing where it faced, a metre up, still.
func right() -> void:
	var forward := global_basis.z
	forward.y = 0.0
	if forward.length() < 0.01:
		forward = Vector3.BACK
	global_transform = Transform3D(Basis.looking_at(-forward.normalized()), global_position + Vector3.UP)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_upset = 0.0
	righted.emit()
