class_name TileGridDebug
extends Node3D
## Draws a `TileGrid` as flat coloured quads just above the floor, so the
## rasterization is a thing somebody can LOOK at.
##
## This exists because of `CLAUDE.md` §2's rule about instruments. A tile grid is
## a derived view of geometry the player never sees directly, and every way of
## checking it that stays inside the code — counting cells, asserting a door is
## walkable — is the grid marking its own homework. The failure mode this catches
## is the one that cost `garrison_art_pass` and `perf_probe` real time: a
## measurement that is confidently, silently, about the wrong thing. If the walls
## drawn here do not sit on the walls in the frame, the rasterizer is wrong, and
## you can see that in one glance and in no other way.
##
## One `MeshInstance3D` with a single ArrayMesh, not a node per cell: a floor is
## tens of thousands of cells and that many nodes is a stalled editor.

## Metres above the floor plane. Enough to beat z-fighting against a floor slab
## whose top face is at exactly y = 0, low enough to read as painted on it.
const LIFT := 0.03

var _grid: TileGrid
var _mi: MeshInstance3D


## Build the overlay for `grid`. Call again to replace it.
func show_grid(grid: TileGrid) -> void:
	_grid = grid
	_rebuild()


## Rasterize `root` and draw the result. The convenience path a director wants.
func show_scene(root: Node) -> void:
	show_grid(TileGrid.rasterize(root))


func grid() -> TileGrid:
	return _grid


func _rebuild() -> void:
	if _mi == null:
		_mi = MeshInstance3D.new()
		_mi.name = "Cells"
		# Unshaded and never shadowed: this is a diagram drawn over the world, and
		# a diagram that takes the room's lighting is unreadable in exactly the
		# dark rooms it is most wanted in.
		_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_mi)
	if _grid == null:
		_mi.mesh = null
		return

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var c := TopDown.Tiles.CELL
	# A hair under a full cell so neighbouring quads leave a hairline between
	# them. Without the gap a room of FLOOR is one flat wash and you cannot see
	# the lattice at all — which is most of what this is for.
	var half := c * 0.46
	for cell: Vector2i in _grid.cells:
		var kind: int = _grid.cells[cell]
		st.set_color(TopDown.Tiles.DEBUG_COLOUR[kind])
		var p := TileGrid.centre_of(cell) + Vector3.UP * LIFT
		# Wound counter-clockwise seen from above, so the quad faces +Y and is
		# lit — CULL_DISABLED covers the other side, but getting the winding right
		# means the normal is right for anything that later asks.
		st.set_normal(Vector3.UP)
		var a := p + Vector3(-half, 0.0, -half)
		var b := p + Vector3(half, 0.0, -half)
		var d := p + Vector3(half, 0.0, half)
		var e := p + Vector3(-half, 0.0, half)
		st.add_vertex(a); st.add_vertex(e); st.add_vertex(d)
		st.add_vertex(a); st.add_vertex(d); st.add_vertex(b)
	st.set_material(mat)

	var mesh := ArrayMesh.new()
	st.commit(mesh)
	_mi.mesh = mesh
