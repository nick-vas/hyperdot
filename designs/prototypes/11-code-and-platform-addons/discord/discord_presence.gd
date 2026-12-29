# Autoload "DiscordPresence". Discord mirrors what the game says, and the game runs the same without it: the classes are
# looked up by name, so this script also parses where the add-on is missing or its library cannot load.
# From C#: GetNode("/root/DiscordPresence").Call("set_presence", "Floor 3", "Two players")
extends Node

const APPLICATION_ID := 0          # from the Discord developer portal; 0 keeps Discord off

var _client: Object = null
var _last := ""

func _ready() -> void:
	set_process(false)
	if APPLICATION_ID == 0 or not ClassDB.class_exists(&"DiscordClient"):
		print("Discord not used: %s" % ("no application id" if APPLICATION_ID == 0 else "the add-on's library is not loaded"))
		return
	_client = ClassDB.instantiate(&"DiscordClient")
	_client.set_application_id(APPLICATION_ID)
	set_process(true)

func _process(_delta: float) -> void:
	ClassDB.class_call_static(&"Discord", &"run_callbacks")

func is_active() -> bool:
	return _client != null

func set_presence(details: String, state: String) -> void:
	if _client == null or details + "\n" + state == _last:
		return
	_last = details + "\n" + state
	var activity: Object = ClassDB.instantiate(&"DiscordActivity")
	activity.set_type(ClassDB.class_get_integer_constant(&"DiscordActivityTypes", &"PLAYING"))
	activity.set_details(details)
	activity.set_state(state)
	_client.update_rich_presence(activity, _on_updated)

func _on_updated(result: Object) -> void:
	if not result.successful():
		print("Discord did not take the presence")     # a print, not push_error: Discord being closed is no fault of the game
