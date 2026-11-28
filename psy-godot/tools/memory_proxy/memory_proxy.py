#!/usr/bin/env python3
"""Local LLM proxy for psy-godot's memory generator.

The game POSTs a natural-language description of an imagined memory to this
proxy; the proxy asks an LLM (any OpenAI-compatible chat-completions API,
OpenRouter by default) for a scene specification constrained by
schemas/memory_scene.schema.json and returns it as JSON.

Why a proxy: API keys must never live in the game client. The key is read
from this process's environment only and is never logged or echoed back.
The game re-validates everything it receives (MemorySpecValidator), so this
proxy is a convenience, not a trust boundary.

    cp tools/memory_proxy/.env.example tools/memory_proxy/.env   # gitignored
    # put OPENROUTER_API_KEY=... (and optionally MEMORY_LLM_MODEL=...) in it
    python3 tools/memory_proxy/memory_proxy.py

    # or use real environment variables, which take precedence over .env:
    export OPENROUTER_API_KEY=...
    export MEMORY_LLM_MODEL=<model id from openrouter.ai/models>   # default: google/gemini-2.5-flash
    python3 tools/memory_proxy/memory_proxy.py --mock     # no key, returns example specs

Endpoints:
    POST /v1/memory   {"description": "..."} -> {"ok": true, "spec": {...}, "model": "..."}
    POST /v1/chat     {"messages": [...], "max_tokens": n, "json": bool}
                      -> {"ok": true, "content": "...", "model": "..."}
                      Short, capped chat completions for the voice director
                      (tools/voice_director). Model: VOICE_LLM_MODEL, default
                      MEMORY_LLM_MODEL. Never changes memory generation.
    POST /v1/perception {"description": "...", "previous": {"families": {...}}?}
                      -> {"ok": true, "reading": {"families", "phrases", "summary"}, "model": "..."}
                      Reads a description of a perceptual experience ("the walls
                      were breathing") as levels of the game's perception effects
                      (the Perception Studio). Model: VOICE_LLM_MODEL, default
                      MEMORY_LLM_MODEL. Mock mode uses data/perception_lexicon.json.
    GET  /health      -> {"ok": true, "mock": bool, "model": "...", "chat_model": "..."}

Standard library only.
"""

from __future__ import annotations

import argparse
import ipaddress
import json
import logging
import os
import re
import sys
import threading
import time
import urllib.error
import urllib.request
from dataclasses import dataclass, field
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = ROOT / "schemas" / "memory_scene.schema.json"
CATALOG_PATH = ROOT / "data" / "asset_catalog.json"
EXAMPLES_DIR = ROOT / "data" / "memories" / "examples"
LEXICON_PATH = ROOT / "data" / "perception_lexicon.json"


_CATALOG_ALIASES: dict[str, str] = {
    "tv": "crt_tv",
    "television": "crt_tv",
    "couch": "sofa",
    "bed": "bed_double",
    "table": "dining_table",
    "desk": "study_desk",
    "chair": "chair_wooden",
    "computer": "crt_monitor",
    "monitor": "crt_monitor",
    "pc": "desktop_pc",
    "phone": "cell_phone",
    "telephone": "cell_phone",
    "lamp": "street_lamp",
    "streetlamp": "street_lamp",
    "car": "sedan_car",
    "truck": "pickup_truck",
    "train": "commuter_train",
    "subway": "subway_car",
    "boat": "rowboat",
    "tree": "oak_tree",
    "pine": "pine_tree",
    "rock": "boulder",
    "stone": "rock_small",
    "crate": "wooden_crate",
    "box": "cardboard_box",
    "barrel": "metal_barrel",
    "arcade": "arcade_cabinet",
    "refrigerator": "fridge",
    "sink": "kitchen_sink",
    "stove": "kitchen_stove",
    "oven": "kitchen_stove",
    "bookshelf": "bookshelf_tall",
    "bookcase": "open_bookcase",
    "bench": "park_bench",
    "pew": "wooden_pew",
    "mug": "coffee_mug",
    "cup": "coffee_cup",
    "painting": "framed_painting",
    "clock": "wall_clock",
    "lantern": "oil_lantern",
    "dumpster": "dumpster_closed",
    "bar_stool": "stool_wooden",
    "counter": "kitchen_counter",
    "sconce": "wall_sconce",
}


def _load_asset_catalog() -> tuple[dict[str, dict], str]:
    """Load data/asset_catalog.json and format a compact grouped palette for prompts."""
    if not CATALOG_PATH.exists():
        return {}, ""
    try:
        data = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}, ""
    assets = data.get("assets") if isinstance(data, dict) else None
    if not isinstance(assets, list):
        return {}, ""
    by_id: dict[str, dict] = {}
    cats: dict[str, list[str]] = {}
    for entry in assets:
        if not isinstance(entry, dict):
            continue
        aid = str(entry.get("id", "")).strip()
        if not aid:
            continue
        by_id[aid] = entry
        flags: list[str] = []
        anchor = str(entry.get("anchor", "floor")).strip()
        if anchor != "floor":
            flags.append(anchor)
        if float(entry.get("surface_top", -1.0)) > 0.0:
            flags.append("surface")
        if str(entry.get("emissive", "none")).strip() != "none":
            flags.append("lit")
        label = f"{aid}[{','.join(flags)}]" if flags else aid
        cat = str(entry.get("category", "misc")).strip()
        cats.setdefault(cat, []).append(label)
    lines = [f"- {cat}: {', '.join(cats[cat])}" for cat in sorted(cats)]
    return by_id, "\n".join(lines)


CATALOG_BY_ID, CATALOG_PALETTE_TEXT = _load_asset_catalog()


def resolve_catalog_id(raw_id: str) -> str:
    """Resolve an exact catalog ID, alias, or simple plural against CATALOG_BY_ID."""
    if not raw_id or not CATALOG_BY_ID:
        return ""
    norm = raw_id.strip().lower().replace("-", "_").replace(" ", "_")
    if norm in CATALOG_BY_ID:
        return norm
    if norm in _CATALOG_ALIASES and _CATALOG_ALIASES[norm] in CATALOG_BY_ID:
        return _CATALOG_ALIASES[norm]
    if norm.endswith("s") and len(norm) > 3:
        singular = norm[:-1]
        if singular in CATALOG_BY_ID:
            return singular
        if singular in _CATALOG_ALIASES and _CATALOG_ALIASES[singular] in CATALOG_BY_ID:
            return _CATALOG_ALIASES[singular]
    return ""

DEFAULT_BASE_URL = "https://openrouter.ai/api/v1"
DEFAULT_MODEL = "google/gemini-2.5-flash"
MAX_REQUEST_BYTES = 16 * 1024
MAX_DESCRIPTION = 4000
MAX_SPEC_BYTES = 128 * 1024
MAX_UPSTREAM_BYTES = 512 * 1024
# /v1/chat (voice dialogue): small, cheap, bounded.
MAX_CHAT_MESSAGES = 16
MAX_CHAT_CHARS = 16000
MAX_CHAT_TOKENS = 200
DEFAULT_CHAT_RPM = 40

log = logging.getLogger("memory_proxy")

SPATIAL_PLAN_PROMPT = """\
You are a Lead Spatial Director planning an unforgettable, physically grounded \
3D memory scene from a player's description before another specialist builds the \
final engine JSON. You will be given a **3D Asset Catalog** of curated textured `.glb` models. \
Plan ONE cohesive JSON blueprint with:
- "title": evocative 2-5 word title
- "setting_type": one of "interior", "exterior", or "hybrid_street" \
(outdoor/street/mountain/beach/forest/station/alley memories MUST be "exterior" or "hybrid_street" with open_sky zones—NEVER trap outdoor prompts indoors!)
- "mood": one of calm, melancholy, uneasy, dread, nostalgic, serene, feverish
- "time_of_day": dawn, day, dusk, night, or void
- If the same place is explicitly described in daylight and at night, plan the same geometry +with a day/night cycle. Include both times in required_elements.
- "weather": none, rain, drizzle, storm, snow, ash, dust, or leaves
- "required_elements": concise JSON array listing EVERY specific noun, colour, material, \
exact counts, positions/relationships, quoted or spoken sign text, and weather/lighting details \
from the player's prompt. Preserve those details before adding any scenery.
- "narrative_core": the single deeply personal focal object ("memory_core") anchored \
far from spawn or in the final chamber, plus a short poignant inscription/note
- "zones": 1 to 5 non-overlapping connected rooms/areas with exact "id", "name", \
"center" [x, 0, z], "size" [w, h, d], wall connections ("portals": [{to_zone, wall, style}]), \
distinct floor/wall/ceiling materials, "open_sky": true|false, and roof_kind. Adjacent zones MUST \
share a flush wall edge within 0.5m (e.g. north zone centered at z=-d2/2 meets south zone centered \
at z=+d1/2 along z=0) so portals walk cleanly through!
- "planned_assets": 10 to 25 exact catalog IDs from the 3D Asset Catalog that will populate every zone \
(furniture, seating, tables, electronics, vehicles, trees, lamps, food, wall/ceiling fixtures, clutter).
- "custom_prefabs": 0 to 4 bespoke sculpted prefabs ONLY for quoted text signage (`sign_text`), \
custom wall murals (`art_canvas`), or hero objects absent from the 3D Asset Catalog (NEVER waste custom primitive boxes on furniture/vehicles/trees/lamps that already exist in the Asset Catalog!).
- "zone_dressings": structured **spatial vignettes** per zone — focal seating groups (`around_object`), \
desk/tabletop/counter surface clusters (`on_object`), wall/ceiling fixtures, weather/puddles, and doorway clear zones.

Output ONLY valid JSON. Be hyper-faithful to every concrete object, colour, spatial relationship, \
weather, text sign, and mood in the player's prompt."""

