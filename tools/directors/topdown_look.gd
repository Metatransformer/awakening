extends RefCounted
## Photographs the isometric top-down conversion, in the two rooms the game
## actually ships (`docs/NOW.md` names them the production visual scene roots).
##
##   tools/quiet.sh --path . -s tools/shoot.gd -- \
##     --scene=res://scenes/rooms/dungeon.tscn \
##     --director=res://tools/directors/topdown_look.gd --out=/tmp/td/x.png \
##     --warmup=60
##
## `--scene=res://scenes/rooms/garrison.tscn` shoots the surface instead.
##
## ## What this is for, and what it deliberately cannot tell you
##
## This is an OBSERVATION sheet with a small assertion tail, and the split is on
## purpose (`CLAUDE.md` §2). The three things it ASSERTS are things with a right
## answer that a frame cannot show you:
##
##   * the camera really is orthographic at the configured yaw and pitch, rather
##     than a perspective camera that happens to be up high;
##   * the near walls came down and the FAR walls did not — an all-four cut and a
##     correct cut photograph almost identically from one angle, and only the
##     second one is right;
##   * the ceiling MESH went and the ceiling COLLIDER stayed, which is the one
##     invariant separating "a camera change" from "a different game".
##
## Everything else here is for a human to look at. Whether 52° is the right
## pitch, whether the room reads, whether the isometry is worth it — those are
## judgements, and a director that scored them would be inventing an authority it
## does not have.
##
## **The both-views pair is the control.** Every frame is shot twice, top-down and
## third-person, from the same hero pose on the same seed. A single top-down frame
## proves nothing about the conversion: it is just a picture of a room, and a room
## that looked like that before this branch existed would be indistinguishable.
## The pair is what makes the change visible, and it is also the null case for the
## toggle — if `TopDown.enabled = false` does not come back to the shipping view,
## the mode is not a mode, it is a fork.

const SHOTS: Array[Dictionary] = [
	{"tag": "spawn", "walk": Vector2.ZERO, "hold": 0},
	{"tag": "walk_n", "walk": Vector2(0.0, -1.0), "hold": 42},
	{"tag": "walk_e", "walk": Vector2(1.0, 0.0), "hold": 42},
]

var _fails: int = 0


func run(rig) -> int:
	var hero := rig.scene().get_tree().get_first_node_in_group(&"player") as Node3D
	if hero == null:
		rig.fail("topdown: no node in group `player` -- nothing to follow")
		return 1
	var home := hero.global_transform

	# **The mode is toggled ONCE per pass, not once per frame, and that is a
	# measurement rather than a tidy-up.** `Cutaway.apply` rebuilds the mesh of
	# every wall, doorway, pillar and ceiling on the floor — a dungeon level is
	# several hundred `SurfaceTool` block fields — so a toggle is seconds, not
	# milliseconds. The first version of this director flipped it twice per shot
	# and ran for eight minutes without reaching its first capture.
	#
	# Worth stating plainly because it bounds what the toggle is FOR: it is a
	# development and comparison control, not something a player may bind to a
	# key mid-fight. A build ships in one view, set before the room is built, and
	# pays none of this. `_time_toggle` prints the real number so the next person
	# does not have to rediscover it.
	for iso: bool in [false, true]:
		hero.global_transform = home
		_time_toggle(rig, iso)
		var suffix := "iso" if iso else "third"
		for shot: Dictionary in SHOTS:
			# Identical input from an identical start in both passes, rather than
			# a pose recorded in one and teleported to in the other. The pair only
			# means something if both halves are the game moving the hero.
			hero.global_transform = home
			await _pose(rig, shot)
			await rig.capture("%s_%s_%s.png" % [rig.out_base(), shot["tag"], suffix])

	await _shoot_tile_grid(rig, hero, home)

	_assert_lens(rig)
	_assert_walls(rig)
	_assert_lid(rig)
	return _fails


