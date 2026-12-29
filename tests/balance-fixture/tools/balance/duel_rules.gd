extends "res://tools/balance/balance_rules.gd"

const WEAPONS := {"sword": [4, 7, 0.9], "axe": [7, 13, 0.55], "dagger": [3, 5, 1.0]}


func start(settings: Dictionary, _luck: Luck) -> Variant:
	return {"hp": int(settings.get("hp", 30)), "maxHp": int(settings.get("hp", 30)), "enemy": int(settings.get("enemyHp", 30)),
		"hit": int(settings.get("enemyHit", 6)), "potions": 2, "weapon": WEAPONS[settings.get("weapon", "sword")]}


func actions(state: Variant) -> Array:
	return ["attack", "guard", "potion"] if state.potions > 0 else ["attack", "guard"]


func act(state: Variant, action: Variant, luck: Luck) -> void:
	match action:
		"attack":
			if luck.chance(state.weapon[2]):
				state.enemy -= luck.between(state.weapon[0], state.weapon[1])
		"potion":
			state.potions -= 1
			state.hp = mini(state.maxHp, state.hp + 12)
	if state.enemy <= 0:
		return
	var hit: int = luck.between(1, state.hit)
	state.hp -= hit / 2 if action == "guard" else hit


func result(state: Variant) -> String:
	return "win" if state.enemy <= 0 else "lose" if state.hp <= 0 else ""


func metrics(state: Variant) -> Dictionary:
	return {"hpLeft": maxi(0, state.hp), "potionsLeft": state.potions}


func bot(name: String) -> Callable:
	return {"random": anything, "greedy": greedy, "careful": careful, "coward": coward}[name]


func greedy(_state: Variant, _possible: Array, _luck: Luck) -> Variant: return "attack"
func coward(state: Variant, _possible: Array, _luck: Luck) -> Variant:
	state.hp = state.maxHp      # a stalemate, for the maxTurns case
	return "guard"
func careful(state: Variant, possible: Array, _luck: Luck) -> Variant:
	return "potion" if state.hp <= 10 and "potion" in possible else "attack"