SYSTEM_PROMPT = """\
You build explorable, cinematic 3D worlds in Compositional v2 JSON for a \
psychological memory visualizer. Convert the player's imagined memory (and optional \
Spatial Plan) into ONE JSON object following the JSON Schema below (prefer `schema_version: 2` \
with connected `layout.zones`, curated 3D `.glb` assets from the Asset Catalog, and intentional vignettes). \
Output ONLY raw JSON: no prose, no markdown fences.

Player Details:
- Treat explicit objects, counts, colors, placement relationships, weather, and sign wording as requirements.
- Use architecture.wall_color for an explicit interior wall hue, or layout.zones[].wall_color for one area.
- Place sign_text in a prefab that appears in objects. Use the wording the player supplied, including when spoken.
- Keep a clear route from spawn to the requested focal details. Add atmosphere around those details.

Coordinate & Orientation Rules (CRITICAL):
- Godot convention: -Z is FRONT / away from player spawn at south looking north; +Y is UP; yaw `0` faces -Z, `90` faces -X (west), `180` faces +Z (south), `-90` faces +X (east).
- `sign_text` and `art_canvas` parts natively face -Z cleanly (NEVER rotate `[0, 180, 0]` to face front!).
- When mounting an object with `"anchor": "wall"`, the engine automatically rotates local -Z inward \
from that wall into the room—author wall signs/posters/wall props with local `rot: [0, 0, 0]`!
- Zone-local vs World coords: when `layout.zones` is present, `objects[].position` with `"zone": "<id>"` \
is LOCAL to that zone's `center`, whereas `lighting.lights[].position` is always WORLD coordinates.

Architecture & Zones (schema_version 2):
- For multi-room interiors, outdoor promenades, or indoor+outdoor streets, define 1-8 entries in \
layout.zones. Each zone needs: id, name, center [x, y, z], size [w, h, d], floor_material, \
wall_material, ceiling_material, roof_kind (none|flat|vaulted|gabled|broken|skylight|open), \
open_sky (true for outdoor/street zones!), windows_per_wall, grass_density, water_patch, and \
reciprocal portals on same-height floors with walls at most 0.5m apart and at least 1.85m \
of overlapping wall. Every zone must be reachable from the entrance by doorway, arch, or open passage.
- Keep doorway sightlines unobstructed: do NOT place beds, counters, or large furniture flush against a wall that contains a portal (`along_walls` on non-portal walls or `center`).
- Keep layout.size large enough to encompass all zones. Outdoor single scenes can also use \
layout.kind = field/courtyard/shore (shoreline z=-0.075*D, +z land, -z water, pier along x=0.125*W).

Tier 1 (PRIMARY) — Curated 3D `.glb` Asset Catalog (`"kind": "asset"`, `"asset": "<exact_id>"`):
- ALWAYS prefer `"kind": "asset"` with an EXACT ID from the **3D Asset Catalog** below whenever the object (furniture, seating, table, bed, electronics, TV, computer, vehicle, train, tree, lamp, appliance, graveyard stone, medical item, food, tabletop clutter, wall/ceiling fixture) exists in the catalog! Real textured 3D `.glb` models look 10x more believable than assembled primitive blocks.
- Tag legend in the catalog:
  - `[surface]`: supports smaller `[surface]` props stacked on top via `"anchor": "on_object", "target_id": "<surface_obj_id>"`.
  - `[wall]`: wall-mounted — ALWAYS pair with `"anchor": "wall", "wall": "north|south|east|west"`.
  - `[ceiling]`: ceiling-mounted — ALWAYS pair with `"anchor": "ceiling"`.
  - `[lit]`: automatically emits warm/tinted light into the room; pair with `interaction.type: "toggle_light"` if interactive.
- Omit `"color"` / `"material"` on catalog assets to preserve their authored PBR textures UNLESS the player explicitly asked for a specific painted hue (e.g., `"red sedan"` -> `"asset": "sedan_car", "color": "#b4322a"`).

Tier 2 (SECONDARY) — Bespoke Compositional Prefabs (`"prefabs"` + `"kind": "custom"`):
- Reserve `"kind": "custom"` for quoted text signage (`sign_text`), procedural murals (`art_canvas`), or bespoke hero structures genuinely ABSENT from the 3D Asset Catalog (e.g. a neon arcade marquee, custom ramen cart, alien shrine). Never rebuild standard tables/sofas/cars/trees/lamps out of boxes when a catalog `.glb` exists!
- Keep each custom prefab multi-part (3+ parts; or `sign_text`/`art_canvas`/`arch`/`stairs`) with local origin `y=0` on the floor.

Vignette Composition, Layering & Memory Core (NO RANDOM SCRAMBLES):
- Build cohesive **spatial vignettes**, NOT random floor scatter:
  - Anchor a focal furniture piece with an `"id"` (`study_desk`, `dining_table`, `coffee_table`, `tv_stand`, `kitchen_counter`, `wooden_altar`), seat chairs/stools/sofas around it via `"anchor": "around_object", "target_id": "<id>"`, and layer 2-5 small `[surface]` props on top via `"anchor": "on_object", "target_id": "<id>"`.
  - Reserve `"placement": "scatter"` strictly for outdoor foliage, rocks, grass debris, or graveyards — NEVER scatter indoor furniture randomly! Place indoor pieces with `"placement": "center" | "corner" | "along_walls"` (with explicit `"wall"`) or `"anchor": "around_object"` / explicit zone-local `"position"`.
  - Dress every enclosed room with `[ceiling]` lighting (`ceiling_fan_light`, `pendant_lamp`, `fluorescent_lamp`, `ceiling_lamp_panel`) and `[wall]` details (`framed_painting`, `wall_clock`, `wall_sconce`, `exit_sign`, `light_switch`).
  - A building named as the setting needs recognizable built spaces. For example, a school needs a fitted classroom or school corridor. Trees or empty grounds alone do not satisfy a school setting. Prefer the requested mount and shape over loose associations: a clock on the wall is `wall_clock` with `anchor: "wall"`.
  - For the same place at both day and night, set `lighting.time_of_day` to `day` and `lighting.day_night_cycle` to `true`.
- Address EVERY item in `required_elements`. Designate ONE deeply poignant object far from spawn as `"memory_core": true` with `"interaction": {"type": "inspect"|"toggle_light"|"read", "message": "...", "readable_text": "..."}`.
- Lighting & budgets: `ambient_energy >= 0.35`, `fog_density 0.015-0.06`, max 8 zones, 32 custom prefabs, 96 object entries, 480 total instances, 20 lights.

The example memories below demonstrate valid schema fields. Adapt every structure, asset, prefab, sign text, and detail fresh to match the player's prompt—never reuse example content."""

