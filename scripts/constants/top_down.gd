class_name TopDown
extends RefCounted
## THE TOP-DOWN VIEW'S TUNING FILE, and the one switch that turns the view on.
##
## The game was authored against an Ocarina-of-Time orbiting third-person rig
## (`GameCamera`, `refs/REFERENCE.md` §1). This file is the config for the other
## view it can be played in: a fixed-yaw, fixed-pitch, ORTHOGRAPHIC camera looking
## down on the floor — 3D engine, 2D read.
##
## ## Isometric, and not the ALTTP view it started as
##
## Worth stating plainly because the two get conflated: **A Link to the Past is
## not isometric.** It is an axis-aligned three-quarter view — north is up, walls
## run flat across the screen, and you see the south face of every north wall.
## True isometric rotates the camera 45° in YAW so the world's axes run diagonally
## across the picture, which is Diablo, Hades, and the modern 3D-engine dungeon
## crawler generally.
##
## This project targets the isometric one (owner decision, issue #213). The reason
## it is worth the difference: every prop, wall and body in here is real 3D
## geometry, and an axis-aligned view shows exactly one face of all of it. Turn
## the yaw 45° and two faces of everything read at once, so a pillar is a volume
## rather than a rectangle.
##
## ## Reading a path
##
##     TopDown.enabled                 is the view on right now
##     TopDown.Camera.PITCH            degrees the eye sits above horizontal
##     TopDown.Camera.SPAN             metres of world across the frame's HEIGHT
##     TopDown.Walls.VISUAL_H          how tall a wall DRAWS (it still blocks)
##     TopDown.Tiles.CELL              metres per tile cell
##
## ## Why the movement stick needs no code at all
##
## `Hero._camera_relative` already reads the stick in SCREEN space and rotates it
## by the LIVE camera's yaw (`docs/CONTRACT.md` §4). That rotation is correct for
## ANY fixed yaw, 45° included: screen-up becomes the world's north-west diagonal,
## which is precisely what up means in an isometric picture. So the walking
## controls cost nothing, and `YAW` may be retuned without touching the hero.
##
## What does NOT come free is everything else the controls derive from the camera
## — the aim ray, the guard stance's camera-facing, first person, and recentre.
## Those are reworked in `Hero` and `HeroRanged`; see `TopDown.Controls`.
##
## `YAW` must still be a CONSTANT rather than something a room may spin, because
## the player's controls are read through it. Spin the camera and their stick
## spins with it mid-stride.
##
## The one thing that would break the stick outright is a pitch of exactly 90°:
## `flat(-basis.z)` of a camera looking straight down is the zero vector and the
## hero falls through to a fallback that reads the camera's UP. `PITCH` is capped
## well below that, which an isometric view wants anyway — at 90° every wall
## flattens to a line and the volume the yaw was turned for disappears.

## Is the top-down view on. A `static var` and not a `const` because it is the one
## thing here that changes at runtime — the dev console toggles it for an A/B, and
## `tools/directors/topdown_look.gd` flips it to shoot both views of one room.
##
## **A static var rather than a new autoload, deliberately.** An autoload is a
## line in `project.godot`, and `CLAUDE.md` §3's last row is about what `--import`
## does to that file every single time it runs. Nothing here needs a node, a
## `_ready`, or a signal; it needs one boolean every script can see.
static var enabled: bool = true


