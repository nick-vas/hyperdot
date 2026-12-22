extends Control
# The floor of the shot -Options self-test (tests/Test-ShotOptions.ps1): --floor=<option> picks its colour, size or group.
# The monitor floor/option reads the option's place in COLOURS (dark 0, mid 1, light 2), for -Expect (#482).

const COLOURS := {
	"dark": Color("#3A3633"), "mid": Color("#6B6661"), "light": Color("#9C958E"),
	"near": Color("#6E6964"), "shadow": Color("#0A0909"), "pink": Color("#FF00FF"),
}

@export var default_floor := "mid"


func _ready() -> void:
	var option := default_floor
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--floor="):
			option = arg.trim_prefix("--floor=")
	var floor_rect := $Floor as ColorRect
	floor_rect.color = COLOURS.get(option, COLOURS["mid"])
	if option == "small":
		floor_rect.size = Vector2(16, 12)
	elif option == "none":
		floor_rect.remove_from_group("hyperdot_subject")
	Performance.add_custom_monitor("floor/option", func() -> int: return COLOURS.keys().find(option))


# shot takes every scene in one Godot, and a monitor outlives the scene that registered it.
func _exit_tree() -> void:
	Performance.remove_custom_monitor("floor/option")