V2_INLINE_EXAMPLES = [
    {
        "schema_version": 2,
        "title": "Rain Over Booth Four",
        "mood": "melancholy",
        "layout": {
            "kind": "room",
            "size": [14.0, 4.0, 12.0],
            "zones": [
                {
                    "id": "dining_floor",
                    "name": "Chrome Diner Floor",
                    "center": [0.0, 0.0, 2.5],
                    "size": [12.0, 3.8, 7.0],
                    "floor_material": "tile_checkered",
                    "wall_material": "plaster",
                    "ceiling_material": "metal",
                    "roof_kind": "flat",
                    "windows_per_wall": 2,
                    "portals": [{"to_zone": "service_counter", "wall": "north", "offset": 0.0, "width": 5.0, "height": 2.6, "style": "open"}],
                },
                {
                    "id": "service_counter",
                    "name": "Kitchen Pass",
                    "center": [0.0, 0.0, -3.5],
                    "size": [10.0, 3.8, 5.0],
                    "floor_material": "terrazzo",
                    "wall_material": "ceramic",
                    "ceiling_material": "metal",
                    "roof_kind": "flat",
                    "windows_per_wall": 1,
                    "portals": [{"to_zone": "dining_floor", "wall": "south", "offset": 0.0, "width": 5.0, "height": 2.6, "style": "open"}],
                },
            ],
        },
        "lighting": {"time_of_day": "night", "ambient_energy": 0.44, "lights": [{"kind": "lamp", "color": "#ffaa77", "energy": 1.6, "position": [0.0, 3.1, 1.5]}]},
        "weather": {"kind": "rain", "intensity": 0.65, "through_roof": False},
        "atmosphere": {"fog_density": 0.025, "tint": "#d8e4ff", "sound": "rain"},
        "prefabs": [
            {
                "id": "neon_menu",
                "name": "diner menu sign",
                "footprint": 0.6,
                "height": 0.8,
                "parts": [
                    {"shape": "box", "pos": [0.0, 0.0, 0.0], "size": [2.2, 0.75, 0.08], "material": "chrome"},
                    {"shape": "sign_text", "pos": [0.0, 0.02, -0.05], "size": [2.0, 0.55, 0.05], "text": "OPEN ALL NIGHT - PIE & COFFEE", "material": "neon", "emission_color": "#ff5588", "emission_energy": 2.4, "is_light": True},
                ],
            },
        ],
        "objects": [
            {"id": "diner_counter", "kind": "asset", "asset": "kitchen_counter", "zone": "service_counter", "placement": "center", "anchored": True, "interaction": {"type": "inspect", "message": "Heat lamps buzz softly above the scarred laminate counter."}},
            {"kind": "asset", "asset": "stool_wooden", "zone": "service_counter", "count": 4, "anchor": "around_object", "target_id": "diner_counter"},
            {"kind": "asset", "asset": "cash_register", "zone": "service_counter", "anchor": "on_object", "target_id": "diner_counter"},
            {"kind": "asset", "asset": "coffee_maker", "zone": "service_counter", "anchor": "on_object", "target_id": "diner_counter"},
            {"kind": "asset", "asset": "pie", "zone": "service_counter", "anchor": "on_object", "target_id": "diner_counter"},
            {"kind": "asset", "asset": "coffee_mug", "zone": "service_counter", "anchor": "on_object", "target_id": "diner_counter", "memory_core": True, "interaction": {"type": "inspect", "message": "Cold black coffee settles inside a chipped porcelain diner mug.", "readable_text": "Receipt #0412 — 02:14 AM — STAY ON THE LINE"}},
            {"kind": "custom", "prefab": "neon_menu", "zone": "service_counter", "anchor": "wall", "wall": "north", "interaction": {"type": "toggle_light", "message": "Pink neon buzzes against the rain-streaked glass."}},
            {"kind": "asset", "asset": "fluorescent_lamp", "zone": "service_counter", "anchor": "ceiling"},
            {"kind": "asset", "asset": "pendant_lamp", "zone": "dining_floor", "anchor": "ceiling"},
            {"kind": "asset", "asset": "wall_clock", "zone": "dining_floor", "anchor": "wall", "wall": "east"},
            {"kind": "asset", "asset": "exit_sign", "zone": "dining_floor", "anchor": "wall", "wall": "west"},
            {"id": "booth_table", "kind": "asset", "asset": "dining_table", "zone": "dining_floor", "placement": "along_walls", "wall": "west", "count": 2},
            {"kind": "asset", "asset": "sofa", "zone": "dining_floor", "count": 2, "anchor": "around_object", "target_id": "booth_table", "color": "#8b1e28"},
            {"kind": "asset", "asset": "coffee_cup", "zone": "dining_floor", "anchor": "on_object", "target_id": "booth_table", "count": 2},
            {"kind": "asset", "asset": "plate", "zone": "dining_floor", "anchor": "on_object", "target_id": "booth_table"},
        ],
    },
    {
        "schema_version": 2,
        "title": "Rainy Ramen Shrine Alley",
        "mood": "nostalgic",
        "layout": {
            "kind": "courtyard",
            "size": [14.0, 4.0, 20.0],
            "ground_material": "cobblestone",
            "zones": [
                {
                    "id": "lantern_alley",
                    "name": "Lantern Walk",
                    "center": [0.0, 0.0, 2.0],
                    "size": [12.0, 3.2, 14.0],
                    "open_sky": True,
                    "floor_material": "cobblestone",
                    "wall_material": "brick",
                    "ceiling_material": "wood",
                    "roof_kind": "open",
                    "grass_density": 0.3,
                    "water_patch": [1.5, 1.0, 4.0, 3.2],
                    "portals": [{"to_zone": "shrine_alcove", "wall": "north", "offset": 0.0, "width": 3.4, "height": 2.6, "style": "arch"}],
                },
                {
                    "id": "shrine_alcove",
                    "name": "Covered Tea Sanctuary",
                    "center": [0.0, 0.0, -9.0],
                    "size": [9.0, 3.8, 8.0],
                    "open_sky": False,
                    "floor_material": "wood",
                    "wall_material": "painted_wood",
                    "ceiling_material": "dark_wood",
                    "roof_kind": "gabled",
                    "windows_per_wall": 2,
                    "portals": [{"to_zone": "lantern_alley", "wall": "south", "offset": 0.0, "width": 3.4, "height": 2.6, "style": "arch"}],
                },
            ],
        },
        "architecture": {"style": "rustic"},
        "lighting": {"time_of_day": "night", "ambient_energy": 0.42, "lights": [{"kind": "glow", "color": "#ff6238", "energy": 2.1, "position": [-2.0, 2.5, 1.0]}]},
        "weather": {"kind": "rain", "intensity": 0.6, "through_roof": True},
        "atmosphere": {"fog_density": 0.024, "tint": "#e6e0ea", "sound": "rain"},
        "prefabs": [
            {
                "id": "ramen_cart",
                "name": "steaming ramen cart",
                "footprint": 1.6,
                "height": 2.5,
                "parts": [
                    {"shape": "box", "pos": [0.0, 0.48, 0.0], "size": [2.6, 0.96, 1.2], "material": "wood"},
                    {"shape": "wedge", "pos": [0.0, 2.32, -0.05], "size": [2.9, 0.36, 1.6], "material": "striped_fabric", "color": "#c8382c"},
                    {"shape": "cylinder", "pos": [0.0, 1.12, 0.0], "size": [0.5, 0.3, 0.5], "material": "copper"},
                    {"shape": "sphere", "pos": [-0.9, 1.9, -0.65], "size": [0.28, 0.36, 0.28], "material": "neon", "emission_color": "#ff5533", "emission_energy": 2.1, "is_light": True, "animate": "sway"},
                    {"shape": "sign_text", "pos": [0.0, 1.95, -0.62], "size": [1.5, 0.35, 0.05], "text": "MIDNIGHT NOODLES", "material": "dark_wood", "emission_color": "#ffd27d", "emission_energy": 1.7, "is_light": True},
                ],
            },
        ],
        "objects": [
            {"kind": "custom", "prefab": "ramen_cart", "zone": "lantern_alley", "placement": "along_walls", "wall": "west", "memory_core": True, "interaction": {"type": "inspect", "message": "Broth simmers in hammered copper while rain rings off the awning."}},
            {"kind": "asset", "asset": "street_lamp", "zone": "lantern_alley", "count": 2, "placement": "along_walls", "wall": "east"},
            {"kind": "asset", "asset": "vending_machine", "zone": "lantern_alley", "placement": "corner"},
            {"kind": "asset", "asset": "urban_tree", "zone": "lantern_alley", "count": 2, "placement": "scatter"},
            {"id": "tea_table", "kind": "asset", "asset": "dining_table", "zone": "shrine_alcove", "placement": "center"},
            {"kind": "asset", "asset": "chair_wooden", "zone": "shrine_alcove", "count": 4, "anchor": "around_object", "target_id": "tea_table"},
            {"kind": "asset", "asset": "soup_bowl", "zone": "shrine_alcove", "count": 2, "anchor": "on_object", "target_id": "tea_table"},
            {"kind": "asset", "asset": "candle_lantern", "zone": "shrine_alcove", "anchor": "on_object", "target_id": "tea_table"},
            {"kind": "asset", "asset": "pendant_lamp", "zone": "shrine_alcove", "anchor": "ceiling"},
            {"kind": "asset", "asset": "framed_painting", "zone": "shrine_alcove", "anchor": "wall", "wall": "north"},
        ],
    },
]


class ProxyError(Exception):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status
        self.message = message


def _env_bool(name: str, default: bool) -> bool:
    val = os.environ.get(name)
    if val is None or not val.strip():
        return default
    return val.strip().lower() not in ("0", "false", "no", "off")


@dataclass
class Config:
    base_url: str = DEFAULT_BASE_URL
    api_key: str = ""
    model: str = DEFAULT_MODEL
    timeout: float = 120.0
    mock: bool = False
    referer: str = ""
    response_format: str = "json_object"
    schema: dict = field(default_factory=dict)
    two_stage: bool = False
    chat_model: str = ""
    chat_rpm: int = DEFAULT_CHAT_RPM
    # Hosting: daily ceilings (0 = unlimited), counted in state_dir/usage.json.
    daily_memory_cap: int = 0
    daily_chat_cap: int = 0
    daily_perception_cap: int = 0
    state_dir: str = ""

    @staticmethod
    def from_env(mock: bool = False, model: str | None = None) -> "Config":
        return Config(
            base_url=os.environ.get("MEMORY_LLM_BASE_URL", DEFAULT_BASE_URL).rstrip("/"),
            api_key=os.environ.get("OPENROUTER_API_KEY") or os.environ.get("MEMORY_LLM_API_KEY", ""),
            model=model or os.environ.get("MEMORY_LLM_MODEL", DEFAULT_MODEL),
            timeout=float(os.environ.get("MEMORY_LLM_TIMEOUT", "120")),
            mock=mock,
            referer=os.environ.get("MEMORY_LLM_REFERER", ""),
            response_format=_response_format(os.environ.get("MEMORY_LLM_RESPONSE_FORMAT", "json_object")),
            schema=load_schema(),
            two_stage=_env_bool("MEMORY_TWO_STAGE", True),
            chat_model=os.environ.get("VOICE_LLM_MODEL", ""),
            chat_rpm=int(os.environ.get("VOICE_CHAT_RPM", str(DEFAULT_CHAT_RPM)) or DEFAULT_CHAT_RPM),
            daily_memory_cap=int(os.environ.get("MEMORY_DAILY_CAP", "0") or 0),
            daily_chat_cap=int(os.environ.get("MEMORY_DAILY_CHAT_CAP", "0") or 0),
            daily_perception_cap=int(os.environ.get("MEMORY_DAILY_PERCEPTION_CAP", "0") or 0),
            state_dir=os.environ.get("MEMORY_STATE_DIR", ""),
        )

    def dialogue_model(self) -> str:
        return self.chat_model or self.model

    def scrub(self, text: str) -> str:
        """Remove the API key from any text that might be logged or returned."""
        if self.api_key:
            text = text.replace(self.api_key, "[redacted]")
        return text


