class_name SettlerBehavior
extends GdPAIBehaviorConfig

var with_well := true

func _populate(goals: Array[Goal], actions: Array[Action], _updaters: Array[PropertyUpdater]) -> void:
	goals.append(ThirstGoal.new())
	actions.append(DrinkAction.new())
	if with_well:
		actions.append(DrawWaterAction.new())
