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
	_assert_no_unmarked_lids(rig)
	# `rig.check` / `rig.fail` ARE the tally -- CLAUDE.md §2. A director that also
	# keeps its own counter and returns it gets counted twice (three times, here,
	# because the harness harvests a field named `_fails` as well): one unmarked
	# lid reported as `DIRECTOR FAIL 3`.
	return 0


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
	_check(rig, floors > walls, "floor (%d) outnumbers wall (%d)" % [floors, walls])

	# **The door check only applies where the kit built the doors.** `KitDoorway`
	# is what stamps DOOR, and the garrison has none — its buildings are boxes
	# with gaps, authored in `garrison_compound`. Asserting doors there failed a
	# scene that has no doorway primitive to find, which says nothing about the
	# rasterizer.
	#
	# It is reported rather than skipped silently, because the underlying gap is
	# real and belongs in the output where the next person will see it: on a
	# non-kit surface the grid currently seals every building, so `is_walkable`
	# must not be trusted there until `TileGrid` learns to read those openings.
	var doorways := 0
	doorways = _count_doorways(rig.scene())
	if doorways > 0:
		_check(rig, doors > 0, "grid has walkable doorways (%d)" % doors)
	else:
		print("topdown: tiles -- scene has no KitDoorway; DOOR cells not expected. "
			+ "`is_walkable` seals buildings on non-kit surfaces (known gap, #213)")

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
##
## **Counted over BOTH kinds of lid, because the two production scenes have one
## each and the first version of this only knew about one.** The dungeon is kit —
## its ceilings are `KitSlab`s. The garrison is not kit at all: it is boxes with a
## ceiling material on them, enrolled in `Cutaway.ROOF_GROUP`. Asking only about
## `KitSlab` gave `hid 0` on the garrison, which reads as "the cutaway did
## nothing" and is really "this instrument cannot see this scene's roofs".
##
## That is `CLAUDE.md` §2's rule landing on this director rather than on the game,
## and it is worth the paragraph: the frame and the number disagreed, and the
## number was the one that was wrong.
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

	var grouped_hidden := 0
	var grouped_shown := 0
	for n in rig.scene().get_tree().get_nodes_in_group(Cutaway.ROOF_GROUP):
		if n is Node3D:
			if (n as Node3D).visible:
				grouped_shown += 1
			else:
				grouped_hidden += 1

	var total_hidden := hidden + grouped_hidden
	var total_shown := shown + grouped_shown
	_check(rig, total_shown == 0, "%d lids are still drawn (%d slab, %d grouped)"
		% [total_shown, shown, grouped_shown])
	_check(rig, total_hidden > 0, "found lids to hide (hid %d)" % total_hidden)
	# The one that makes this a camera change rather than a game change. Only the
	# kit slabs carry their own collider on the node we hid; a grouped roof's
	# collider lives on the StaticBody PARENT, which `mark_mesh` deliberately left
	# alone, so it is checked separately below.
	_check(rig, solid == hidden,
		"%d of %d hidden ceiling slabs kept collision" % [solid, hidden])
	_check(rig, _grouped_parents_still_solid(rig),
		"every hidden grouped roof still has a live collider on its parent")
	print("topdown: lid -- %d hidden (%d slab, %d grouped), %d slab colliders live"
		% [total_hidden, hidden, grouped_hidden, solid])


## A grouped roof's mesh is hidden but the body it hangs off must still collide.
## Returns true when no hidden roof-mesh has a disabled shape above it.
func _grouped_parents_still_solid(rig) -> bool:
	for n in rig.scene().get_tree().get_nodes_in_group(Cutaway.ROOF_GROUP):
		var body := (n as Node).get_parent()
		if not (body is CollisionObject3D):
			continue  # a purely decorative panel; it never had collision to keep
		for c in body.get_children():
			if c is CollisionShape3D and (c as CollisionShape3D).disabled:
				return false
	return true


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
	rig.check(ok, "topdown: " + message)


func _fail(rig, message: String) -> void:
	rig.fail(message)


## Count `KitDoorway`s, so the door assertion can tell "the rasterizer missed
## them" apart from "this scene does not have any".
## Returns a count rather than ticking a captured counter, and that is the
## bug fix, not a style preference: **a GDScript lambda captures a local by
## VALUE**, so `func(): doorways += 1` incremented the closure's own copy and left
## the caller's `doorways` at zero forever. The dungeon stamped 432 DOOR cells and
## this director printed "scene has no KitDoorway" in the same breath — an
## assertion that could only ever take its silent branch.
func _count_doorways(from: Node) -> int:
	var n := 1 if from is KitDoorway else 0
	for c in from.get_children():
		n += _count_doorways(c)
	return n


## Nothing wide and flat is left standing over the player's head.
##
## **This check exists because the frame and the director disagreed and the
## director was wrong.** `_assert_lid` counts the lids the cutaway KNOWS about,
## so it answers "did the marked things get hidden" — and on the garrison it
## answered yes, printed `33 hidden`, and passed, while the picture showed two
## tower caps and a gatehouse roof sitting squarely over the courtyard. A count
## of what you remembered to mark cannot find what you forgot to mark.
##
## So this asks the complementary question, of the scene rather than of the
## group: is there anything BROAD, FLAT and ABOVE HEAD HEIGHT still drawing. That
## is a description of a lid that does not depend on knowing who built it, which
## is the only kind that catches the next builder somebody adds.
##
## The two thresholds are what keep it from firing on the whole fortress. `MIN_Y`
## is above the hero and above the cut walls, so a parapet is not a lid. `MIN_AREA`
## wants a footprint several times the hero's own, so a lantern bracket, a sign
## and a beam are not lids — and neither is a doorway lintel, which is
## architecture over an opening rather than a ceiling over a space.
const LID_MIN_Y := 2.6
const LID_MIN_AREA := 6.0

func _assert_no_unmarked_lids(rig) -> void:
	var found: Array[Dictionary] = []
	_scan_overhead(rig.scene(), found)
	found.sort_custom(func(a, b): return float(a["area"]) > float(b["area"]))
	for r: Dictionary in found:
		print("topdown: UNMARKED LID %.1f m2 at y=%.2f -- %s" % [r["area"], r["y"], r["path"]])
	_check(rig, found.is_empty(),
		"%d wide flat meshes still draw above %.1f m and are in no cutaway group"
			% [found.size(), LID_MIN_Y])


func _scan_overhead(n: Node, out: Array[Dictionary]) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		if mi.mesh != null and mi.is_visible_in_tree() \
				and not mi.is_in_group(Cutaway.ROOF_GROUP):
			var local := mi.mesh.get_aabb()
			var box := mi.global_transform * local
			# **Footprint in the mesh's OWN frame, height in the world's.** An
			# axis-aligned world box around a ROTATED thin beam is mostly empty
			# air: the mine portal's lintel is 5.35 x 0.48 m -- 2.6 m2 of actual
			# stone -- and its cant reported 15.7 m2, four sixths of it corner.
			# That is enough to promote a doorframe to a roof, and this check is
			# only worth having if it distinguishes the two.
			var scale := mi.global_transform.basis.get_scale()
			var area := (local.size.x * scale.x) * (local.size.z * scale.z)
			if box.position.y > LID_MIN_Y and area > LID_MIN_AREA:
				out.append({
					"area": area,
					"y": box.position.y,
					"path": str(mi.get_path()).replace("/root/", ""),
				})
	for c in n.get_children():
		_scan_overhead(c, out)