## Rasterize the built floor and photograph the grid ON the room it was read off.
##
## This is the only honest way to check a rasterizer. Counting cells tells you the
## grid is populated, not that it is populated CORRECTLY, and asserting that a
## doorway cell is walkable only re-states the code that stamped it. Drawing the
## lattice over the geometry it was measured from puts both answers in one frame,
## where a wall row that has slid half a metre off its wall is unmissable.
func _shoot_tile_grid(rig, hero: Node3D, home: Transform3D) -> void:
	hero.global_transform = home
	var grid := TileGrid.rasterize(rig.scene())
	var overlay := TileGridDebug.new()
	overlay.name = "TileGridDebug"
	rig.scene().add_child(overlay)
	overlay.show_grid(grid)
	await rig.wait_frames(20)
	await rig.capture("%s_tiles_iso.png" % rig.out_base())

	var floors := grid.count(TopDown.Tiles.Kind.FLOOR)
	var walls := grid.count(TopDown.Tiles.Kind.WALL)
	var doors := grid.count(TopDown.Tiles.Kind.DOOR)
	print("topdown: tiles -- %d cells (%d floor, %d wall, %d door), used %s"
		% [grid.size(), floors, walls, doors, str(grid.used)])

	# Three assertions, each about a way the rasterizer can be wrong while looking
	# populated. A floor with no doors means the DOOR stamp lost its argument with
	# the WALL stamp and every room on the level is sealed; more wall than floor
	# means the wall footprints are over-claiming and the walkable map is a lie.
	_check(rig, floors > 0 and walls > 0, "grid has floor (%d) and wall (%d)" % [floors, walls])
	_check(rig, doors > 0, "grid has walkable doorways (%d)" % doors)
	_check(rig, floors > walls, "floor (%d) outnumbers wall (%d)" % [floors, walls])

	# The one query anything downstream will actually call, asked where the answer
	# is known: the hero is standing on the floor, so his own cell must be
	# walkable. This is `CLAUDE.md` §2's known-answer calibration — a walkability
	# map that cannot pass it has never been tested however many cells it holds.
	_check(rig, grid.is_walkable(hero.global_position),
		"the cell the hero is standing in is walkable")

	overlay.queue_free()


## Flip the mode and say what it cost.
func _time_toggle(rig, iso: bool) -> void:
	var t0 := Time.get_ticks_msec()
	TopDown.enabled = iso
	Cutaway.apply(rig.scene().get_tree())
	print("topdown: rebuild for %s took %d ms"
		% ["iso" if iso else "third-person", Time.get_ticks_msec() - t0])


## Put the hero somewhere worth photographing and let the camera settle.
func _pose(rig, shot: Dictionary) -> void:
	var walk: Vector2 = shot["walk"]
	if walk != Vector2.ZERO:
		# Driven through `rig.hold`, never by writing the velocity. §3's trap
		# table is explicit that `Input.action_press` dispatches no InputEvent —
		# and a director that moved the body itself would photograph a camera
		# following something the game's own movement code never produced.
		await rig.hold([_action_for(walk)], int(shot["hold"]))
	# The camera has a deadzone and a lead with a 0.55 s swing, so it is still
	# settling for a good half second after the hero stops. Capturing into that
	# photographs a frame the player never sits in.
	await rig.wait_frames(45)


func _action_for(walk: Vector2) -> StringName:
	if walk.y < -0.5:
		return &"move_up"
	if walk.y > 0.5:
		return &"move_down"
	if walk.x > 0.5:
		return &"move_right"
	return &"move_left"


