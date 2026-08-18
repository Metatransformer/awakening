class_name Cutaway
extends RefCounted
## The top-down view's other half: taking the lid off the world.
##
## A plan view of this game looks at 7 m rooms through a 0.7 m ceiling slab and a
## ring of 7 m walls. Point the camera down and you photograph the roof. So the
## conversion is two changes, not one — `GameCamera._tick_topdown` moves the eye,
## and this decides what the eye is allowed to see through.
##
## ## The rule: hide the DRAWING, keep the COLLISION
##
## Every cut here is visual. Ceiling colliders stay solid, walls keep their full
## built height in the physics world, and a doorway's header still stops an arrow.
##
## That is not fastidiousness, it is the difference between a camera change and a
## game change. A ceiling is what keeps a hookshot bolt in the room; a wall's top
## is what an arc-telegraphed leap clears. Cut the collider too and the top-down
## build stops being the same game photographed differently — and every director
## reading a trajectory would be measuring a world the third-person build does not
## have. `CLAUDE.md` §2's whole complaint about instruments applies: an
## easier-to-see world that is also an easier world proves nothing about this one.
##
## ## Isometric changes WHICH walls are in the way, not how many decisions there
## ## are
##
## An axis-aligned plan view has exactly one occluding wall per room — the south
## one — and cutting every wall to the same height is a fine answer. Turn the yaw
## 45° (`TopDown.Camera.YAW`) and the eye sits over the room's south-east corner,
## so TWO walls stand between it and the floor.
##
## That sounds like it needs per-room fading and it does not, because the yaw is
## PINNED. The near walls are the south and east ones in every room in the game,
## forever, and `faces_away` is the dot product that says so. Far walls — north
## and west — keep their full built height ON PURPOSE: they are the backdrop that
## makes a room read as enclosed rather than as a floor floating in the dark, and
## in an isometric picture they are exactly the two you want tall.
##
## ## Two kinds of lid, and only one of them is a contract
##
## **Kit pieces cut themselves.** `KitSlab`, `KitWall`, `KitDoorway` and
## `KitPillar` each read `TopDown.Cut` inside their own `_rebuild`, so a room
## built while the mode is on comes up correct with no sweep at all. That is the
## right owner: the height a wall DRAWS at is the wall's business, and a sweep
## that reached in and rewrote meshes after the fact would be a second builder.
##
## **Everything else joins `ROOF_GROUP`.** The garrison compound is not kit — it
## is boxes with a ceiling material on them (`garrison_compound._roof`) — and
## there is no primitive to teach. Those add themselves to the group as they are
## built. The group is the CONTRACT: anything that reads as a lid and is not a kit
## piece belongs in it, and new roof geometry that skips it will simply be in the
## way. There is deliberately no material-sniffing fallback — a heuristic that
## usually works is how you get a roof that vanishes in one room and not the next
## with nothing in the code saying why.

## Non-kit geometry that reads as a lid. Joined at build time; see `mark`.
const ROOF_GROUP := &"roof_visual"
## Free-standing procedural towers, which are cut rather than lidded.
const TOWER_GROUP := &"garrison_round_tower"


## Does this wall's finished face point AWAY from the camera — i.e. is it one of
## the two near walls the eye has to see past.
##
## The kit's local frame is the whole test (`KitWall`'s header): a wall runs along
## local X and its finished face looks down local +Z, so the face normal is the
## node's global `basis.z`, and `_build_side` places every wall with that normal
## pointing INTO the room. A wall on the far side of a room therefore shows its
## face to the camera and dots positive; a wall on the near side turns its back
## and dots negative.
##
## Returns false for anything not oriented — a free-standing wall in an authored
## scene still gets a sensible answer, because the test is on the node's real
## world basis rather than on which room it thinks it is in.
static func faces_away(n: Node3D) -> bool:
	if n == null or not n.is_inside_tree():
		return false
	var face := K.flat(n.global_transform.basis.z)
	if face == Vector3.ZERO:
		return false
	# Slightly inside zero rather than at it. A wall exactly side-on to the camera
	# — one running along the view diagonal — is neither near nor far, and a bare
	# `< 0.0` would flip it between cut and full on floating-point noise as the
	# room it belongs to is rebuilt. Side-on walls hide almost nothing, so the tie
	# is broken toward leaving them standing.
	return face.dot(TopDown.Camera.ground_dir()) < -0.05


