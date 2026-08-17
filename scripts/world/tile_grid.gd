class_name TileGrid
extends RefCounted
## The retrofitted tile layer: what the built world looks like on a lattice.
##
## ## Why this is a rasterizer and not a tilemap
##
## Godot's `TileMapLayer` is 2D-only, and in any case this project's world was
## never authored on a grid to begin with. Rooms are floats between 13 m and 27 m
## (`Dungeon.MAZE_ROOM`), corridors are `K.CORRIDOR_W` wide, and `dungeon.gd` is
## 4,000 lines of geometry placed at whatever coordinate the generator's tree
## arrived at. There is no grid to read out — so this one is MEASURED off the
## geometry that exists, at `TopDown.Tiles.CELL`, after it is built.
##
## That direction matters. The obvious retrofit is the other way round: put a
## tilemap underneath and re-author the generator to emit into it. That is a
## rewrite of the single most load-bearing file in the repo, it would throw away
## every authored anchor rule in `FloorDb`, and it would be `CLAUDE.md` §0's
## duplicated metagame — two systems that both decide where a room is. Reading the
## grid OFF the world means the generator stays the one and only authority on
## layout, and this is a derived view of its answer.
##
## ## What it is for
##
## Three readers, all of which currently ask the physics engine or nothing at all:
##
##   * **Walkability.** `is_walkable(world_pos)` is a dictionary lookup where a
##     shapecast was. Enemy steering and any future pathfinder want this.
##   * **The top-down view's own debug.** `TileGridDebug` draws it, which is how
##     anyone can tell whether the rasterization agrees with the room they are
##     looking at. See `CLAUDE.md` §2 — an instrument nobody has pointed at a
##     known answer has never been tested, and a grid you cannot see is exactly
##     that.
##   * **Room-scale queries** — how wide is this space, where are its openings —
##     which `Atlas` answers at ROOM granularity and cannot answer at floor-tile
##     granularity, because it is a schematic of the room graph and says so.
##
## It is deliberately NOT a second copy of the layout. `Atlas` owns the room graph
## and the fog of war; this owns nothing, holds no fog, and is rebuilt from the
## scene whenever anybody wants it. Two maps that can disagree is the failure
## `Atlas`'s own header warns about, and the way this one avoids it is by having
## no state of its own worth disagreeing with.

## cell -> `TopDown.Tiles.Kind`. Sparse: a floor is mostly void and storing the
## void would be storing the whole plane.
var cells: Dictionary[Vector2i, int] = {}

## Cells actually written, as a rect. Zero-sized until something is stamped.
var used: Rect2i = Rect2i()
var _any: bool = false


# --- Coordinates -------------------------------------------------------------

## World XZ -> cell. `floor` and not `round`: a cell owns the half-open square
## from its own corner, so exactly one cell claims any point and there is no
## boundary at which two of them both do.
static func cell_at(world: Vector3) -> Vector2i:
	var c := TopDown.Tiles.CELL
	return Vector2i(int(floor(world.x / c)), int(floor(world.z / c)))


## Cell -> the world point at its CENTRE, on the ground plane.
static func centre_of(cell: Vector2i) -> Vector3:
	var c := TopDown.Tiles.CELL
	return Vector3((float(cell.x) + 0.5) * c, 0.0, (float(cell.y) + 0.5) * c)


# --- Reading -----------------------------------------------------------------

func kind_at(cell: Vector2i) -> int:
	return cells.get(cell, TopDown.Tiles.Kind.VOID)


func is_walkable(world: Vector3) -> bool:
	return TopDown.Tiles.WALKABLE.has(kind_at(cell_at(world)))


func count(kind: int) -> int:
	var n := 0
	for k: Vector2i in cells:
		if cells[k] == kind:
			n += 1
	return n


func size() -> int:
	return cells.size()


# --- Writing -----------------------------------------------------------------

## Stamp one cell, if the new kind outranks what is already there.
##
## **Rank, not last-write-wins.** A doorway's jambs and its opening are stamped by
## the same node in the same pass, floors are stamped under walls that were placed
## on top of them, and the order those arrive in is the order the scene tree
## happens to be walked. Without a rank a door is sealed by whichever wall was
## rasterized after it — silently, and only on some floors, because the tree order
## depends on which anchors the generator placed.
func put(cell: Vector2i, kind: int) -> void:
	if kind == TopDown.Tiles.Kind.VOID:
		return
	if _rank(kind) <= _rank(kind_at(cell)):
		return
	cells[cell] = kind
	if not _any:
		used = Rect2i(cell, Vector2i.ONE)
		_any = true
	else:
		used = used.expand(cell).expand(cell + Vector2i.ONE)


## What may overwrite what. A DOOR is the highest because it is the one kind that
## exists to contradict another — it is a hole punched in a wall, and it has to
## win against the wall it was punched in whichever order they are seen.
static func _rank(kind: int) -> int:
	match kind:
		TopDown.Tiles.Kind.VOID: return 0
		TopDown.Tiles.Kind.FLOOR: return 1
		TopDown.Tiles.Kind.PROP: return 2
		TopDown.Tiles.Kind.WALL: return 3
		TopDown.Tiles.Kind.DOOR: return 4
	return 0


