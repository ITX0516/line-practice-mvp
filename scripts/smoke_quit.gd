extends Node
## Attach temporarily or run via --script for CI smoke.

func _ready() -> void:
	await get_tree().create_timer(2.0).timeout
	print("SMOKE_OK car=", get_node_or_null("/root/Main/Car"))
	get_tree().quit(0)