## The lens is what the config asked for.
func _assert_lens(rig) -> void:
	var cam := rig.scene().get_viewport().get_camera_3d() as Camera3D
	if cam == null:
		_fail(rig, "topdown: no current Camera3D")
		return
	_check(rig, cam.projection == Camera3D.PROJECTION_ORTHOGONAL,
		"camera is orthographic (got projection %d)" % cam.projection)
	_check(rig, absf(cam.size - TopDown.Camera.SPAN) < 0.01,
		"ortho span is %.2f, config says %.2f" % [cam.size, TopDown.Camera.SPAN])

	# Pitch and yaw are read back off the BASIS rather than off the config that
	# set them, so this fails if something downstream rotates the camera after
	# placement — which is exactly what `Feel`'s shake would do if it ever moved
	# the transform instead of the frustum offsets.
	var fwd := -cam.global_transform.basis.z
	var pitch := rad_to_deg(asin(clampf(-fwd.y, -1.0, 1.0)))
	_check(rig, absf(pitch - TopDown.Camera.PITCH) < 1.5,
		"eye pitch is %.1f deg, config says %.1f" % [pitch, TopDown.Camera.PITCH])
	var flat := K.flat(-fwd)
	var yaw := rad_to_deg(atan2(flat.x, flat.z))
	_check(rig, absf(wrapf(yaw - rad_to_deg(TopDown.Camera.YAW), -180.0, 180.0)) < 1.5,
		"eye yaw is %.1f deg, config says %.1f" % [yaw, rad_to_deg(TopDown.Camera.YAW)])


## The NEAR walls came down and the FAR walls did not.
##
## This is the check the frames cannot make. A cut that took all four walls looks
## correct from a single fixed angle — the two you can see are short either way —
## and it would quietly throw away the backdrop the isometric read depends on.
func _assert_walls(rig) -> void:
	var near_tall := 0
	var far_short := 0
	var near := 0
	var far := 0
	for w in _walls(rig.scene()):
		var built: float = w.height
		if built <= TopDown.Cut.WALL_H + 0.01:
			continue  # a parapet; the cut has nothing to do here either way
		var drawn := _mesh_top(w)
		if drawn < 0.0:
			continue
		if Cutaway.faces_away(w):
			near += 1
			if drawn > TopDown.Cut.WALL_H + 0.35:
				near_tall += 1
		else:
			far += 1
			if drawn < built - 0.35:
				far_short += 1
	_check(rig, near > 0 and far > 0,
		"scene has both near and far walls to judge (near %d, far %d)" % [near, far])
	_check(rig, near_tall == 0,
		"%d of %d near walls still draw above the cut" % [near_tall, near])
	_check(rig, far_short == 0,
		"%d of %d far walls were cut and should not have been" % [far_short, far])
	print("topdown: walls -- %d near (cut), %d far (kept)" % [near, far])


## The lid's mesh went and its collider stayed.
func _assert_lid(rig) -> void:
	var hidden := 0
	var shown := 0
	var solid := 0
	for s in _ceilings(rig.scene()):
		var mi := s.get_node_or_null(^"Mesh") as MeshInstance3D
		if mi != null and mi.visible:
			shown += 1
		else:
			hidden += 1
		var col := s.get_node_or_null(^"Shape") as CollisionShape3D
		if col != null and not col.disabled:
			solid += 1
	_check(rig, shown == 0, "%d ceiling slabs are still drawn" % shown)
	_check(rig, hidden > 0, "found ceiling slabs to hide (hid %d)" % hidden)
	# The one that makes this a camera change rather than a game change.
	_check(rig, solid == hidden,
		"%d of %d hidden ceilings kept collision" % [solid, hidden])
	print("topdown: lid -- %d ceilings hidden, %d still solid" % [hidden, solid])


## The top of a kit piece's mesh, in its own local frame, or -1 if it has none.
func _mesh_top(n: Node3D) -> float:
	var mi := n.get_node_or_null(^"Mesh") as MeshInstance3D
	if mi == null or mi.mesh == null:
		return -1.0
	return mi.mesh.get_aabb().end.y


func _walls(from: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	_gather(from, out, true)
	return out


func _ceilings(from: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	_gather(from, out, false)
	return out


func _gather(from: Node, out: Array[Node3D], want_walls: bool) -> void:
	if want_walls:
		if from is KitWall:
			out.append(from as Node3D)
	elif from is KitSlab and bool(from.get(&"ceiling")):
		out.append(from as Node3D)
	for c in from.get_children():
		_gather(c, out, want_walls)


func _check(rig, ok: bool, message: String) -> void:
	if not rig.check(ok, "topdown: " + message):
		_fails += 1


func _fail(rig, message: String) -> void:
	rig.fail(message)
	_fails += 1
