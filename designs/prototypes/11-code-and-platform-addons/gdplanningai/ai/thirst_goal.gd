class_name ThirstGoal
extends Goal

func get_reward(agent: GdPAIAgent) -> float:
	return agent.blackboard.get_property("thirst")

func get_desired_state(_agent: GdPAIAgent) -> Array[Precondition]:
	return [Precondition.agent_property_less_than("thirst", 10.0)]
