extends Node

## Entry point for the "TLD Traffic" mod.
##
## The mod manager mounts tld_traffic.pck and adds this script under /root.
## It creates the traffic manager, waits for the game's Menu singleton and adds
## a configuration page that is available both in the main menu and in the
## pause menu.

const MOD_ID := "tld_traffic"
const TrafficManagerScript := preload("res://mods/tld_traffic/traffic_manager.gd")
const PAGE_ID := "tld_traffic"
const PAGE_TITLE := "Traffic"
const PAGE_ORDER := 58
const DIRECTION_KEYS := ["both", "forward", "backward"]
const DIRECTION_LABELS := ["Both directions", "Road forward only", "Road backward only"]
const MAX_CARS := 20

var _menu: Node
var _manager: Node
var _registered := false


func _ready() -> void:
	_manager = TrafficManagerScript.new()
	_manager.name = "TLDTrafficManager"
	add_child(_manager)
	_bootstrap.call_deferred()


func _bootstrap() -> void:
	var menu := await _wait_for_menu()
	if menu == null:
		push_warning("[tld_traffic] Menu autoload did not become ready; page registration skipped.")
		return
	_menu = menu
	_register(menu)
	_registered = true
	print("[tld_traffic] registered traffic page")


func _wait_for_menu() -> Node:
	var frames := 0
	while frames < 1200:
		var tree := get_tree()
		if tree == null:
			return null
		var menu := tree.root.get_node_or_null(^"Menu")
		if menu != null and menu.is_node_ready():
			return menu
		await tree.process_frame
		frames += 1
	return null


func _register(menu: Node) -> void:
	var page_menus := 3
	var menu_script := menu.get_script() as Script
	if menu_script != null:
		var constants := menu_script.get_script_constant_map()
		page_menus = int(constants.get("BOTH", 3))
	if menu.has_method("add_page"):
		menu.call("add_page", PAGE_ID, PAGE_TITLE, Callable(self, "_build_page"), PAGE_ORDER, page_menus)
	else:
		push_error("[tld_traffic] Menu.add_page is unavailable; cannot register the traffic page.")


func _row_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(230.0, 0.0)
	return label


func _build_page() -> Control:
	var page := VBoxContainer.new()
	page.name = "TrafficPage"
	page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_theme_constant_override("separation", 10)

	var heading := Label.new()
	heading.text = "Traffic"
	heading.theme_type_variation = &"MenuHeading"
	page.add_child(heading)

	var intro := Label.new()
	intro.theme_type_variation = &"MenuHint"
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	intro.text = "Road traffic using the game's real car scenes. Cars travel in lanes on the main road and are placed automatically around the player. On foot, while Stop traffic on foot is on, nearby cars brake and stop: open them, get in and they become ordinary usable, saveable cars. Changes apply live while a game world is running."
	page.add_child(intro)

	var guard := [false]
	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 9)
	page.add_child(grid)

	var enabled := CheckButton.new()
	enabled.button_pressed = bool(_manager.get("enabled"))
	grid.add_child(_row_label("Traffic enabled"))
	grid.add_child(enabled)

	var stop_check := CheckButton.new()
	stop_check.button_pressed = bool(_manager.get("stop_on_foot"))
	grid.add_child(_row_label("Stop traffic on foot"))
	grid.add_child(stop_check)

	var count_spin := SpinBox.new()
	count_spin.min_value = 0.0
	count_spin.max_value = float(MAX_CARS)
	count_spin.step = 1.0
	count_spin.value = float(int(_manager.get("count")))
	count_spin.suffix = " cars"
	grid.add_child(_row_label("Number of cars"))
	grid.add_child(count_spin)

	var speed_row := HBoxContainer.new()
	speed_row.add_theme_constant_override("separation", 8)
	# One km/h per step. A 5 km/h step made typed values silently snap to the
	# nearest multiple of five, which looked like the fields were ignoring input.
	var min_speed := SpinBox.new()
	min_speed.min_value = 5.0
	min_speed.max_value = 200.0
	min_speed.step = 1.0
	min_speed.custom_minimum_size = Vector2(128.0, 0.0)
	min_speed.value = float(_manager.get("speed_min_kmh"))
	min_speed.suffix = " km/h"
	min_speed.get_line_edit().select_all_on_focus = true
	var between := Label.new()
	between.text = "to"
	var max_speed := SpinBox.new()
	max_speed.min_value = 5.0
	max_speed.max_value = 200.0
	max_speed.step = 1.0
	max_speed.custom_minimum_size = Vector2(128.0, 0.0)
	max_speed.value = float(_manager.get("speed_max_kmh"))
	max_speed.suffix = " km/h"
	max_speed.get_line_edit().select_all_on_focus = true
	speed_row.add_child(min_speed)
	speed_row.add_child(between)
	speed_row.add_child(max_speed)
	grid.add_child(_row_label("Speed range"))
	grid.add_child(speed_row)

	var direction := OptionButton.new()
	for label_text: String in DIRECTION_LABELS:
		direction.add_item(label_text)
	var direction_now := str(_manager.get("direction_mode"))
	var selected := maxi(0, DIRECTION_KEYS.find(direction_now))
	direction.select(selected)
	grid.add_child(_row_label("Direction"))
	grid.add_child(direction)

	enabled.toggled.connect(func(on: bool) -> void:
		if guard[0]:
			return
		_manager.set("enabled", on)
		_manager.call("commit_config")
	)

	stop_check.toggled.connect(func(on: bool) -> void:
		if guard[0]:
			return
		_manager.set("stop_on_foot", on)
		_manager.call("commit_config")
	)

	count_spin.value_changed.connect(func(value: float) -> void:
		if guard[0]:
			return
		_manager.set("count", int(value))
		_manager.call("commit_config")
	)

	min_speed.value_changed.connect(func(value: float) -> void:
		if guard[0]:
			return
		if value > max_speed.value:
			guard[0] = true
			max_speed.set_value_no_signal(value)
			guard[0] = false
		_manager.set("speed_min_kmh", min_speed.value)
		_manager.set("speed_max_kmh", max_speed.value)
		_manager.call("commit_config")
	)

	max_speed.value_changed.connect(func(value: float) -> void:
		if guard[0]:
			return
		if value < min_speed.value:
			guard[0] = true
			min_speed.set_value_no_signal(value)
			guard[0] = false
		_manager.set("speed_min_kmh", min_speed.value)
		_manager.set("speed_max_kmh", max_speed.value)
		_manager.call("commit_config")
	)

	direction.item_selected.connect(func(index: int) -> void:
		if guard[0]:
			return
		_manager.set("direction_mode", str(DIRECTION_KEYS[clampi(index, 0, DIRECTION_KEYS.size() - 1)]))
		_manager.call("commit_config")
	)

	var note := Label.new()
	note.theme_type_variation = &"MenuHint"
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	note.text = "Both directions use both lanes. Forward follows increasing road chainage; backward follows decreasing road chainage. Stop traffic on foot makes nearby cars brake and stop so you can open and take them; turn it off to let traffic flow while you are on foot (collisions stay active). Cars are taken out of traffic when you sit in them and become normal player vehicles; a replacement is spawned to keep this count. Settings are stored in user://tld_traffic.cfg."
	page.add_child(note)

	return page
