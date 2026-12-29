class_name DrawWaterAction
extends Action

func get_effect_spec() -> Array:
	return [{"op": "set", "target": "agent", "prop": "has_water", "value": true}]

func perform_action(agent: GdPAIAgent, _delta: float) -> Action.Status:
	agent.blackboard.set_property("has_water", true)
	return Action.Status.SUCCESS

func get_title() -> String:
	return "DrawWater"