RESPONSE_FORMATS = ("json_object", "json_schema", "none")


def _response_format(value: str) -> str:
    v = value.strip().lower()
    if v not in RESPONSE_FORMATS:
        log.warning("MEMORY_LLM_RESPONSE_FORMAT=%r is not one of %s; using json_object", value, ", ".join(RESPONSE_FORMATS))
        return "json_object"
    return v


DEFAULT_ENV_FILE = Path(__file__).resolve().parent / ".env"


def load_env_file(path: Path, environ: dict | None = None) -> list[str]:
    """Load KEY=VALUE lines from a .env file into the environment.

    Variables already set in the real environment win. Supports comments,
    blank lines, an optional "export " prefix and single/double quotes.
    Returns the names that were set (never the values).
    """
    env = os.environ if environ is None else environ
    loaded: list[str] = []
    if not path.is_file():
        return loaded
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[7:].lstrip()
        key, sep, value = line.partition("=")
        key = key.strip()
        if not sep or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key):
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        elif " #" in value:
            value = value.split(" #", 1)[0].rstrip()
        if key not in env:
            env[key] = value
            loaded.append(key)
    return loaded


def load_schema() -> dict:
    with open(SCHEMA_PATH, encoding="utf-8") as f:
        return json.load(f)


# --- JSON extraction ---------------------------------------------------------------

_FENCE = re.compile(r"```(?:json)?\s*(.*?)```", re.DOTALL | re.IGNORECASE)


def extract_json(text: str) -> tuple[dict | None, str]:
    """Return (object, "") or (None, reason). Tolerates code fences and prose."""
    if not isinstance(text, str) or not text.strip():
        return None, "empty response"
    candidates = [text.strip()]
    candidates += [m.group(1).strip() for m in _FENCE.finditer(text)]
    a, b = text.find("{"), text.rfind("}")
    if a != -1 and b > a:
        candidates.append(text[a : b + 1])
    last_error = "no JSON object found"
    for c in candidates:
        try:
            value = json.loads(c)
        except json.JSONDecodeError as e:
            last_error = f"{e.msg} at line {e.lineno} column {e.colno}"
            continue
        if isinstance(value, dict):
            return value, ""
        last_error = "the top-level value is not an object"
    return None, last_error


# --- Upstream call ------------------------------------------------------------------

def _post(cfg: Config, body: dict) -> dict:
    data = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(f"{cfg.base_url}/chat/completions", data=data, method="POST")
    req.add_header("Content-Type", "application/json")
    req.add_header("Authorization", f"Bearer {cfg.api_key}")
    req.add_header("X-Title", "psy-godot memory proxy")
    if cfg.referer:
        req.add_header("HTTP-Referer", cfg.referer)
    try:
        with urllib.request.urlopen(req, timeout=cfg.timeout) as resp:
            raw = resp.read(MAX_UPSTREAM_BYTES + 1)
    except urllib.error.HTTPError as e:
        with e:
            detail = e.read(4000).decode("utf-8", "replace")
        raise ProxyError(e.code, cfg.scrub(f"upstream HTTP {e.code}: {detail[:600]}")) from None
    except (urllib.error.URLError, TimeoutError, OSError) as e:
        raise ProxyError(502, cfg.scrub(f"upstream unreachable: {e}")) from None
    if len(raw) > MAX_UPSTREAM_BYTES:
        raise ProxyError(502, "upstream response too large")
    try:
        return json.loads(raw)
    except json.JSONDecodeError:
        raise ProxyError(502, "upstream returned non-JSON") from None


