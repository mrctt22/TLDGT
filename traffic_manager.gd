extends Node

## Main-road traffic for The Long Drive.
##
## The manager uses the game's real car scenes, puts a random selection of them
## on the main road, and moves them along the road in both directions.  Cars are
## set up as frozen kinematic bodies after they have settled on the road, so
## they keep their real models, collisions and visuals while costing no vehicle
## simulation once they are active.
##
## Traffic cars are still usable by the player.  When the player is on foot and
## close, a car brakes and stops, its normal vehicle scripts are enabled while
## it is still held, and doors/seats/parts can be used.  Once the player sits in
## it, the car leaves the traffic manager, is unfrozen and becomes an ordinary
## vehicle owned by the player (including save groups).  The manager replaces it
## with another traffic car to keep the configured count.
##
## The mod is intentionally additive.  It reads the road through the existing
## tld_road node and never modifies road, terrain, saves or base-game scripts.

const CONFIG_PATH := "user://tld_traffic.cfg"
const CONFIG_SECTION := "traffic"

const MAX_CARS := 20
const SEG := 100.0
const LANE_OFFSET := 1.75
const LANE_JITTER := 0.16
const SPAWN_AHEAD := 360.0
const SPAWN_BEHIND := 200.0
const MIN_SPAWN_DISTANCE := 80.0
const RELEASE_DISTANCE := 620.0
const MIN_LANE_GAP := 22.0
const SETTLE_TIME := 1.0
const SPAWN_DROP := 1.0
const MAX_SPAWNS_PER_FRAME := 1
const FOLLOW_SLOW_GAP := 42.0
const FOLLOW_CLOSE_GAP := 15.0
const FOLLOW_STOP_GAP := 7.0
const SPEED_DOWN_RATE := 6.0
const SPEED_UP_RATE := 2.2
const PLAYER_HOLD_START := 30.0
const PLAYER_HOLD_RELEASE := 70.0
const PLAYER_HOLD_MARGIN := 6.0
const PLAYER_HARD_STOP_DISTANCE := 12.0
const PLAYER_SCRIPT_STOP_SPEED := 0.25
const SPEED_MIN_LIMIT := 5.0
const SPEED_MAX_LIMIT := 200.0
const DIRECTIONS := ["both", "forward", "backward"]

# Real road car scenes from the base game.  Bikes, buses, trailers and the
# tractor are deliberately not included: this is traffic made of cars.
const CAR_SCENES := [
	"res://addons/tld_items/car01_vehicle.tscn",
	"res://addons/tld_items/cars/car02_full.tscn",
	"res://addons/tld_items/cars/car02k_full.tscn",
	"res://addons/tld_items/cars/car03_full.tscn",
	"res://addons/tld_items/cars/car03kfull.tscn",
	"res://addons/tld_items/cars/car04_full.tscn",
	"res://addons/tld_items/cars/car05_full.tscn",
	"res://addons/tld_items/cars/car06_full.tscn",
	"res://addons/tld_items/cars/car06_pfull.tscn",
	"res://addons/tld_items/cars/car07_full.tscn",
	"res://addons/tld_items/cars/car08_full.tscn",
	"res://addons/tld_items/cars/car08c_full.tscn",
	"res://addons/tld_items/cars/car09full.tscn",
	"res://addons/tld_items/cars/car09full_slide.tscn",
	"res://addons/tld_items/cars/car09_pfull.tscn",
	"res://addons/tld_items/cars/car09_tfull.tscn",
	"res://addons/tld_items/cars/car10_full.tscn",
	"res://addons/tld_items/cars/car10k_full.tscn",
	"res://addons/tld_items/cars/car11full.tscn",
	"res://addons/tld_items/cars/car12_full.tscn",
]

var enabled := true
var count := 6
var speed_min_kmh := 35.0
var speed_max_kmh := 60.0
var direction_mode := "both"
var stop_on_foot := true