## The eye: where it sits, how it is aimed, and how it chases the hero.
class Camera:
	## Degrees above horizontal.
	##
	## **True isometric is 35.264°** — `atan(1 / sqrt(2))`, the angle at which a
	## unit cube's three visible faces are equal and the projected grid is the 2:1
	## diamond of isometric pixel art. It is the purist answer and it is not the
	## one here: at 35° the near walls are enormous, the floor is a shallow band,
	## and a combat game loses the thing a plan view is actually for — seeing what
	## is about to reach you.
	##
	## 52° is the working compromise the modern 3D dungeon crawler settles near:
	## steep enough that the floor dominates and telegraphs are readable, shallow
	## enough that two faces of every prop still read as volume. The isometry is
	## in the YAW; this only decides how much floor you get.
	const PITCH := 52.0

	## True isometric's pitch, kept as the documented alternative rather than as a
	## comment somebody has to recompute. Nothing reads it — set `PITCH` to it.
	const PITCH_TRUE_ISOMETRIC := 35.264

	## The compass direction the eye sits in, as an `_orbit_dir` yaw, in RADIANS.
	##
	## 45° is the whole isometry. It puts the eye over the room's south-east
	## corner, so the world's X and Z axes run diagonally across the screen and
	## every wall shows two faces instead of one.
	##
	## It also fixes, permanently, WHICH walls are in the way — and that is worth
	## saying out loud because it is what makes the cutaway cheap. A camera that
	## could orbit would need per-room wall fading, since any wall might become the
	## near one. A pinned yaw means the near walls are the south and east ones, in
	## every room, on every floor, forever. `Cutaway.faces_away` is that test and
	## it is a dot product against this constant.
	const YAW := PI * 0.25

	## Metres of world across the frame's HEIGHT. This is `Camera3D.size` — an
	## orthographic camera's one framing number, and the top-down equivalent of a
	## boom length.
	##
	## **Set from how big the HERO comes out, not from how much room fits.** That
	## is the lesson of the first framing pass, which reasoned from the room —
	## "hold the widest floor" — got 20 m, and produced a 37-pixel hero in a 720p
	## frame with most of the picture black.
	##
	## The arithmetic, because it is not obvious and it is worth being able to
	## redo. An orthographic camera pitched `PITCH` above horizontal projects a
	## vertical object of height h to `h * cos(PITCH)` of screen height. So at 52°
	## the 1.65 m hero occupies 1.02 m of the SPAN, and his height in pixels is
	## `720 * 1.02 / SPAN`. 12 m puts him at 61 px, which is about where the
	## modern isometric action game sits — big enough to read a facing and an
	## animation, small enough that his surroundings are the subject.
	##
	## What that costs: 12 m against 16:9 is 21.3 m across, and an ordinary 16 m
	## room presents its 22.6 m diagonal to a 45° camera. So a room no longer
	## quite fits, and the 27 m maze room is not close. That is the correct trade
	## and not a regression — the frame follows the hero, and a span wide enough
	## to hold the largest room in the game makes him a speck in the other ninety.
	const SPAN := 12.0

	## Orthographic, not a long lens. ALTTP has no vanishing point: two identical
	## pots at opposite ends of a room are the same number of pixels, and a wall's
	## visible face is the same depth at the top of the screen as at the bottom.
	## A perspective camera pulled far back approximates that and still splays the
	## room's corners outward, which is the exact cue that reads as "3D".
	##
	## `ScreenPresent._sync` already copies `projection` and `size` onto its proxy,
	## so the capture path needs no change to photograph this.
	const ORTHOGRAPHIC := true

	## How far back along the view ray the eye is parked. An orthographic camera's
	## position does not change the framing at all — only what falls outside near
	## and far. So this is a CLIPPING number, not a composition one: far enough
	## that nothing in a room is behind the near plane.
	const PULLBACK := 40.0
	const NEAR := 0.05
	const FAR := 140.0

	## Seconds for the camera to close the gap to the hero, exponentially. Lower
	## is snappier. The third-person rig speed-gates its follow so it barely moves
	## at a standstill (`GameCamera.lag_idle_scale`); a plan view wants the
	## opposite — a steady, unaccelerating drift, because at this pitch a camera
	## that surges reads as the ROOM sliding rather than the hero walking.
	const LAG := 0.22

	## Metres the hero may stray from frame centre before the camera follows at
	## all. A small deadzone is what stops the whole floor plan twitching under a
	## dodge roll or a knockback.
	const DEADZONE := 0.55

	## How far ahead of the hero's motion the frame leads, in metres, and how many
	## seconds that lead takes to swing around. Look-ahead is what buys reaction
	## time in a plan view: at 62° the bottom of the frame is much closer to the
	## hero than the top, so walking south is walking at a wall you cannot see yet.
	const LEAD := 2.1
	const LEAD_TIME := 0.55

	## Extra lead, in metres, toward a locked-on target — the plan-view answer to
	## the third-person rig's Battle1 framing. It cannot swing the eye onto the
	## hero→target line the way `GameCamera._apply_battle` does, because that would
	## rotate the floor plan under the player's thumb; it puts the pair of them in
	## frame together instead.
	const LOCK_LEAD := 2.6

	## The hero sits this far below frame centre, in metres, so that more of the
	## room ahead of him is on screen than behind him. Zero centres him exactly.
	const RISE := 1.0

	## The eye's direction from the at-point, flattened to the ground and
	## normalized. The camera is in THIS direction from whatever it is looking at.
	##
	## A function and not a `const`: `CLAUDE.md` §3 has a row about what a const
	## may hold, and a `Vector3` built from `sin`/`cos` of another const is not a
	## constant expression. Everything that needs to know which way the camera is
	## reads this rather than re-deriving 45° — one answer, one place.
	static func ground_dir() -> Vector3:
		return Vector3(sin(YAW), 0.0, cos(YAW)).normalized()