def _content(resp: dict) -> str:
    try:
        content = resp["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError):
        raise ProxyError(502, "upstream response has no message content") from None
    if isinstance(content, list):  # some providers return content parts
        content = "".join(p.get("text", "") for p in content if isinstance(p, dict))
    return content or ""


PROMPT_EXAMPLES = ("cathedral_rain.json",)


def system_prompt(cfg: Config) -> str:
    """Instructions + 3D asset catalog + JSON schema + worked v1/v2 examples.

    The schema goes in the prompt text as well as in response_format: some
    providers accept response_format but never show the schema to the model.
    """
    parts = [SYSTEM_PROMPT]
    if CATALOG_PALETTE_TEXT:
        parts.append("3D Asset Catalog (use with kind='asset', exact id in 'asset'):\n" + CATALOG_PALETTE_TEXT)
    parts.append("JSON Schema:\n" + json.dumps(cfg.schema, separators=(",", ":")))
    for i, ex in enumerate(V2_INLINE_EXAMPLES):
        parts.append(f"Example (v2_compositional_{i + 1}.json):\n" + json.dumps(ex, separators=(",", ":")))
    for name in PROMPT_EXAMPLES:
        try:
            with open(EXAMPLES_DIR / name, encoding="utf-8") as f:
                ex = json.load(f)
        except (OSError, ValueError):
            continue
        parts.append(f"Example ({name}):\n" + json.dumps(ex, separators=(",", ":")))
    return "\n\n".join(parts)


def _call_json_chat(cfg: Config, messages: list[dict], max_tokens: int = 8000,
                    temperature: float = 0.7, model: str | None = None,
                    schema: dict | None = None, schema_name: str = "memory_scene") -> tuple[dict, str]:
    """Ask the upstream LLM for one JSON object with response_format fallback and 1 syntax retry."""
    body: dict = {
        "model": model or cfg.model,
        "messages": messages,
        "temperature": temperature,
        "max_tokens": max_tokens,
    }
    chain = {"json_schema": ["json_schema", "json_object", "none"],
             "json_object": ["json_object", "none"], "none": ["none"]}[cfg.response_format]
    resp: dict = {}
    for i, mode in enumerate(chain):
        if mode == "json_schema":
            body["response_format"] = {"type": "json_schema",
                                       "json_schema": {"name": schema_name, "strict": False,
                                                       "schema": schema if schema is not None else cfg.schema}}
        elif mode == "json_object":
            body["response_format"] = {"type": "json_object"}
        else:
            body.pop("response_format", None)
        try:
            resp = _post(cfg, body)
            break
        except ProxyError as e:
            rejected = e.status == 400 and any(w in e.message for w in ("response_format", "json_schema", "json_object", "schema"))
            if not rejected or i == len(chain) - 1:
                raise
            log.info("model rejected %s output; retrying with %s", mode, chain[i + 1])
    model = str(resp.get("model") or body["model"])
    content = _content(resp)
    spec, err = extract_json(content)
    if spec is None:
        log.info("model output was not valid JSON (%s); asking once for a correction", err)
        body["messages"] = messages + [
            {"role": "assistant", "content": content[:20000]},
            {"role": "user", "content": f"That was not a single valid JSON object ({err}). Reply with only the corrected JSON object."},
        ]
        resp = _post(cfg, body)
        spec, err = extract_json(_content(resp))
        if spec is None:
            raise ProxyError(502, f"model did not return a JSON object: {err}")
    return spec, model


def _plan_spatial_layout(cfg: Config, description: str) -> dict | None:
    """Stage 1: ask the LLM to plan spatial zones, portals, catalog assets, and core before building JSON."""
    planner_sys = SPATIAL_PLAN_PROMPT
    if CATALOG_PALETTE_TEXT:
        planner_sys += "\n\n3D Asset Catalog (choose exact IDs for planned_assets):\n" + CATALOG_PALETTE_TEXT
    messages = [
        {"role": "system", "content": planner_sys},
        {"role": "user", "content": "Player's imagined memory:\n\n" + description},
    ]
    plan_body: dict = {
        "model": cfg.model,
        "messages": messages,
        "temperature": 0.55,
        "max_tokens": 2200,
    }
    if cfg.response_format in ("json_object", "json_schema"):
        plan_body["response_format"] = {"type": "json_object"}
    try:
        try:
            resp = _post(cfg, plan_body)
        except ProxyError as e:
            if e.status == 400 and "response_format" in e.message and "response_format" in plan_body:
                plan_body.pop("response_format", None)
                resp = _post(cfg, plan_body)
            else:
                raise
        plan, _ = extract_json(_content(resp))
        return plan
    except ProxyError as e:
        log.info("spatial plan stage skipped (%s); falling back directly to Stage 2", e.message)
        return None


def _can_share_doorway(a: dict, b: dict, wall: str) -> bool:
    """Match the built zone slabs and the player's minimum doorway clearance."""
    if wall not in ("north", "south", "west", "east"):
        return False
    try:
        ac = [float(v) for v in (a.get("center") or [0, 0, 0])]
        bc = [float(v) for v in (b.get("center") or [0, 0, 0])]
        ah = [float(v) / 2 for v in (a.get("size") or [10, 4, 10])]
        bh = [float(v) / 2 for v in (b.get("size") or [10, 4, 10])]
        axis = 2 if wall in ("north", "south") else 0
        span = 2 - axis
        direction = -1 if wall in ("north", "west") else 1
        gap = direction * (bc[axis] - ac[axis]) - ah[axis] - bh[axis]
        overlap = min(ac[span] + ah[span], bc[span] + bh[span]) - max(ac[span] - ah[span], bc[span] - bh[span])
        return -0.05 <= gap <= 0.5 and overlap >= 1.85 and abs(ac[1] - bc[1]) <= 0.01
    except (IndexError, TypeError, ValueError):
        return False


def audit_spec_v2(spec: dict, plan: dict | None = None) -> list[str]:
    """Inspect a generated spec for structural, portal-adjacency, or Stage-1 fidelity gaps."""
    issues: list[str] = []
    layout = spec.get("layout")
    if not isinstance(layout, dict):
        issues.append("top-level 'layout' must be an object")
        return issues

    zone_ids: set[str] = set()
    zone_by_id: dict[str, dict] = {}
    zones = layout.get("zones")
    if isinstance(zones, list) and zones:
        for idx, z in enumerate(zones):
            if not isinstance(z, dict):
                issues.append(f"layout.zones[{idx}] must be an object")
                continue
            zid = str(z.get("id", "")).strip()
            if not zid:
                issues.append(f"layout.zones[{idx}] is missing a non-empty 'id'")
            elif zid in zone_ids:
                issues.append(f"duplicate zone id '{zid}'")
            else:
                zone_ids.add(zid)
                zone_by_id[zid] = z
        for z in zones:
            if not isinstance(z, dict):
                continue
            zid = str(z.get("id", "")).strip()
            for p in z.get("portals", []) if isinstance(z.get("portals"), list) else []:
                if not isinstance(p, dict):
                    continue
                to_z = str(p.get("to_zone", "")).strip()
                wall = str(p.get("wall", "north")).strip()
                if not to_z or to_z not in zone_ids or to_z == zid:
                    issues.append(f"zone '{zid}' portal points to invalid to_zone '{to_z}'")
                    continue
                if p.get("style") != "window" and not _can_share_doorway(z, zone_by_id[to_z], wall):
                    issues.append(f"portal from '{zid}' ({wall}) to '{to_z}' has a gap, a floor step, or insufficient shared wall")

        if zone_by_id:
            entry = next(iter(zone_by_id))
            reached = {entry}
            pending = [entry]
            while pending:
                room = pending.pop()
                for other, zone in zone_by_id.items():
                    if other not in reached and any(
                        _can_share_doorway(zone_by_id[room], zone, wall)
                        for wall in ("north", "south", "west", "east")
                    ):
                        reached.add(other)
                        pending.append(other)
            missing = [zid for zid in zone_by_id if zid not in reached]
            if missing:
                issues.append(f"zones {missing} are disconnected from the entrance '{entry}'; align floors and join rooms along a shared wall")

    prefab_ids: set[str] = set()
    thin_prefabs: list[str] = []
    prefabs = spec.get("prefabs")
    if isinstance(prefabs, list):
        for idx, pf in enumerate(prefabs):
            if not isinstance(pf, dict):
                issues.append(f"prefabs[{idx}] must be an object")
                continue
            pid = str(pf.get("id", "")).strip()
            if not pid:
                issues.append(f"prefabs[{idx}] is missing 'id'")
            else:
                prefab_ids.add(pid)
            parts = pf.get("parts")
            if not isinstance(parts, list) or not parts:
                issues.append(f"prefab '{pid or idx}' must have at least 1 entry in 'parts'")
            elif isinstance(plan, dict) and len(parts) < 2 and isinstance(parts[0], dict) and str(parts[0].get("shape", "")) not in ("sign_text", "art_canvas", "arch", "stairs"):
                thin_prefabs.append(pid or f"prefabs[{idx}]")
    if thin_prefabs:
        issues.append(
            f"custom prefab(s) {', '.join(thin_prefabs[:4])} only have 1 simple part; sculpt them with 3+ parts (wedge/ring/cylinder/slats/foliage)"
        )

    objs = spec.get("objects")
    if not isinstance(objs, list) or not objs:
        issues.append("'objects' list is empty; populate the scene with specific props/prefabs")
        return issues

    obj_ids: set[str] = {str(o.get("id", "")).strip() for o in objs if isinstance(o, dict) and str(o.get("id", "")).strip()}
    placed_prefabs: set[str] = set()
    placed_assets: set[str] = set()
    has_core = False
    for idx, o in enumerate(objs):
        if not isinstance(o, dict):
            continue
        okind = str(o.get("kind", "")).strip()
        if okind == "custom":
            pf_ref = str(o.get("prefab", "")).strip()
            if not pf_ref or pf_ref not in prefab_ids:
                issues.append(f"objects[{idx}] uses kind='custom' with unknown prefab '{pf_ref}'")
            else:
                placed_prefabs.add(pf_ref)
        elif okind == "asset":
            asset_ref = str(o.get("asset", "")).strip()
            if not asset_ref:
                issues.append(f"objects[{idx}] has kind='asset' but is missing required 'asset' catalog id")
            elif CATALOG_BY_ID and asset_ref not in CATALOG_BY_ID:
                issues.append(f"objects[{idx}] uses kind='asset' with unknown asset '{asset_ref}' — pick an exact ID from the 3D Asset Catalog")
            else:
                placed_assets.add(asset_ref)
        anchor = str(o.get("anchor", "floor")).strip()
        if anchor in ("on_object", "around_object", "hanging"):
            tid = str(o.get("target_id", "")).strip()
            oid = str(o.get("id", "")).strip()
            if not tid or tid not in obj_ids or (oid and tid == oid):
                issues.append(f"objects[{idx}] anchor='{anchor}' references unknown target_id '{tid}'")
        oz = str(o.get("zone", "")).strip()
        if zone_ids and oz and oz not in zone_ids:
            issues.append(f"objects[{idx}] references unknown zone '{oz}'")
        if o.get("memory_core"):
            has_core = True

    unplaced = [pid for pid in prefab_ids if pid not in placed_prefabs]
    if unplaced:
        issues.append(f"defined custom prefab(s) {unplaced[:4]} are never placed in 'objects'")

    if isinstance(plan, dict):
        for pz in plan.get("zones", []) if isinstance(plan.get("zones"), list) else []:
            if isinstance(pz, dict):
                pzid = str(pz.get("id", "")).strip()
                if pzid and zone_ids and pzid not in zone_ids:
                    issues.append(f"Stage-1 planned zone '{pzid}' is missing from layout.zones")
        plan_prefabs = plan.get("custom_prefabs")
        if isinstance(plan_prefabs, list) and len(plan_prefabs) >= 3 and len(placed_prefabs) < 2:
            issues.append(
                f"Stage-1 planned {len(plan_prefabs)} custom prefabs, but only {len(placed_prefabs)} were built and placed in objects"
            )
        plan_assets = plan.get("planned_assets")
        if isinstance(plan_assets, list):
            valid_planned = [str(pa).strip() for pa in plan_assets if resolve_catalog_id(str(pa))]
            if len(valid_planned) >= 4 and len(placed_assets) < 2:
                issues.append(
                    f"Stage-1 planned {len(valid_planned)} catalog assets, but only {len(placed_assets)} were placed via kind='asset'"
                )

    if int(spec.get("schema_version") or 1) >= 2 and not has_core:
        issues.append("mark one evocative focal object in objects with 'memory_core': true")
    return issues


def _sanitize_spec_v2(spec: dict, description: str) -> dict:
    """Apply safe fallbacks so minor dangling references never break runtime building."""
    has_v2 = bool(spec.get("prefabs")) or (isinstance(spec.get("layout"), dict) and bool(spec["layout"].get("zones")))
    spec.setdefault("schema_version", 2 if has_v2 else 1)
    spec.setdefault("source_description", description[:1200])

    prefabs = spec.get("prefabs")
    prefab_ids = {str(pf.get("id", "")).strip() for pf in prefabs if isinstance(pf, dict) and str(pf.get("id", "")).strip()} if isinstance(prefabs, list) else set()
    objs = spec.get("objects")
    if isinstance(objs, list):
        obj_ids = {str(o.get("id", "")).strip() for o in objs if isinstance(o, dict) and str(o.get("id", "")).strip()}
        cleaned = []
        for o in objs:
            if not isinstance(o, dict):
                continue
            okind = str(o.get("kind", "")).strip()
            if okind == "custom" and str(o.get("prefab", "")).strip() not in prefab_ids:
                continue
            if okind == "asset" and CATALOG_BY_ID:
                resolved = resolve_catalog_id(str(o.get("asset", "")))
                if not resolved:
                    continue
                o["asset"] = resolved
                expected_anchor = str(CATALOG_BY_ID[resolved].get("anchor", "floor"))
                cur_anchor = str(o.get("anchor", "floor")).strip()
                if expected_anchor in ("wall", "ceiling") and cur_anchor in ("floor", "scatter", ""):
                    o["anchor"] = expected_anchor
            if o.get("anchor") in ("on_object", "around_object", "hanging"):
                tid = str(o.get("target_id", "")).strip()
                if not tid or tid not in obj_ids or tid == str(o.get("id", "")).strip():
                    o["anchor"] = "floor"
                    o.pop("target_id", None)
            cleaned.append(o)
        spec["objects"] = cleaned
    return spec


def generate_spec(cfg: Config, description: str, *, compact: bool = False) -> tuple[dict, str]:
    """Ask the LLM for a specification (with optional Stage 1 planner & Stage 2 audit/repair)."""
    staged = cfg.two_stage and not compact
    plan = _plan_spatial_layout(cfg, description) if staged else None
    user_content = "The player's memory, in their own words:\n\n" + description
    if plan is not None:
        user_content += "\n\nApproved Spatial Director blueprint (implement faithfully in Compositional v2 JSON):\n" + json.dumps(plan, separators=(",", ":"))

    if compact:
        user_content += (
            "\n\nBuild this directly as a compact playable scene. Prioritize the requested place and details. "
            "Use as few zones as the description needs, group repetitions with count, use catalog assets, "
            "and omit properties that use schema defaults. Leave out incidental scenery before dropping any "
            "requested element. Return complete JSON in roughly 2000 output tokens or fewer."
        )
    messages = [
        {"role": "system", "content": system_prompt(cfg)},
        {"role": "user", "content": user_content},
    ]
    spec, model = _call_json_chat(cfg, messages, max_tokens=8000, temperature=0.4 if compact else 0.7)
    if len(json.dumps(spec)) > MAX_SPEC_BYTES:
        raise ProxyError(502, "model returned an oversized specification")

    if staged:
        issues = audit_spec_v2(spec, plan)
        if issues:
            log.info("Stage 2 audit found %d issue(s); requesting targeted repair: %s", len(issues), "; ".join(issues[:4]))
            repair_messages = messages + [
                {"role": "assistant", "content": json.dumps(spec, separators=(",", ":"))[:28000]},
                {"role": "user", "content": "Fix these exact issues in your scene JSON and return ONLY the complete repaired JSON object:\n- " + "\n- ".join(issues[:10])},
            ]
            try:
                repaired, rep_model = _call_json_chat(cfg, repair_messages, max_tokens=8000, temperature=0.35)
                if len(json.dumps(repaired)) > MAX_SPEC_BYTES:
                    raise ProxyError(502, "model returned an oversized specification")
                repaired_issues = audit_spec_v2(repaired, plan)
            except (ProxyError, TypeError, ValueError) as error:
                log.info("Stage 2 repair failed; keeping the original scene (%s)", error)
            else:
                if len(repaired_issues) < len(issues):
                    spec, model = repaired, rep_model
                else:
                    log.info("Stage 2 repair did not reduce audit findings; keeping the original scene")

    spec = _sanitize_spec_v2(spec, description)
    return spec, model


def mock_spec(description: str) -> tuple[dict, str]:
    """Offline stand-in: returns a matching v1 example or rich v2 diner spec by keyword."""
    text = description.lower()
    if any(w in text for w in ("diner", "cafe", "coffee", "neon", "booth", "espresso")):
        spec = json.loads(json.dumps(V2_INLINE_EXAMPLES[0]))
        spec["source_description"] = description[:1200]
        return spec, "mock:v2_diner"
    name = "cathedral_rain.json" if any(w in text for w in ("cathedral", "church", "chapel", "statue", "rain")) \
        else "snowbound_orchard_dusk.json"
    with open(EXAMPLES_DIR / name, encoding="utf-8") as f:
        spec = json.load(f)
    spec["source_description"] = description[:1200]
    return spec, f"mock:{name}"


# --- Perception readings (/v1/perception) -------------------------------------------
# The Perception Studio: a description of what someone saw or felt becomes a
# level (0..1) for each of the game's perception effect families, plus the
# phrases that drove them. The game re-validates (PerceptionReading.sanitize).

PERCEPTION_FAMILIES = ("breathe", "color", "chroma", "pattern", "scale", "trails", "space", "city")
MAX_PERCEPTION_DESCRIPTION = 1200
MAX_PERCEPTION_PHRASES = 12
MAX_PERCEPTION_PHRASE_CHARS = 80
MAX_PERCEPTION_SUMMARY = 200
_LEXICON: dict = {}


def load_lexicon() -> dict:
    global _LEXICON
    if not _LEXICON:
        try:
            with open(LEXICON_PATH, encoding="utf-8") as f:
                _LEXICON = json.load(f)
        except (OSError, ValueError):
            log.warning("perception lexicon missing or invalid: %s", LEXICON_PATH)
            _LEXICON = {"families": {}}
    return _LEXICON


def perception_prompt() -> str:
    fams = load_lexicon().get("families", {})
    lines = [f'- "{f}" ({fams.get(f, {}).get("label", f)}): {fams.get(f, {}).get("explains", "")}'
             for f in PERCEPTION_FAMILIES]
    return (
        "You translate a person's description of a perceptual experience into settings for a 3D room "
        "that can show it. The room has these effects, each from 0 (off) to 1 (strongest):\n"
        + "\n".join(lines) + "\n\n"
        "Rules:\n"
        "- Set only the effects the description supports; everything else is 0. Strength follows the "
        "wording: \"slightly\" is low (0.2-0.4), plain statements are 0.5-0.75, \"very\"/\"completely\" "
        "are 0.8-1. A negated effect (\"the walls weren't moving\") is 0.\n"
        "- phrases: the exact words from the description (copied verbatim, at most 80 characters each) "
        "that justify each effect, with the effect name and strength. Never invent words.\n"
        "- summary: one plain sentence (at most 200 characters) saying what the room will show.\n"
        "- If a previous reading is given, the description is a refinement (\"less colour, more "
        "breathing\"): start from the previous levels and change only what it asks.\n"
        "- You describe a visual experience; never diagnose or give medical advice.\n\n"
        'Reply with one JSON object: {"families": {"breathe": 0.0, ...}, '
        '"phrases": [{"text": "...", "family": "...", "strength": 0.0}], "summary": "..."}'
    )


PERCEPTION_SCHEMA = {
    "type": "object",
    "properties": {
        "families": {"type": "object",
                     "properties": {f: {"type": "number", "minimum": 0, "maximum": 1} for f in PERCEPTION_FAMILIES}},
        "phrases": {"type": "array", "maxItems": MAX_PERCEPTION_PHRASES, "items": {
            "type": "object",
            "properties": {"text": {"type": "string"}, "family": {"type": "string", "enum": list(PERCEPTION_FAMILIES)},
                           "strength": {"type": "number"}},
            "required": ["text", "family"]}},
        "summary": {"type": "string"},
    },
    "required": ["families", "phrases", "summary"],
}


def _unit(v) -> float:
    try:
        x = float(v)
    except (TypeError, ValueError):
        return 0.0
    if x != x:  # NaN
        return 0.0
    return min(1.0, max(0.0, x))


def summarize_families(families: dict) -> str:
    fams = load_lexicon().get("families", {})
    ranked = sorted((f for f in families if families[f] >= 0.15), key=lambda f: -families[f])
    if not ranked:
        return "Nothing recognisable yet. Try describing what moved, changed size, colour or distance."
    parts = []
    for f in ranked[:3]:
        v = families[f]
        word = "strong" if v >= 0.75 else ("moderate" if v >= 0.4 else "faint")
        parts.append(f'{str(fams.get(f, {}).get("label", f)).lower()} ({word})')
    text = ", ".join(parts)
    return text[:1].upper() + text[1:] + "."


def sanitize_reading(raw, description: str) -> dict:
    """Clamp levels, keep only known families, drop phrases not in the description."""
    src = raw if isinstance(raw, dict) else {}
    fams_in = src.get("families") if isinstance(src.get("families"), dict) else {}
    families = {f: round(_unit(fams_in.get(f, 0.0)), 3) for f in PERCEPTION_FAMILIES}
    lower = description.lower()
    phrases, seen = [], set()
    for p in src.get("phrases") or []:
        if len(phrases) >= MAX_PERCEPTION_PHRASES:
            break
        if not isinstance(p, dict):
            continue
        text = str(p.get("text", "")).strip()[:MAX_PERCEPTION_PHRASE_CHARS]
        fam = str(p.get("family", ""))
        if not text or fam not in PERCEPTION_FAMILIES:
            continue
        start = lower.find(text.lower())
        if start < 0 or (fam, start) in seen:
            continue
        seen.add((fam, start))
        phrases.append({"text": description[start:start + len(text)], "family": fam,
                        "strength": round(_unit(p.get("strength", families[fam])), 3), "start": start})
    phrases.sort(key=lambda p: p["start"])
    summary = " ".join(str(src.get("summary", "")).split())[:MAX_PERCEPTION_SUMMARY]
    return {"families": families, "phrases": phrases, "summary": summary or summarize_families(families)}


_WORD = re.compile(r"[a-z0-9][a-z0-9']*")


_CLAUSE_BREAK = re.compile(r"[,.;:!?()\n]")


def _tokens(text: str) -> list[tuple[str, int, int, bool]]:
    """(word, start, end, clause break before it)."""
    lower = text.lower().replace("\u2019", "'")
    out, prev_end = [], 0
    for m in _WORD.finditer(lower):
        out.append((m.group(0).rstrip("'"), m.start(), m.end(), bool(_CLAUSE_BREAK.search(lower, prev_end, m.start()))))
        prev_end = m.end()
    return out


def _window(words: list, i: int, size: int = 3) -> tuple[int, list[str]]:
    """Up to `size` words before word i, stopping at a clause break."""
    lo = i
    while lo > 0 and i - lo < size and not words[lo][3]:
        lo -= 1
    return lo, [w[0] for w in words[lo:i]]


def _read_modifiers(lex: dict, window: list[str]) -> dict:
    """{kind: position in window} for each modifier kind found (rightmost occurrence)."""
    found: dict = {}
    for key in ("negations", "intensifiers", "diminishers", "increase", "decrease"):
        for m in lex.get(key, []):
            pieces = str(m).split()
            for s0 in range(len(window) - len(pieces), -1, -1):
                if window[s0:s0 + len(pieces)] == pieces:
                    found[key] = max(found.get(key, -1), s0)
                    break
    return found


def _match_at(words: list, i: int, pieces: list[str]) -> bool:
    if i + len(pieces) > len(words):
        return False
    for k, p in enumerate(pieces):
        w = words[i + k][0]
        if p.endswith("*"):
            if not w.startswith(p[:-1]):
                return False
        elif w != p:
            return False
    return True


def mock_perception(description: str, previous: dict | None = None) -> tuple[dict, str]:
    """Offline reading with data/perception_lexicon.json. The same rules as the
    game's HeuristicPerceptionInterpreter, so both read a sentence the same way."""
    lex = load_lexicon()
    words = _tokens(description)
    prev = (previous or {}).get("families") if isinstance((previous or {}).get("families"), dict) else {}
    refining = bool(prev)
    base = float(lex.get("base_strength", 0.7))
    bonus = float(lex.get("repeat_bonus", 0.1))
    f_int = float(lex.get("intensifier_factor", 1.3))
    f_dim = float(lex.get("diminisher_factor", 0.5))
    families = {f: _unit(prev.get(f, 0.0)) for f in PERCEPTION_FAMILIES}
    phrases, hits, level, forced = [], {}, {}, {}
    for f in PERCEPTION_FAMILIES:
        for kw in lex.get("families", {}).get(f, {}).get("keywords", []):
            pieces = str(kw).lower().split()
            for i in range(len(words)):
                if not _match_at(words, i, pieces):
                    continue
                lo, window = _window(words, i)
                mods = _read_modifiers(lex, window)
                first = lo + min(mods.values()) if mods else i
                start, end = words[first][1], words[i + len(pieces) - 1][2]
                change = ""  # the closest of more/less wins
                if "increase" in mods or "decrease" in mods:
                    change = "increase" if mods.get("increase", -1) > mods.get("decrease", -1) else "decrease"
                if "negations" in mods:
                    strength = 0.0
                    forced.setdefault(f, ("negated", 0.0))
                elif change == "decrease":
                    strength = families[f] * 0.5 if refining else 0.25
                    forced[f] = ("changed", strength)
                elif change == "increase":
                    strength = min(1.0, max(base, families[f] + 0.25)) if refining else 0.85
                    forced[f] = ("changed", strength)
                else:
                    strength = base * (f_int if "intensifiers" in mods else 1.0) * (f_dim if "diminishers" in mods else 1.0)
                    strength = min(1.0, max(0.0, strength))
                    hits[f] = hits.get(f, 0) + 1
                    level[f] = max(level.get(f, 0.0), strength)
                phrases.append({"text": description[start:end], "family": f, "strength": round(strength, 2), "start": start})
    for f, v in level.items():
        v = min(1.0, max(0.0, v + bonus * (hits[f] - 1)))
        families[f] = max(families[f], v) if refining else v
    for f, (why, v) in forced.items():
        if why == "negated" and f in level:
            continue  # "not blurry, but doubled": the positive mention wins
        families[f] = min(1.0, max(0.0, v))
    families = {f: round(v, 2) for f, v in families.items()}
    phrases.sort(key=lambda p: -len(p["text"]))
    kept, covered = [], []
    for p in phrases:
        s0, e0 = p["start"], p["start"] + len(p["text"])
        if any(c[2] == p["family"] and s0 < c[1] and e0 > c[0] for c in covered):
            continue
        covered.append((s0, e0, p["family"]))
        kept.append(p)
    return {"families": families, "phrases": kept, "summary": summarize_families(families)}, "mock:lexicon"


def interpret_perception(cfg: Config, description: str, previous: dict | None = None) -> tuple[dict, str]:
    user = "What they saw, in their own words:\n\n" + description
    if previous and isinstance(previous.get("families"), dict):
        prev = {f: _unit(previous["families"].get(f, 0.0)) for f in PERCEPTION_FAMILIES}
        user = ("Previous reading (refine it): " + json.dumps(prev)
                + ("\nPrevious description: " + str(previous.get("description", ""))[:600] if previous.get("description") else "")
                + "\n\nThe refinement, in their own words:\n\n" + description)
    messages = [{"role": "system", "content": perception_prompt()}, {"role": "user", "content": user}]
    raw, model = _call_json_chat(cfg, messages, max_tokens=700, temperature=0.3, model=cfg.dialogue_model(),
                                 schema=PERCEPTION_SCHEMA, schema_name="perception_reading")
    return raw, model


# --- Daily budget (hosting) ---------------------------------------------------------

class DailyBudget:
    """Usage per local calendar day, kept in a small JSON file so a cap survives
    restarts. Shared by the memory proxy and the voice director. A cap of 0
    means unlimited; without a path the count lives in memory only."""

    def __init__(self, path: "Path | str | None", caps: dict):
        self.path = Path(path) if path else None
        self.caps = {k: int(v) for k, v in caps.items()}
        self._lock = threading.Lock()
        self._day = ""
        self._used: dict = {}
        self._load()

    @staticmethod
    def today() -> str:
        return time.strftime("%Y-%m-%d")

    def _load(self) -> None:
        self._day, self._used = self.today(), {}
        if self.path and self.path.exists():
            try:
                d = json.loads(self.path.read_text(encoding="utf-8"))
                if isinstance(d, dict) and d.get("day") == self._day and isinstance(d.get("used"), dict):
                    self._used = {str(k): int(v) for k, v in d["used"].items() if isinstance(v, (int, float))}
            except (OSError, ValueError):
                pass

    def _save(self) -> None:
        if not self.path:
            return
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps({"day": self._day, "used": self._used}), encoding="utf-8")
            os.replace(tmp, self.path)
        except OSError:
            pass

    def allow(self, key: str, amount: int = 1) -> bool:
        """Count `amount` against today's cap for `key`; False (and nothing
        counted) if it would go over."""
        with self._lock:
            if self._day != self.today():
                self._day, self._used = self.today(), {}
            cap = self.caps.get(key, 0)
            used = self._used.get(key, 0)
            if cap > 0 and used + amount > cap:
                return False
            self._used[key] = used + amount
            self._save()
            return True

    def status(self) -> dict:
        with self._lock:
            return {"day": self._day, "used": dict(self._used), "caps": dict(self.caps)}


