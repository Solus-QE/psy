class_name CityPlan
extends RefCounted
## The desk city as data: its blocks, lots and buildings, in stud units.
## Replays MiniatureCity._build's random sequence call for call (without
## building anything), so a plan from the same seed is the same city: the
## Imagined City (Milestone 8) is built from it at full size.
##
## tests/city_test.gd checks that every building here matches the miniature's
## (same order, height and colour). If MiniatureCity._build changes how it uses
## its random numbers, change generate() the same way.
##
##   generate(seed, studs_x, studs_z) -> {
##     "cells": Vector2i, "studs": Vector2i,
##     "blocks": [{cell: Vector2i, rect: Rect2i, kind: "tower"|"park"|"lots",
##                 lots: [Rect2i], buildings: [index into instances], tower?: Rect2i}],
##     "instances": [{type: "building"|"tower"|"park", rect: Rect2i, bricks, height,
##                    color: Color, tiered, tier_bricks, chimney, block: int}]   (build order)
##   }

const CELL := MiniatureCity.CELL
const ROAD := MiniatureCity.ROAD
const BRICK := MiniatureCity.BRICK
const PLATE := MiniatureCity.PLATE
const TOWER_BRICKS := 40
const SPIRE_BRICKS := 8


static func generate(seed_value: int, studs_x: int = 80, studs_z: int = 60) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var palette: Array = MiniatureCity.PALETTE
	var cells_x := studs_x / CELL
	var cells_z := studs_z / CELL
	# _build_roads: ten parked cars.
	for k in 10:
		var along_z := rng.randf() < 0.5
		rng.randi() # colour
		if along_z:
			rng.randi_range(1, cells_x - 1)
			rng.randi_range(2, studs_z - 6)
		else:
			rng.randi_range(1, cells_z - 1)
			rng.randi_range(2, studs_x - 6)
	var instances: Array = []
	var blocks: Array = []
	for cx in cells_x:
		for cz in cells_z:
			var landmark := cx == cells_x / 2 and cz == cells_z / 2
			var sx := cx * CELL + ROAD / 2
			var sz := cz * CELL + ROAD / 2
			var span := CELL - ROAD
			var block := {"cell": Vector2i(cx, cz), "rect": Rect2i(sx, sz, span, span), "kind": "lots", "lots": [], "buildings": []}
			var bi := blocks.size()
			blocks.append(block)
			if landmark:
				block.kind = "tower"
				var tower := Rect2i(sx + span / 2 - 3, sz + span / 2 - 3, 6, 6)
				block["tower"] = tower
				rng.randf() # window seed
				instances.append({"type": "tower", "rect": tower, "bricks": TOWER_BRICKS,
					"height": TOWER_BRICKS * BRICK + SPIRE_BRICKS * BRICK, "color": Color(0.52, 0.44, 0.32), "block": bi})
				var b1 := rng.randi_range(4, 7)
				_building(rng, palette, instances, block, bi, sx, sz, 5, span, b1)
				var b2 := rng.randi_range(4, 7)
				_building(rng, palette, instances, block, bi, sx + span - 5, sz, 5, span, b2)
				continue
			var centre := Vector2(studs_x, studs_z) * 0.5
			var dist := (Vector2(sx + span * 0.5, sz + span * 0.5) - centre).length() / centre.length()
			if rng.randf() < 0.18:
				block.kind = "park"
				for k in rng.randi_range(4, 8):
					var tx := rng.randi_range(1, span - 2)
					var tz := rng.randi_range(1, span - 2)
					if absi(tx - tz) < 3:
						continue
					rng.randf_range(0.8, 1.3)
				rng.randf() # phase
				rng.randf() # window seed
				instances.append({"type": "park", "rect": block.rect, "bricks": 6, "height": BRICK * 6.0,
					"color": Color(0.1, 0.3, 0.1), "block": bi})
				continue
			var lots: Array[Rect2i] = [Rect2i(sx, sz, span, span)]
			for i in rng.randi_range(1, 3):
				var lot: Rect2i = lots.pop_at(rng.randi() % lots.size())
				var horizontal := lot.size.x >= lot.size.y
				var length := lot.size.x if horizontal else lot.size.y
				if length < 8:
					lots.append(lot)
					continue
				var cut := rng.randi_range(4, length - 4)
				if horizontal:
					lots.append(Rect2i(lot.position.x, lot.position.y, cut, lot.size.y))
					lots.append(Rect2i(lot.position.x + cut, lot.position.y, lot.size.x - cut, lot.size.y))
				else:
					lots.append(Rect2i(lot.position.x, lot.position.y, lot.size.x, cut))
					lots.append(Rect2i(lot.position.x, lot.position.y + cut, lot.size.x, lot.size.y - cut))
			block.lots = lots
			for lot in lots:
				var base := lerpf(26.0, 6.0, dist)
				var bricks := int(clampf(base * rng.randf_range(0.5, 1.3), 3.0, 34.0))
				_building(rng, palette, instances, block, bi, lot.position.x + 1, lot.position.y + 1, lot.size.x - 2, lot.size.y - 2, bricks)
	return {"cells": Vector2i(cells_x, cells_z), "studs": Vector2i(studs_x, studs_z), "blocks": blocks, "instances": instances}


static func _building(rng: RandomNumberGenerator, palette: Array, instances: Array, block: Dictionary, bi: int,
		sx: int, sz: int, w: int, d: int, bricks: int) -> void:
	if w < 2 or d < 2:
		return
	var tiered := false
	if bricks > 14 and w >= 6 and d >= 6:
		tiered = rng.randf() < 0.65
	var tier_bricks := 0
	if tiered:
		tier_bricks = int(bricks * rng.randf_range(0.45, 0.65))
	var chimney := rng.randf() < 0.4
	if chimney:
		rng.randf() # chimney position
	var color: Color = palette[rng.randi() % palette.size()]
	rng.randf() # breathing phase
	rng.randf() # window seed
	(block.buildings as Array).append(instances.size())
	instances.append({"type": "building", "rect": Rect2i(sx, sz, w, d), "bricks": bricks,
		"height": bricks * BRICK + PLATE, "color": color, "tiered": tiered, "tier_bricks": tier_bricks,
		"chimney": chimney, "block": bi})
