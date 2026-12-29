extends GutTest
# The NPC's decisions as a test: which steps it plans, and that it gives up when a step is missing.

func before_each() -> void:
	var world := GdPAIWorldNode.new()          # without one an agent only warns and never plans
	world.blackboard_plan = GdPAIBlackboardPlan.new()
	add_child_autofree(world)


func _agent(with_well: bool) -> GdPAIAgent:
	var behavior := SettlerBehavior.new()
	behavior.with_well = with_well
	var config := GdPAIAgentConfig.new()
	config.planning_strategy = GdPAIAgentConfig.PlanningStrategy.ON_DEMAND
	config.behavior_configs = [behavior]
	config.blackboard_plan.blackboard_backend = {"thirst": 50.0, "has_water": false}
	var npc := Node2D.new()
	var agent := GdPAIAgent.new()
	agent.entity = npc                 # without it the agent only warns and never plans
	agent.config = config
	npc.add_child(agent)
	add_child_autofree(npc)
	return agent


func test_draws_water_then_drinks() -> void:
	var agent := _agent(true)
	watch_signals(agent)
	agent.request_plan()
	assert_true(await wait_for_signal(agent.plan_delivered, 2.0), "a plan came back")
	var got: Array = get_signal_parameters(agent, "plan_delivered")
	assert_true(got[0], "the plan reaches the goal")
	assert_eq(got[2].map(func(a: Action) -> String: return a.get_title()), ["DrawWater", "Drink"])


func test_no_plan_without_a_well() -> void:
	var agent := _agent(false)
	watch_signals(agent)
	agent.request_plan()
	assert_true(await wait_for_signal(agent.plan_delivered, 2.0), "an answer came back")
	assert_false(get_signal_parameters(agent, "plan_delivered")[0])