# --- Voice dialogue (/v1/chat) ------------------------------------------------------

class RateLimiter:
    """Sliding one-minute window. Thread-safe."""

    def __init__(self, per_minute: int):
        self.per_minute = max(1, per_minute)
        self._times: list[float] = []
        self._lock = threading.Lock()

    def allow(self, now: float | None = None) -> bool:
        now = time.monotonic() if now is None else now
        with self._lock:
            self._times = [t for t in self._times if now - t < 60.0]
            if len(self._times) >= self.per_minute:
                return False
            self._times.append(now)
            return True


MOCK_CHAT_LINE = {"text": "You were not supposed to hear this part.", "to": "player",
                  "delivery": "whisper", "end": False}


def validate_chat_request(req) -> tuple[list[dict] | None, str]:
    """Return (messages, "") or (None, reason)."""
    if not isinstance(req, dict):
        return None, "body must be an object"
    messages = req.get("messages")
    if not isinstance(messages, list) or not messages:
        return None, "'messages' must be a non-empty list"
    if len(messages) > MAX_CHAT_MESSAGES:
        return None, f"at most {MAX_CHAT_MESSAGES} messages"
    out, total = [], 0
    for m in messages:
        if not isinstance(m, dict) or m.get("role") not in ("system", "user", "assistant") \
                or not isinstance(m.get("content"), str):
            return None, "each message needs a role (system/user/assistant) and string content"
        total += len(m["content"])
        out.append({"role": m["role"], "content": m["content"]})
    if total > MAX_CHAT_CHARS:
        return None, f"messages exceed {MAX_CHAT_CHARS} characters"
    return out, ""