var _rng := RandomNumberGenerator.new()
var _scene: Node = null
var _road: Node3D = null
var _player: Node3D = null
var _traffic_root: Node3D = null
var _states: Array[Dictionary] = []
var _bag: Array[String] = []
var _scene_cache: Dictionary = {}
var _bad_scenes: Dictionary = {}
var _next_id := 0
var _spawns_this_frame := 0
var _applied_direction := ""
var _applied_enabled := false
var _applied_speed_min := -1.0
var _applied_speed_max := -1.0
var _applied_stop_on_foot := true
var _announced := false
var _player_s_frame := -1
var _player_s_value := NAN
var _debug := false
var _debug_tick := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_debug = OS.get_environment("TLD_TRAFFIC_DEBUG") != ""
	_rng.randomize()
	_load_config()
	_applied_direction = direction_mode
	_applied_enabled = enabled
	_applied_speed_min = speed_min_kmh
	_applied_speed_max = speed_max_kmh
	_applied_stop_on_foot = stop_on_foot


# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

func get_config() -> Dictionary:
	return {
		"enabled": enabled,
		"count": count,
		"speed_min_kmh": speed_min_kmh,
		"speed_max_kmh": speed_max_kmh,
		"direction": direction_mode,
		"stop_on_foot": stop_on_foot,
	}


func apply_config(data: Dictionary) -> void:
	enabled = bool(data.get("enabled", enabled))
	count = int(data.get("count", count))
	speed_min_kmh = float(data.get("speed_min_kmh", speed_min_kmh))
	speed_max_kmh = float(data.get("speed_max_kmh", speed_max_kmh))
	direction_mode = str(data.get("direction", direction_mode))
	stop_on_foot = bool(data.get("stop_on_foot", stop_on_foot))
	commit_config()


func commit_config() -> void:
	var old_direction := _applied_direction
	var old_min := _applied_speed_min
	var old_max := _applied_speed_max
	var was_stopping := _applied_stop_on_foot
	_normalize_config()
	var reset := not enabled or count <= 0 or direction_mode != old_direction
	if reset:
		_release_states()
	elif speed_min_kmh != old_min or speed_max_kmh != old_max:
		for st: Dictionary in _states:
			st["speed"] = _pick_speed_mps()
			if bool(st.get("ready", false)):
				st["current_speed"] = st["speed"]
	if was_stopping and not stop_on_foot:
		for st: Dictionary in _states:
			st["hold"] = false
			if bool(st.get("scripts_on", false)):
				_deactivate_for_player(st)
	_applied_direction = direction_mode
	_applied_enabled = enabled
	_applied_speed_min = speed_min_kmh
	_applied_speed_max = speed_max_kmh
	_applied_stop_on_foot = stop_on_foot
	_save_config()


func _normalize_config() -> void:
	count = clampi(count, 0, MAX_CARS)
	speed_min_kmh = clampf(speed_min_kmh, SPEED_MIN_LIMIT, SPEED_MAX_LIMIT)
	speed_max_kmh = clampf(speed_max_kmh, SPEED_MIN_LIMIT, SPEED_MAX_LIMIT)
	if speed_max_kmh < speed_min_kmh:
		speed_max_kmh = speed_min_kmh
	if not direction_mode in DIRECTIONS:
		direction_mode = "both"
	stop_on_foot = bool(stop_on_foot)


func _load_config() -> void:
	var cfg := ConfigFile.new()
	var loaded := cfg.load(CONFIG_PATH) == OK
	if loaded:
		enabled = bool(cfg.get_value(CONFIG_SECTION, "enabled", enabled))
		count = int(cfg.get_value(CONFIG_SECTION, "count", count))
		speed_min_kmh = float(cfg.get_value(CONFIG_SECTION, "speed_min_kmh", speed_min_kmh))
		speed_max_kmh = float(cfg.get_value(CONFIG_SECTION, "speed_max_kmh", speed_max_kmh))
		direction_mode = str(cfg.get_value(CONFIG_SECTION, "direction", direction_mode))
		stop_on_foot = bool(cfg.get_value(CONFIG_SECTION, "stop_on_foot", stop_on_foot))
	_normalize_config()
	if not loaded:
		_save_config()


func _save_config() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value(CONFIG_SECTION, "enabled", enabled)
	cfg.set_value(CONFIG_SECTION, "count", count)
	cfg.set_value(CONFIG_SECTION, "speed_min_kmh", speed_min_kmh)
	cfg.set_value(CONFIG_SECTION, "speed_max_kmh", speed_max_kmh)
	cfg.set_value(CONFIG_SECTION, "direction", direction_mode)
	cfg.set_value(CONFIG_SECTION, "stop_on_foot", stop_on_foot)
	var err := cfg.save(CONFIG_PATH)
	if err != OK:
		push_warning("tld_traffic: could not save %s (%s)" % [CONFIG_PATH, error_string(err)])


# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if not _ensure_context():
		return
	_spawns_this_frame = 0
	if not enabled or count <= 0:
		if not _states.is_empty():
			_release_states()
		return
	_prune_states()
	_reconcile_count()
	_update_states(delta)
	if _debug:
		_debug_tick += delta
		if _debug_tick >= 3.0:
			_debug_tick = 0.0
			_debug_summary()


# ---------------------------------------------------------------------------
# World/road/player detection
# ---------------------------------------------------------------------------

func _ensure_context() -> bool:
	if not _net_single_player():
		if not _states.is_empty():
			_release_states()
		return false
	var scene := get_tree().current_scene
	if scene != _scene:
		_drop_context()
		_scene = scene
		_announced = false
	if scene == null:
		return false
	var menu_mode: Variant = scene.get("menu_mode")
	if menu_mode is bool and bool(menu_mode):
		return false
	var road_obj: Variant = scene.get("road")
	if not (road_obj is Node3D):
		return false
	var road := road_obj as Node3D
	if not road.has_method("_line") or not road.has_method("_nearest"):
		return false
	if str(road.get("kind")) != "main":
		return false
	if not bool(road.get("_started")):
		return false
	var player := get_tree().get_first_node_in_group(&"player") as Node3D
	if player == null:
		return false
	_road = road
	_player = player
	if _traffic_root == null or not is_instance_valid(_traffic_root) or _traffic_root.get_parent() != scene:
		_traffic_root = Node3D.new()
		_traffic_root.name = "TLDTraffic"
		scene.add_child(_traffic_root)
	if not _announced:
		_announced = true
		print("[tld_traffic] main road active: enabled=%s target=%d speed=%.0f..%.0f km/h direction=%s" % [
			str(enabled), count, speed_min_kmh, speed_max_kmh, direction_mode,
		])
	return true


func _net_single_player() -> bool:
	var net := get_node_or_null(^"/root/Net")
	if net == null:
		return true
	if not net.has_method("is_online"):
		return true
	if bool(net.call("is_online")):
		return false
	return true


func _drop_context() -> void:
	_release_states()
	if is_instance_valid(_traffic_root):
		_traffic_root.queue_free()
	_traffic_root = null
	_road = null
	_player = null
	_scene = null
	_player_s_frame = -1
	_player_s_value = NAN


func _release_states() -> void:
	for st: Dictionary in _states:
		var node: Variant = st.get("node")
		if node is Node and is_instance_valid(node):
			(node as Node).queue_free()
	_states.clear()


func _prune_states() -> void:
	for i in range(_states.size() - 1, -1, -1):
		var node: Variant = _states[i].get("node")
		if not (node is Node) or not is_instance_valid(node) or (node as Node).is_queued_for_deletion():
			_states.remove_at(i)


func _debug_summary() -> void:
	var ready := 0
	var sample := ""
	for st: Dictionary in _states:
		if bool(st.get("ready", false)):
			ready += 1
		if sample == "" and st.get("node") is Node and is_instance_valid(st.get("node")):
			var node := st.get("node") as Node3D
			sample = " first=%s dir=%s s=%.1f speed=%.1f pos=%s" % [
				node.scene_file_path.get_file().get_basename(), str(st.get("dir")),
				float(st.get("s", 0.0)), float(st.get("current_speed", 0.0)), str(node.global_position.snapped(Vector3(0.1, 0.1, 0.1))),
			]
	print("[tld_traffic] states=", _states.size(), " ready=", ready, " paused=", get_tree().paused, sample)


# ---------------------------------------------------------------------------
# Count/spawning
# ---------------------------------------------------------------------------

func _reconcile_count() -> void:
	var target := clampi(count, 0, MAX_CARS)
	while _states.size() > target:
		_remove_state_at(_states.size() - 1)
	while _states.size() < target and _spawns_this_frame < MAX_SPAWNS_PER_FRAME:
		if not _spawn_car():
			break
		_spawns_this_frame += 1


