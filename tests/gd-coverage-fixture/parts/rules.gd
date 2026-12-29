class_name Rules
extends RefCounted


static func price(base: int) -> int:
	if base > 10:
		return 10
	return base


static func untested() -> int:
	return 1