def chat_completion(cfg: Config, messages: list[dict], max_tokens: int, temperature: float,
                    want_json: bool) -> tuple[str, str]:
    """One short completion for a voice line. Returns (content, model)."""
    body = {
        "model": cfg.dialogue_model(),
        "messages": messages,
        "temperature": min(max(temperature, 0.0), 1.5),
        "max_tokens": min(max(int(max_tokens), 16), MAX_CHAT_TOKENS),
    }
    if want_json:
        body["response_format"] = {"type": "json_object"}
    try:
        resp = _post(cfg, body)
    except ProxyError as e:
        rejected = e.status == 400 and any(w in e.message for w in ("response_format", "json_object"))
        if not (want_json and rejected):
            raise
        body.pop("response_format", None)
        resp = _post(cfg, body)
    return _content(resp), str(resp.get("model") or cfg.dialogue_model())


# --- HTTP server --------------------------------------------------------------------

class Handler(BaseHTTPRequestHandler):
    server_version = "psy-memory-proxy/1"
    cfg: Config  # set on the subclass created by make_server()
    chat_limiter: "RateLimiter"
    perception_limiter: "RateLimiter"
    budget: "DailyBudget"

    def log_message(self, fmt: str, *args) -> None:  # never log bodies or headers
        log.info("%s %s", self.address_string(), fmt % args)

    def _send(self, status: int, payload: dict) -> None:
        data = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        if self.path.rstrip("/") == "/health":
            self._send(200, {"ok": True, "mock": self.cfg.mock, "model": self.cfg.model,
                             "chat_model": self.cfg.dialogue_model()})
        else:
            self._send(404, {"ok": False, "error": "not found"})

    def _read_json(self, limit: int) -> tuple[bool, object]:
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            length = -1
        if length < 0 or length > limit:
            self._send(413, {"ok": False, "error": f"request body must be at most {limit} bytes"})
            return False, None
        try:
            return True, json.loads(self.rfile.read(length) or b"null")
        except (json.JSONDecodeError, UnicodeDecodeError):
            self._send(400, {"ok": False, "error": "body is not JSON"})
            return False, None

    def do_POST(self) -> None:
        path = self.path.rstrip("/")
        if path == "/v1/chat":
            self._chat()
            return
        if path == "/v1/perception":
            self._perception()
            return
        if path != "/v1/memory":
            self._send(404, {"ok": False, "error": "not found"})
            return
        ok, req = self._read_json(MAX_REQUEST_BYTES)
        if not ok:
            return
        description = req.get("description") if isinstance(req, dict) else None
        if not isinstance(description, str) or not description.strip():
            self._send(400, {"ok": False, "error": "'description' must be a non-empty string"})
            return
        description = description.strip()[:MAX_DESCRIPTION]
        if not self.cfg.mock and not self.budget.allow("memory"):
            self._send(429, {"ok": False, "error": "daily memory limit reached; the game uses its offline generator"})
            return
        try:
            if self.cfg.mock:
                spec, model = mock_spec(description)
            else:
                spec, model = generate_spec(self.cfg, description, compact=req.get("compact") is True)
        except ProxyError as e:
            log.warning("generation failed: %s", self.cfg.scrub(e.message))
            self._send(502 if e.status >= 400 else e.status, {"ok": False, "error": self.cfg.scrub(e.message)})
            return
        except Exception as e:  # noqa: BLE001 - never leak a traceback to the client
            log.exception("unexpected error")
            self._send(500, {"ok": False, "error": self.cfg.scrub(f"internal error: {type(e).__name__}")})
            return
        self._send(200, {"ok": True, "spec": spec, "model": model})

    def _perception(self) -> None:
        ok, req = self._read_json(MAX_REQUEST_BYTES)
        if not ok:
            return
        description = req.get("description") if isinstance(req, dict) else None
        if not isinstance(description, str) or not description.strip():
            self._send(400, {"ok": False, "error": "'description' must be a non-empty string"})
            return
        description = description.strip()[:MAX_PERCEPTION_DESCRIPTION]
        previous = req.get("previous")
        if previous is not None and not isinstance(previous, dict):
            self._send(400, {"ok": False, "error": "'previous' must be an object"})
            return
        if self.cfg.mock:
            raw, model = mock_perception(description, previous)
            self._send(200, {"ok": True, "reading": sanitize_reading(raw, description), "model": model})
            return
        if not self.perception_limiter.allow():
            self._send(429, {"ok": False, "error": "perception rate limit reached; the game reads it offline"})
            return
        if not self.budget.allow("perception"):
            self._send(429, {"ok": False, "error": "daily perception limit reached; the game reads it offline"})
            return
        try:
            raw, model = interpret_perception(self.cfg, description, previous)
        except ProxyError as e:
            log.warning("perception failed: %s", self.cfg.scrub(e.message))
            self._send(502, {"ok": False, "error": self.cfg.scrub(e.message)})
            return
        except Exception as e:  # noqa: BLE001
            log.exception("unexpected perception error")
            self._send(500, {"ok": False, "error": self.cfg.scrub(f"internal error: {type(e).__name__}")})
            return
        self._send(200, {"ok": True, "reading": sanitize_reading(raw, description), "model": model})

    def _chat(self) -> None:
        ok, req = self._read_json(MAX_CHAT_CHARS * 2 + 4096)
        if not ok:
            return
        messages, err = validate_chat_request(req)
        if messages is None:
            self._send(400, {"ok": False, "error": err})
            return
        if self.cfg.mock:
            self._send(200, {"ok": True, "content": json.dumps(MOCK_CHAT_LINE), "model": "mock"})
            return
        if not self.chat_limiter.allow():
            self._send(429, {"ok": False, "error": "chat rate limit reached; try again shortly"})
            return
        if not self.budget.allow("chat"):
            self._send(429, {"ok": False, "error": "daily chat limit reached"})
            return
        try:
            max_tokens = int(req.get("max_tokens", 120))
            temperature = float(req.get("temperature", 0.9))
        except (TypeError, ValueError):
            self._send(400, {"ok": False, "error": "max_tokens/temperature must be numbers"})
            return
        try:
            content, model = chat_completion(self.cfg, messages, max_tokens, temperature, bool(req.get("json", False)))
        except ProxyError as e:
            log.warning("chat failed: %s", self.cfg.scrub(e.message))
            self._send(502, {"ok": False, "error": self.cfg.scrub(e.message)})
            return
        except Exception as e:  # noqa: BLE001
            log.exception("unexpected chat error")
            self._send(500, {"ok": False, "error": self.cfg.scrub(f"internal error: {type(e).__name__}")})
            return
        self._send(200, {"ok": True, "content": content[:4000], "model": model})


