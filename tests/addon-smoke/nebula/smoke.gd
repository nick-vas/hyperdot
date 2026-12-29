extends "res://smoke_base.gd"


# The scene runs with --soak-role=server. Without IPv6 support in the system the node must say so, and never "ready".
func run() -> void:
	var node := Node.new()
	node.set_script(load("res://joins/NebulaSoak.cs"))
	add_child(node)
	for second in 5:
		await get_tree().create_timer(1.0).timeout
		if node.get(&"Ready"):
			break
	var ipv6 := OS.get_name() != "Linux" or FileAccess.file_exists("/proc/net/if_inet6")
	check(bool(node.get(&"Ready")) == ipv6, "NebulaSoak.cs: the server is ready" if ipv6 else "NebulaSoak.cs: no IPv6 support here, and the server does not say that it is ready")
