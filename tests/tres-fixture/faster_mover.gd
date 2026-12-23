extends TresMover

@export var boost := 2.0


func speed() -> float:  # a method with the old name does not take its value
	return max_speed