def make_server(cfg: Config, host: str = "127.0.0.1", port: int = 8765) -> ThreadingHTTPServer:
    usage = Path(cfg.state_dir) / "usage.json" if cfg.state_dir else None
    budget = DailyBudget(usage, {"memory": cfg.daily_memory_cap, "chat": cfg.daily_chat_cap,
                                 "perception": cfg.daily_perception_cap})
    handler = type("BoundHandler", (Handler,), {"cfg": cfg, "chat_limiter": RateLimiter(cfg.chat_rpm),
                                                "perception_limiter": RateLimiter(cfg.chat_rpm), "budget": budget})
    return ThreadingHTTPServer((host, port), handler)


def _is_loopback(host: str) -> bool:
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return host == "localhost"


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8765)
    p.add_argument("--model", default=None, help="override MEMORY_LLM_MODEL")
    p.add_argument("--mock", action="store_true", help="no LLM; return example specs")
    p.add_argument("--env-file", type=Path, default=DEFAULT_ENV_FILE,
                   help="KEY=VALUE file to load (default: tools/memory_proxy/.env); real env vars win")
    args = p.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    loaded = load_env_file(args.env_file)
    if loaded:
        log.info("loaded %s from %s", ", ".join(loaded), args.env_file)
    cfg = Config.from_env(mock=args.mock, model=args.model)
    if not cfg.mock and not cfg.api_key:
        print("No API key: put OPENROUTER_API_KEY=... in tools/memory_proxy/.env (or export it), or run with --mock.", file=sys.stderr)
        return 2
    if not _is_loopback(args.host):
        log.warning("binding to %s exposes the proxy (and your API quota) beyond this machine", args.host)
    server = make_server(cfg, args.host, args.port)
    log.info("memory proxy on http://%s:%d/v1/memory  (%s)", args.host, args.port,
             "mock" if cfg.mock else f"model {cfg.model} via {cfg.base_url}")
    log.info("voice chat on http://%s:%d/v1/chat  (model %s, %d/min)", args.host, args.port,
             cfg.dialogue_model(), cfg.chat_rpm)
    log.info("perception readings on http://%s:%d/v1/perception  (model %s)", args.host, args.port,
             "mock lexicon" if cfg.mock else cfg.dialogue_model())
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