func _spawn_car() -> bool:
	var player_s := _player_road_s()
	if is_nan(player_s):
		return false
	var dir := _pick_direction()
	var s := _choose_spawn_s(player_s, dir, null)
	if is_nan(s):
		return false
	var speed := _pick_speed_mps()
	var path := _take_scene_path()
	if path == "":
		return false
	var packed := _load_car_scene(path)
	if packed == null:
		_bad_scenes[path] = true
		return false
	var car := packed.instantiate() as Node3D
	if car == null:
		_bad_scenes[path] = true
		return false
	# Properties that exist on the Vehicle base.  saveable is also enforced by
	# removing groups below; this avoids the group being added in the first place.
	var was_saveable := true
	var saveable_prop: Variant = car.get("saveable")
	if saveable_prop is bool:
		was_saveable = saveable_prop
	car.set("saveable", false)
	car.set_meta(&"no_mirrors", true)
	car.name = "TrafficCar%06d" % _next_id
	_next_id += 1
	var jitter := _rng.randf_range(-LANE_JITTER, LANE_JITTER)
	var pose := _lane_pose(s, dir, jitter)
	_traffic_root.add_child(car)
	var origin := _origin_offset()
	car.global_transform = Transform3D(pose["basis"], (pose["p"] as Vector3) - origin + Vector3.UP * SPAWN_DROP)
	car.reset_physics_interpolation()
	var group_snapshot := _capture_groups(car)
	_strip_groups(car)
	var handbrake: Variant = car.get("handbrake_on")
	if handbrake != null:
		car.set("handbrake_on", true)
	var state := {
		"node": car,
		"dir": dir,
		"s": s,
		"speed": speed,
		"current_speed": 0.0,
		"lane_jitter": jitter,
		"y_offset": 0.0,
		"settle": SETTLE_TIME,
		"hide_in": 0.06,
		"calibration_py": float((pose["p"] as Vector3).y),
		"ready": false,
		"wheels": [],
		"groups": group_snapshot,
		"was_saveable": was_saveable,
		"hold": false,
		"scripts_on": false,
	}
	_states.append(state)
	if _debug:
		print("[tld_traffic] spawn ", path.get_file().get_basename(), " dir=", dir, " s=", snappedf(s, 0.1), " speed=", snappedf(speed * 3.6, 0.1))
	return true


func _remove_state_at(index: int) -> void:
	if index < 0 or index >= _states.size():
		return
	var node: Variant = _states[index].get("node")
	if node is Node and is_instance_valid(node):
		(node as Node).queue_free()
	_states.remove_at(index)


func _pick_direction() -> int:
	if direction_mode == "forward":
		return 1
	if direction_mode == "backward":
		return -1
	var forward := 0
	var backward := 0
	for st: Dictionary in _states:
		if int(st.get("dir", 1)) > 0:
			forward += 1
		else:
			backward += 1
	if forward == backward:
		return 1 if (_rng.randi() & 1) == 0 else -1
	return 1 if forward < backward else -1


func _pick_speed_mps() -> float:
	var lo := minf(speed_min_kmh, speed_max_kmh)
	var hi := maxf(speed_min_kmh, speed_max_kmh)
	return _rng.randf_range(lo, hi) / 3.6


func _take_scene_path() -> String:
	for attempt in CAR_SCENES.size() + 1:
		if _bag.is_empty():
			_refill_bag()
		if _bag.is_empty():
			return ""
		var path: String = _bag.pop_back()
		if _bad_scenes.has(path) or not ResourceLoader.exists(path):
			continue
		return path
	return ""