## What the world DRAWS in this view, as opposed to what it collides with. The
## split is the whole trick: a plan view has to see into a room whose walls and
## roof are, from above, exactly in the way.
class Cut:
	## Ceilings and roofs draw nothing. Their COLLIDERS stay — a ceiling is what
	## stops an arrow leaving the room, and a hero who could walk out from under
	## the world because the view changed would be a physics change dressed as a
	## camera one.
	const HIDE_CEILINGS := true

	## Walls draw to this height instead of their built one. `KitWall` keeps its
	## full-height collision box, so this is purely what the eye sees.
	##
	## 2.05 m is just over the hero's 1.65 m: tall enough to read as a wall you
	## cannot step over and to hide his feet behind it when he stands to the north
	## of one, short enough that a 7 m room's north wall no longer eats the top
	## third of the picture. This is ALTTP's own answer — its walls are about one
	## and a half Links tall.
	const WALL_H := 2.05

	## Doorways get the same treatment, and their lintel goes with them: a header
	## drawn over a 2 m opening in a plan view is a black bar across the doorway.
	const DOOR_H := 2.05

	## Pillars and columns are cut to the same line, for the same reason.
	const PILLAR_H := 2.35

	## Free-standing towers, cut like a wall rather than lidded like a roof.
	##
	## A gate tower is 7 m of solid stone standing between the camera and the
	## courtyard, so hiding its cap only opens the top of a chimney -- the
	## measured garrison frame still lost a quarter of its width to two grey
	## cylinders. Cut, it reads as the tower's FOOTPRINT, which is what a plan
	## view of a tower is.
	##
	## Deliberately taller than `WALL_H`: a tower that cuts to exactly the wall
	## height stops being a tower and becomes a bulge in the wall, and the
	## silhouette hierarchy is most of what tells you where the gate is.
	const TOWER_H := 2.6


## The retrofitted tile layer. See `scripts/world/tile_grid.gd` for what fills it.
class Tiles:
	## Metres per cell, as a SUBDIVISION of the project's existing tile.
	##
	## `K.TILE` is 2.0 m and predates this file — `K.CORRIDOR_W` is two of them.
	## So the pitch is not this file's to invent: `CLAUDE.md` §6.1 is explicit that
	## a number `K` owns stays in `K` and the config references it, because two
	## tables answering one question is how they drift apart. What IS this file's
	## business is the resolution the grid is rasterized at, and that is a quarter
	## tile.
	##
	## Why a quarter and not a whole one: the kit is not built on the tile. Rooms
	## are floats between 13 m and 27 m, and a `KitStyle.WALL_THICKNESS` wall is
	## 0.4 m — thinner than a whole tile, so at 2.0 m a wall either swallows a
	## cell of the floor it borders or vanishes between two. At 0.5 m a wall is one
	## cell and a `K.DOOR_W` opening is nearly five, which is what keeps a door
	## from sealing itself when its edges land off the lattice. It is also close to
	## the hero's own radius, so "the cell under him is walkable" and "he fits
	## there" are nearly the same statement.
	const CELL := K.TILE / 4.0

	## Cells beyond the world's own extent that the grid still allocates, so a
	## rasterizer that rounds outward never indexes off the end of its own map.
	const MARGIN := 4

	## The kinds a cell may be. Deliberately a short closed set, for the same
	## reason `Atlas`'s marker list is short: this is a schematic the AI, the map
	## and the debug overlay all read, and a vocabulary nobody can hold in their
	## head is a vocabulary that grows a second meaning per caller.
	enum Kind {
		VOID,   ## nothing built here; outside the floor
		FLOOR,  ## walkable
		WALL,   ## built and blocking
		DOOR,   ## a gap in a wall; walkable, and a seam between two spaces
		PROP,   ## floor with something standing on it
	}

	## Cells whose kind a body may stand on.
	const WALKABLE: Array[int] = [Kind.FLOOR, Kind.DOOR, Kind.PROP]

	## Colours the debug overlay draws each kind in. Index by `Kind`.
	const DEBUG_COLOUR: Array[Color] = [
		Color(0.0, 0.0, 0.0, 0.0),
		Color(0.35, 0.55, 0.75, 0.55),
		Color(0.85, 0.35, 0.30, 0.75),
		Color(0.95, 0.80, 0.30, 0.80),
		Color(0.45, 0.80, 0.50, 0.65),
	]