## Stamp every cell whose CENTRE falls inside an axis-aligned rectangle given in
## `piece`'s own local frame, on the XZ plane.
##
## Local and not world, because the kit is rotated: a room's east wall is the same
## node as its north wall turned 90°, and stamping a world-space box round it
## would claim the whole square it spans. Walking the world AABB and transforming
## each candidate centre BACK into local space handles any rotation, including the
## 4° cants in `garrison_art_pass`.
func stamp(piece: Node3D, lo: Vector2, hi: Vector2, kind: int) -> void:
	if piece == null or not piece.is_inside_tree():
		return
	var xf := piece.global_transform
	var inv := xf.affine_inverse()

	# World extent of the local rect: transform its four corners and take the box
	# around them. Four corners is exact for a rectangle under any rotation about
	# Y, which is the only rotation the kit uses on a footprint.
	var corners := [
		xf * Vector3(lo.x, 0.0, lo.y), xf * Vector3(hi.x, 0.0, lo.y),
		xf * Vector3(lo.x, 0.0, hi.y), xf * Vector3(hi.x, 0.0, hi.y),
	]
	var wmin := Vector2(INF, INF)
	var wmax := Vector2(-INF, -INF)
	for p: Vector3 in corners:
		wmin.x = minf(wmin.x, p.x); wmin.y = minf(wmin.y, p.z)
		wmax.x = maxf(wmax.x, p.x); wmax.y = maxf(wmax.y, p.z)

	var c0 := cell_at(Vector3(wmin.x, 0.0, wmin.y))
	var c1 := cell_at(Vector3(wmax.x, 0.0, wmax.y))
	# Half a cell of slack on the test, so a wall thinner than one cell still
	# claims the cell it runs through instead of falling between two centres.
	# `KitStyle.WALL_THICKNESS` is 0.4 m against a 0.5 m cell, which is exactly
	# that case and is most of the walls in the game.
	var slack := TopDown.Tiles.CELL * 0.5
	for x in range(c0.x, c1.x + 1):
		for y in range(c0.y, c1.y + 1):
			var cell := Vector2i(x, y)
			var local := inv * centre_of(cell)
			if local.x >= lo.x - slack and local.x <= hi.x + slack \
					and local.z >= lo.y - slack and local.z <= hi.y + slack:
				put(cell, kind)


# --- Rasterizing the built world ---------------------------------------------

## Read a built scene and return the grid it implies.
##
## Two passes and not one, and the pass order is the point: everything that lays
## FLOOR is stamped before anything that lays WALL or DOOR. `put`'s rank makes the
## result independent of tree order within a pass, but a floor slab stamped after
## a wall would still be asking rank to arbitrate a question that has an obvious
## answer — the walls stand ON the floor.
static func rasterize(root: Node) -> TileGrid:
	var g := TileGrid.new()
	if root == null:
		return g
	g._pass(root, true)
	g._pass(root, false)
	return g


func _pass(n: Node, floors: bool) -> void:
	if floors:
		# A ledge and a step platform are floors you stand on; a ceiling is not.
		# `solid` is the kit's own word for "this slab is real collision", and a
		# decorative slab is not somewhere a body can be.
		if n is KitSlab and not bool(n.get(&"ceiling")) and bool(n.get(&"solid")):
			var s: Vector2 = n.get(&"size")
			stamp(n as Node3D, -s * 0.5, s * 0.5, TopDown.Tiles.Kind.FLOOR)
	else:
		if n is KitWall:
			_stamp_wall(n as Node3D)
		elif n is KitDoorway:
			_stamp_doorway(n as Node3D)
		elif n is KitPillar:
			_stamp_pillar(n as Node3D)
	for c in n.get_children():
		_pass(c, floors)


## A wall run. Local frame per `KitWall`'s header: along local X, finished face
## down +Z, slab behind it in -Z.
func _stamp_wall(w: Node3D) -> void:
	var hl: float = float(w.get(&"length")) * 0.5
	var back: float = float(w.get(&"thickness"))
	var front: float = maxf(float(w.get(&"relief")), float(w.get(&"plinth_relief")))
	stamp(w, Vector2(-hl, -back), Vector2(hl, front), TopDown.Tiles.Kind.WALL)


## A doorway: two jambs of WALL with a run of DOOR between them.
##
## The DOOR run is stamped second and outranks WALL, so the order here is belt and
## braces rather than load-bearing — but the widths must be measured off the same
## numbers `_rebuild` builds the collision from, or the grid will report a door
## the hero cannot walk through, or a wall he can.
func _stamp_doorway(d: Node3D) -> void:
	var hs: float = float(d.get(&"span")) * 0.5
	var ho: float = float(d.get(&"opening_w")) * 0.5
	var back: float = float(d.get(&"thickness"))
	var front: float = float(d.get(&"frame_depth"))
	stamp(d, Vector2(-hs, -back), Vector2(hs, front), TopDown.Tiles.Kind.WALL)
	stamp(d, Vector2(-ho, -back), Vector2(ho, front), TopDown.Tiles.Kind.DOOR)


## A pillar blocks, so it is WALL and not PROP. `PROP` means floor with something
## standing on it that a body may still occupy — a pot, a torch bracket — and a
## column is not that however decorative it looks from above.
func _stamp_pillar(p: Node3D) -> void:
	var half: float = (float(p.get(&"width")) + float(p.get(&"band_flare"))) * 0.5
	stamp(p, Vector2(-half, -half), Vector2(half, half), TopDown.Tiles.Kind.WALL)
