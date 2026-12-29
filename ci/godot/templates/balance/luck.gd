# Random numbers whose whole state is one int: the same as Example.Core's DeterministicRandom (xorshift64*), so a
# GDScript and a C# run of the same rules draw the same luck.
extends RefCounted

var state: int


func _init(seed_value: int) -> void:
	state = seed_value if seed_value != 0 else -7046029254386353131


func draw() -> int:
	state ^= (state >> 12) & 0x000FFFFFFFFFFFFF      # GDScript's >> keeps the sign; the mask makes it unsigned
	state ^= state << 25
	state ^= (state >> 27) & 0x0000001FFFFFFFFF
	return state * 2685821657736338717


## 0 <= value < 1, from the top 53 bits of one draw.
func share() -> float:
	return (draw() >> 11 & 0x001FFFFFFFFFFFFF) * (1.0 / 9007199254740992.0)


## 0 <= value < count; one draw even when count is 1.
func below(count: int) -> int:
	var bits := draw()                               # the unsigned remainder, in two steps: % of a negative int is negative
	return ((bits >> 1 & 0x7FFFFFFFFFFFFFFF) % count * 2 + (bits & 1)) % count


func between(low: int, high: int) -> int:
	return low + below(high - low + 1)


func chance(probability: float) -> bool:
	return share() < probability


## A seed for game `index` (splitmix64). Seeds 1, 2, 3 straight into the generator give first draws that look alike.
static func mix(seed_value: int, index: int) -> int:
	var z := seed_value + (index + 1) * -7046029254386353131
	z = (z ^ (z >> 30 & 0x3FFFFFFFF)) * -4658895280553007687
	z = (z ^ (z >> 27 & 0x1FFFFFFFFF)) * -7723592293110705685
	return z ^ (z >> 31 & 0x1FFFFFFFF)
