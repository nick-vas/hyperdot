extends GutTest


func test_price() -> void:
	assert_eq(Rules.price(20), 10)
	assert_eq(Rules.price(5), 5)


func test_hub() -> void:
	var before: int = Hub.wins
	Hub.win()
	assert_eq(Hub.wins, before + 1)


func test_edge() -> void:
	assert_eq(Edge.sq(3), 9)