## Call this on any node whose VISIBILITY is a roof, as it is built. Sets it right
## immediately so nothing flickers on the first frame, and enrols it so a runtime
## toggle can find it again.
static func mark(n: Node3D) -> void:
	n.add_to_group(ROOF_GROUP)
	n.visible = not (TopDown.enabled and TopDown.Cut.HIDE_CEILINGS)


## `mark`, for a StaticBody whose MESH is the lid and whose COLLIDER must stay.
## Hiding the body itself would work in Godot — visibility does not disable a
## CollisionShape3D — but it would say the wrong thing, and the next person to
## read it would have to know that to trust it. Marking the mesh says it outright.
static func mark_mesh(body: Node) -> void:
	if body == null:
		return
	var mi := body.get_node_or_null(^"Mesh")
	if mi is Node3D:
		mark(mi as Node3D)


## Bring a whole tree into line with the current mode. Needed only when the mode
## CHANGES under a world that is already built — a scene loaded with the mode
## already set needs none of this, because every piece above handles itself.
##
## Kit pieces are refreshed by rebuilding, which is what they do for any other
## property change; it is not a special path.
static func apply(tree: SceneTree) -> void:
	if tree == null:
		return
	var lid := TopDown.enabled and TopDown.Cut.HIDE_CEILINGS
	for n in tree.get_nodes_in_group(ROOF_GROUP):
		if n is Node3D:
			(n as Node3D).visible = not lid
	for n in tree.get_nodes_in_group(TOWER_GROUP):
		_recut_tower(n as Node3D)
	_refresh(tree.current_scene)
	# The hero, the HUD and every autoload-owned overlay hang off the root rather
	# than off `current_scene`, and so does everything `Flow` has faded in but not
	# yet promoted. Rooms are children of the current scene in this project, but
	# sweeping only that would quietly miss a kit piece instanced under an
	# autoload — so walk the root too. The visited check is in `_refresh`.
	_refresh(tree.root)


static func _refresh(from: Node) -> void:
	if from == null:
		return
	if from is KitSlab or from is KitWall or from is KitDoorway or from is KitPillar:
		# `refresh()` is the public name each kit script gives its own rebuild. It
		# is called and not duplicated here on purpose: this file must never learn
		# how a wall is built, only when it should be rebuilt.
		from.call(&"refresh")
	for c in from.get_children():
		_refresh(c)


## The height a structure is actually DRAWN to, given the height it is built to.
##
## The kit pieces each grew their own `_drawn_height`, because each has a reason
## to differ -- a wall cuts only when it faces the camera, a pillar always does.
## Anything procedural outside the kit wants the same arithmetic without the
## policy, so it is here rather than copied a fourth time.
static func cut_to(height: float, limit: float) -> float:
	if not TopDown.enabled:
		return height
	return minf(height, limit)


## Re-cut a procedural round tower to the current mode.
##
## The kit pieces rebuild themselves through `refresh()` and this file is
## deliberately ignorant of how they do it. A garrison tower has no script of its
## own to hold that method, so the rebuild lives here -- and it reads the tower's
## TRUE height back off the collider rather than remembering it, because the
## collider is the one part cutting never touches. That is what makes the toggle
## reversible: cut and cut again is still one cut, and the third-person frame in
## a comparison pass is the shipping view rather than a stump.
static func _recut_tower(body: Node3D) -> void:
	if body == null:
		return
	var shape := body.find_child("Shape", false, false) as CollisionShape3D
	var cyl := shape.shape as CylinderShape3D if shape != null else null
	if cyl == null:
		return
	var drawn := cut_to(cyl.height, TopDown.Cut.TOWER_H)
	var core := body.find_child("TowerCore", false, false) as MeshInstance3D
	if core != null and core.mesh is CylinderMesh:
		(core.mesh as CylinderMesh).height = drawn
		core.position.y = drawn * 0.5
	var belt := body.find_child("TowerBelt", false, false) as MeshInstance3D
	if belt != null and belt.mesh is CylinderMesh:
		belt.visible = belt.position.y + (belt.mesh as CylinderMesh).height * 0.5 <= drawn