func _refill_bag() -> void:
	_bag.clear()
	for path: String in CAR_SCENES:
		if not _bad_scenes.has(path) and ResourceLoader.exists(path):
			_bag.append(path)
	for i in range(_bag.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp := _bag[i]
		_bag[i] = _bag[j]
		_bag[j] = tmp


func _load_car_scene(path: String) -> PackedScene:
	if not _scene_cache.has(path):
		_scene_cache[path] = load(path) as PackedScene
	return _scene_cache[path] as PackedScene


func _spawn_clear(s: float, dir: int, exclude: Variant) -> bool:
	var segments: Dictionary = _road.get("_segments")
	if not segments.has(floori(s / SEG)):
		return false
	for st: Dictionary in _states:
		if exclude != null and st.get("node") == exclude:
			continue
		if int(st.get("dir", 1)) != dir:
			continue
		if absf(s - float(st.get("s", 0.0))) < MIN_LANE_GAP:
			return false
	return true


func _choose_spawn_s(player_s: float, dir: int, exclude: Variant) -> float:
	for attempt in 48:
		var offset := _rng.randf_range(-SPAWN_BEHIND, SPAWN_AHEAD)
		if absf(offset) < MIN_SPAWN_DISTANCE:
			continue
		var s := player_s + offset
		if _spawn_clear(s, dir, exclude):
			return s
	return NAN


# ---------------------------------------------------------------------------
# Road coordinate helpers
# ---------------------------------------------------------------------------

func _origin_offset() -> Vector3:
	return FloatingOrigin.offset_of(_road)


func _line_at(s: float) -> Array:
	var i := floori(s / SEG)
	var t := s / SEG - float(i)
	var line: Variant = _road.call("_line", i, t)
	if line is Array and (line as Array).size() >= 2:
		return line as Array
	return [Vector3.ZERO, Vector3.FORWARD]


func _lane_pose(s: float, dir: int, jitter: float) -> Dictionary:
	var line := _line_at(s)
	var p: Vector3 = line[0]
	var tangent: Vector3 = (line[1] as Vector3).normalized()
	var forward := tangent * float(dir)
	var right := forward.cross(Vector3.UP).normalized()
	var lane := p + right * (LANE_OFFSET + jitter)
	var basis := Basis.looking_at(forward, Vector3.UP)
	return {p = lane, basis = basis}


func _player_road_s() -> float:
	if _player == null or _road == null:
		return NAN
	var frame := Engine.get_physics_frames()
	if _player_s_frame == frame:
		return _player_s_value
	var world_pos := FloatingOrigin.to_world_of(_road, _player.global_position)
	var seg := int(_road.call("_nearest", _player.get_instance_id(), world_pos))
	if not is_instance_valid(_road):
		return NAN
	var best_s := float(seg) * SEG
	var best_d := INF
	for i in range(seg - 1, seg + 2):
		for k in 11:
			var t := float(k) / 10.0
			var p: Vector3 = (_road.call("_line", i, t) as Array)[0]
			var d := Vector2(p.x - world_pos.x, p.z - world_pos.z).length_squared()
			if d < best_d:
				best_d = d
				best_s = (float(i) + t) * SEG
	_player_s_frame = frame
	_player_s_value = best_s
	return best_s


# ---------------------------------------------------------------------------
# Car simulation
# ---------------------------------------------------------------------------

func _update_states(delta: float) -> void:
	for i in range(_states.size() - 1, -1, -1):
		var st: Dictionary = _states[i]
		if not is_instance_valid(st.get("node")):
			_states.remove_at(i)
			continue
		if not bool(st.get("ready", false)):
			# The car must be visible while its scene runs _ready: the game's
			# car builder skips most visual parts for nodes that are not visible
			# in the tree. Hide it a few frames later, once that build is done.
			if float(st.get("hide_in", 0.0)) > 0.0:
				st["hide_in"] = float(st["hide_in"]) - delta
				if float(st["hide_in"]) <= 0.0:
					(st.get("node") as Node3D).visible = false
			st["settle"] = float(st["settle"]) - delta
			if float(st["settle"]) <= 0.0:
				if not _finalize_state(st):
					_remove_state_at(i)
			continue
		if _has_occupant(st.get("node")):
			_handoff_to_game(st)
			_states.remove_at(i)
			continue
		if _update_active_state(st, delta):
			_states.remove_at(i)


func _finalize_state(st: Dictionary) -> bool:
	var car := st.get("node") as Node3D
	if car == null or not is_instance_valid(car):
		return false
	var origin := _origin_offset()
	var root_offset := car.global_position.y + origin.y - float(st.get("calibration_py", 0.0))
	if root_offset < -0.5 or root_offset > 2.8:
		if _debug:
			print("[tld_traffic] discarded car after settle, root_offset=", root_offset)
		return false
	var wheel_list: Array = []
	var raw_wheels: Variant = car.get("wheels")
	if raw_wheels is Array:
		for w: Variant in raw_wheels:
			if not (w is VehicleWheel):
				continue
			var wheel := w as VehicleWheel
			wheel_list.append({
				"node": wheel,
				"position": wheel.transform.origin,
				"radius": maxf(wheel.radius, 0.05),
				"steers": wheel.steers,
				"spin": 0.0,
			})
	if car is RigidBody3D:
		var rb := car as RigidBody3D
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		rb.freeze = true
	# A CollisionObject3D normally leaves the physics server while its process is
	# disabled. Keep the traffic colliders active so the frozen cars still block
	# vehicles and characters.
	_keep_collisions_active(car)
	car.process_mode = Node.PROCESS_MODE_DISABLED
	_strip_groups(car)
	st["wheels"] = wheel_list
	st["y_offset"] = root_offset
	st["ready"] = true
	st["settle"] = 0.0
	st["current_speed"] = st["speed"]
	st["hold"] = false
	st["scripts_on"] = false
	st["ghost"] = car.get("ghost") as Node3D
	st["cargo"] = car.get("cargo") as Node3D
	car.visible = true
	_apply_pose(st, true)
	if _debug:
		var path := "?"
		if car.scene_file_path != "":
			path = car.scene_file_path.get_file().get_basename()
		print("[tld_traffic] ready ", path, " root_offset=", snappedf(root_offset, 0.01), " wheels=", wheel_list.size())
	return true


func _traffic_group_names() -> Array[StringName]:
	return [&"saveable", &"tld_cars", &"vehicle", FloatingOrigin.SHIFT_GROUP]


func _capture_groups(root: Node) -> Array:
	var out: Array = []
	var groups := _traffic_group_names()
	for n: Node in [root] + root.find_children("*", "", true, false):
		var present: Array = []
		for group: StringName in groups:
			if n.is_in_group(group):
				present.append(group)
		if not present.is_empty():
			out.append({"node": n, "groups": present})
	return out


func _strip_groups(node: Node) -> void:
	var groups := _traffic_group_names()
	for n: Node in [node] + node.find_children("*", "", true, false):
		for group: StringName in groups:
			n.remove_from_group(group)


func _restore_handoff_groups(car: Node3D, snapshot: Array, saveable: bool) -> void:
	for entry: Variant in snapshot:
		if not (entry is Dictionary):
			continue
		var n: Variant = (entry as Dictionary).get("node")
		if not (n is Node) or not is_instance_valid(n):
			continue
		for group: Variant in (entry as Dictionary).get("groups", []):
			(n as Node).add_to_group(group)
	# The root was created with saveable=false so its own Vehicle._ready did not
	# add the save group. Restore it explicitly, along with everything that makes
	# the car behave like any other vehicle owned by the player.
	car.set("saveable", saveable)
	if saveable:
		car.add_to_group(&"saveable")
	else:
		car.remove_from_group(&"saveable")
	car.add_to_group(&"vehicle")
	car.add_to_group(FloatingOrigin.SHIFT_GROUP)
	for child: Node in car.find_children("*", "", true, false):
		if child is VehiclePart:
			child.add_to_group(&"saveable")


func _keep_collisions_active(car: Node) -> void:
	for n: Node in [car] + car.find_children("*", "CollisionObject3D", true, false):
		(n as CollisionObject3D).disable_mode = CollisionObject3D.DISABLE_MODE_KEEP_ACTIVE


func _restore_collision_modes(car: Node) -> void:
	for n: Node in [car] + car.find_children("*", "CollisionObject3D", true, false):
		(n as CollisionObject3D).disable_mode = CollisionObject3D.DISABLE_MODE_REMOVE


func _apply_pose(st: Dictionary, reset_interpolation := false) -> void:
	var car := st.get("node") as Node3D
	if car == null or not is_instance_valid(car):
		return
	var pose := _lane_pose(float(st["s"]), int(st["dir"]), float(st["lane_jitter"]))
	var origin := _origin_offset()
	var target: Vector3 = (pose["p"] as Vector3) - origin + Vector3.UP * float(st["y_offset"])
	car.global_transform = Transform3D(pose["basis"], target)
	# The Vehicle script creates these secondary bodies with top_level=true.
	# While its scripts are disabled they no longer follow the root by
	# themselves, so keep them on the car for character and cargo collisions.
	for key: String in ["ghost", "cargo"]:
		var body: Node3D = st.get(key) as Node3D
		if body == null or not is_instance_valid(body):
			body = car.get(key) as Node3D
			st[key] = body
		if body != null and is_instance_valid(body):
			body.global_transform = car.global_transform
	if reset_interpolation:
		car.reset_physics_interpolation()


func _update_active_state(st: Dictionary, delta: float) -> bool:
	var car := st.get("node") as Node3D
	if car == null or not is_instance_valid(car):
		return true
	_ensure_kinematic(car)
	var dist := _player_distance(car)
	var on_foot := _player_on_foot()
	var hold := bool(st.get("hold", false))
	if hold:
		if not on_foot or not stop_on_foot or dist > PLAYER_HOLD_RELEASE:
			hold = false
	elif stop_on_foot and on_foot and _player_wants_hold(st, car, dist):
		hold = true
	if hold != bool(st.get("hold", false)) and _debug:
		print("[tld_traffic] hold=", hold, " car=", car.name, " dist=", snappedf(dist, 0.1))
	st["hold"] = hold
	var desired := 0.0 if hold else _desired_speed(st)
	var current := float(st.get("current_speed", 0.0))
	if hold and dist <= PLAYER_HARD_STOP_DISTANCE:
		current = 0.0
	else:
		current = move_toward(current, desired, delta * (SPEED_DOWN_RATE if desired < current else SPEED_UP_RATE))
	st["current_speed"] = current
	var scripts_on := bool(st.get("scripts_on", false))
	if hold and current <= PLAYER_SCRIPT_STOP_SPEED:
		if not scripts_on:
			_activate_for_player(st)
			scripts_on = true
	elif scripts_on and (not hold or current > PLAYER_SCRIPT_STOP_SPEED):
		_deactivate_for_player(st)
		scripts_on = false
	st["s"] = float(st["s"]) + int(st["dir"]) * current * delta
	if not hold and _far_from_player(st):
		# Recycle by removing the vehicle. Reconcile next frame spawns a new
		# random scene (model, paint, condition) instead of moving the same car
		# around the player forever, which was especially visible with count=1.
		if bool(st.get("scripts_on", false)):
			_deactivate_for_player(st)
		if _debug:
			var old_path := car.scene_file_path.get_file().get_basename() if car.scene_file_path != "" else "?"
			print("[tld_traffic] recycle random respawn from ", old_path, " s=", snappedf(float(st.get("s", 0.0)), 0.1))
		car.queue_free()
		return true
	_apply_pose(st)
	if not bool(st.get("scripts_on", false)):
		_spin_wheels(st, delta)
	return false


func _ensure_kinematic(car: Node3D) -> void:
	if not (car is RigidBody3D):
		return
	var rb := car as RigidBody3D
	if not rb.freeze:
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		rb.freeze = true


func _player_distance(car: Node3D) -> float:
	if _player == null or not is_instance_valid(_player):
		return INF
	var a := _player.global_position
	var b := car.global_position
	return Vector2(a.x - b.x, a.z - b.z).length()


func _player_on_foot() -> bool:
	if _player == null or not is_instance_valid(_player):
		return false
	var seat: Variant = _player.get("seat")
	return not (seat is Node and is_instance_valid(seat))


func _player_wants_hold(st: Dictionary, car: Node3D, dist: float) -> bool:
	if _player == null or not is_instance_valid(_player):
		return false
	var radius := PLAYER_HOLD_START
	var forward := -car.global_basis.z
	forward.y = 0.0
	var to_player := _player.global_position - car.global_position
	to_player.y = 0.0
	if forward.length_squared() > 0.0001 and to_player.dot(forward) > 0.0:
		# The car is heading toward the player: begin braking early enough to
		# stop comfortably short of them even at high configured speeds.
		var speed := maxf(float(st.get("current_speed", 0.0)), 0.0)
		radius += speed * speed / (2.0 * SPEED_DOWN_RATE) + PLAYER_HOLD_MARGIN
	return dist <= radius


func _has_occupant(node: Variant) -> bool:
	if not (node is Node) or not is_instance_valid(node):
		return false
	var occupants: Variant = (node as Node).get("occupants")
	if not (occupants is Array):
		return false
	for occupant: Variant in occupants:
		if occupant is Node and is_instance_valid(occupant):
			return true
	return false


func _activate_for_player(st: Dictionary) -> void:
	var car := st.get("node") as Node3D
	if car == null or not is_instance_valid(car):
		return
	_ensure_kinematic(car)
	car.add_to_group(&"vehicle")
	car.process_mode = Node.PROCESS_MODE_PAUSABLE
	st["scripts_on"] = true
	if _debug:
		print("[tld_traffic] scripts enabled near player: ", car.name)


func _deactivate_for_player(st: Dictionary) -> void:
	var car := st.get("node") as Node3D
	st["scripts_on"] = false
	if car == null or not is_instance_valid(car):
		return
	_ensure_kinematic(car)
	car.remove_from_group(&"vehicle")
	car.process_mode = Node.PROCESS_MODE_DISABLED


func _handoff_to_game(st: Dictionary) -> void:
	var car := st.get("node") as Node3D
	if car == null or not is_instance_valid(car):
		return
	var scene := _scene
	if scene == null or not is_instance_valid(scene):
		return
	# Restore the groups the car had as a normal vehicle, then move it out of
	# the traffic container so the game's save system can own it permanently.
	car.process_mode = Node.PROCESS_MODE_PAUSABLE
	_restore_collision_modes(car)
	var was_saveable := bool(st.get("was_saveable", true))
	_restore_handoff_groups(car, st.get("groups", []), was_saveable)
	car.name = _unique_scene_child_name(scene, str(car.name))
	if car.get_parent() != scene:
		car.reparent(scene, true)
	if car is RigidBody3D:
		var rb := car as RigidBody3D
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		rb.freeze = false
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
		rb.sleeping = false
	car.reset_physics_interpolation()
	if _debug:
		print("[tld_traffic] handed off to player: ", car.name, " parent=", car.get_parent().name if car.get_parent() else "?")


func _unique_scene_child_name(scene: Node, base: String) -> String:
	var candidate := base
	var n := 1
	while scene.has_node(NodePath(candidate)):
		candidate = "%s_taken%d" % [base, n]
		n += 1
	return candidate


func _desired_speed(st: Dictionary) -> float:
	var desired := float(st["speed"])
	var gap := INF
	var lead: Dictionary = {}
	for other: Dictionary in _states:
		if other.get("node") == st.get("node"):
			continue
		if int(other.get("dir", 1)) != int(st.get("dir", 1)):
			continue
		var ahead := (float(other.get("s", 0.0)) - float(st.get("s", 0.0))) * float(st.get("dir", 1))
		if ahead > 0.1 and ahead < gap:
			gap = ahead
			lead = other
	if lead.is_empty():
		return desired
	var lead_speed := float(lead.get("current_speed", 0.0)) if bool(lead.get("ready", false)) else 0.0
	if gap < FOLLOW_SLOW_GAP:
		desired = minf(desired, lead_speed)
	if gap < FOLLOW_CLOSE_GAP:
		var factor := clampf((gap - FOLLOW_STOP_GAP) / (FOLLOW_CLOSE_GAP - FOLLOW_STOP_GAP), 0.0, 1.0)
		desired = minf(desired, minf(desired, lead_speed) * factor)
	return desired


func _far_from_player(st: Dictionary) -> bool:
	if _player == null or not is_instance_valid(_player):
		return false
	var pose := _lane_pose(float(st["s"]), int(st["dir"]), float(st["lane_jitter"]))
	var origin := _origin_offset()
	var actual: Vector3 = (pose["p"] as Vector3) - origin
	var player_pos := _player.global_position
	return Vector2(actual.x - player_pos.x, actual.z - player_pos.z).length() > RELEASE_DISTANCE


func _spin_wheels(st: Dictionary, delta: float) -> void:
	var speed := float(st.get("current_speed", 0.0))
	for raw: Variant in st.get("wheels", []):
		if not (raw is Dictionary):
			continue
		var w: Dictionary = raw
		var wheel := w.get("node") as VehicleWheel
		if wheel == null or not is_instance_valid(wheel):
			continue
		var spin := fmod(float(w.get("spin", 0.0)) + speed / float(w.get("radius", 0.3)) * delta, TAU)
		w["spin"] = spin
		wheel.transform = Transform3D(Basis(Vector3.RIGHT, -spin), w.get("position", wheel.transform.origin))
