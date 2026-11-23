#!/usr/bin/env python3
"""Build psy-godot/data/asset_catalog.json from inspected GLB metrics."""

from __future__ import annotations

import json
import math
import os
import struct
from pathlib import Path

RAW_METRICS_PATH = Path(
    "/home/solus/.gemini/antigravity/brain/b3996f2d-6f11-46bd-8994-3e5f0470c415/scratch/raw_asset_metrics.json"
)
REPO_ROOT = Path(__file__).resolve().parents[1]
OUT_PATH = REPO_ROOT / "data" / "asset_catalog.json"

# Per-path curated overrides:
# (id, category, anchor_hint, target_scale, yaw_deg, tags, is_surface, light_cfg)
# yaw_deg aligns model front -> local -Z (Godot convention).
OVERRIDES: dict[str, dict] = {
    # --- PSX Mega Pack (meter scale, rich analog horror textures) ---
    "psx_mega/armchair_1.glb": {
        "id": "armchair",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["living_room", "bedroom", "study", "retro", "lounge"],
        "desc": "worn fabric armchair",
    },
    "psx_mega/armchair_2.glb": {
        "id": "armchair_compact",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["living_room", "waiting_room", "retro", "study"],
        "desc": "compact upholstered armchair",
    },
    "psx_mega/sofa_1.glb": {
        "id": "sofa",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["living_room", "apartment", "lobby", "retro"],
        "desc": "wide vintage sofa",
    },
    "psx_mega/sofa_3.glb": {
        "id": "sofa_dark",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["living_room", "motel", "office", "retro"],
        "desc": "low three-seat couch",
    },
    "psx_mega/sofa_4.glb": {
        "id": "sofa_plush",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["living_room", "bedroom", "retro", "parlor"],
        "desc": "cushioned parlor couch",
    },
    "psx_mega/sofa_5.glb": {
        "id": "loveseat",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["living_room", "motel", "study"],
        "desc": "two-seat sofa",
    },
    "psx_mega/chair_mp_1.glb": {
        "id": "stool_wooden",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["kitchen", "diner", "bar", "workshop"],
        "surface": True,
        "desc": "low wooden stool",
    },
    "psx_mega/chair_mp_2.glb": {
        "id": "chair_simple",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["kitchen", "classroom", "interrogation", "dining"],
        "desc": "simple wooden chair",
    },
    "psx_mega/chair_mp_3.glb": {
        "id": "chair_dining",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["dining", "kitchen", "bedroom", "study"],
        "desc": "high-back wooden chair",
    },
    "psx_mega/chair_mp_4.glb": {
        "id": "chair_padded",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["office", "dining", "study", "retro"],
        "desc": "padded dining chair",
    },
    "psx_mega/chair_mp_5.glb": {
        "id": "chair_wooden",
        "cat": "seating",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["school", "kitchen", "hallway", "study"],
        "desc": "slatted wooden chair",
    },
    "psx_mega/bed_1.glb": {
        "id": "bed_single",
        "cat": "bed_storage",
        "scale": 0.9,
        "yaw": 90,
        "tags": ["bedroom", "hospital", "dorm", "motel"],
        "desc": "iron-frame single bed",
    },
    "psx_mega/bed_2.glb": {
        "id": "bed_bunk",
        "cat": "bed_storage",
        "scale": 0.9,
        "yaw": 90,
        "tags": ["bedroom", "barracks", "dorm", "cabin"],
        "desc": "tall frame bed",
    },
    "psx_mega/bed_4.glb": {
        "id": "bed_double",
        "cat": "bed_storage",
        "scale": 0.9,
        "yaw": 90,
        "tags": ["bedroom", "motel", "home", "apartment"],
        "desc": "double wooden bed",
    },
    "psx_mega/bed_5.glb": {
        "id": "bed_cot",
        "cat": "bed_storage",
        "scale": 0.9,
        "yaw": 90,
        "tags": ["bedroom", "shelter", "basement", "attic"],
        "desc": "low mattress bed",
    },
    "psx_mega/old_mattress_mp_1.glb": {
        "id": "old_mattress",
        "cat": "bed_storage",
        "scale": 0.9,
        "yaw": 90,
        "tags": ["abandoned", "basement", "attic", "alley"],
        "desc": "stained bare mattress",
    },
    "psx_mega/pillow_mp_1.glb": {
        "id": "pillow",
        "cat": "clutter",
        "anchor": "surface",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["bedroom", "living_room", "bed"],
        "desc": "worn fabric pillow",
    },
    "psx_mega/carpet_mp_1.glb": {
        "id": "rug_vintage",
        "cat": "bed_storage",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["living_room", "bedroom", "hallway", "study"],
        "desc": "frayed woven area rug",
    },
    "psx_mega/coffee_table_1.glb": {
        "id": "coffee_table",
        "cat": "table",
        "scale": 0.9,
        "yaw": 0,
        "tags": ["living_room", "lounge", "motel", "apartment"],
        "surface": True,
        "desc": "low rectangular coffee table",
    },
    "psx_mega/dinner_table_1.glb": {
        "id": "dining_table",
        "cat": "table",
        "scale": 0.95,
        "yaw": 0,
        "tags": ["dining", "kitchen", "cabin", "diner"],
        "surface": True,
        "desc": "sturdy wooden dining table",
    },
    "psx_mega/table_large_2.glb": {
        "id": "work_table",
        "cat": "table",
        "scale": 0.95,
        "yaw": 0,
        "tags": ["workshop", "office", "lab", "basement"],
        "surface": True,
        "desc": "wide wooden worktable",
    },
    "psx_mega/table_large_3.glb": {
        "id": "counter_table",
        "cat": "table",
        "scale": 0.95,
        "yaw": 0,
        "tags": ["lab", "diner", "office", "garage"],
        "surface": True,
        "desc": "long narrow utility table",
    },
    "psx_mega/bedside_table_1.glb": {
        "id": "nightstand",
        "cat": "table",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["bedroom", "motel", "hospital"],
        "surface": True,
        "desc": "wooden bedside nightstand",
    },
    "psx_mega/bedside_table_2.glb": {
        "id": "end_table",
        "cat": "table",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["bedroom", "living_room", "study"],
        "surface": True,
        "desc": "drawer side table",
    },
    "psx_mega/tv_table_1.glb": {
        "id": "tv_stand",
        "cat": "table",
        "scale": 0.95,
        "yaw": 180,
        "tags": ["living_room", "motel", "bedroom", "retro"],
        "surface_override_ratio": 1.0,
        "surface": True,
        "desc": "wooden TV cabinet stand",
    },
    "psx_mega/tv_table_4.glb": {
        "id": "media_console",
        "cat": "table",
        "scale": 0.9,
        "yaw": 180,
        "tags": ["living_room", "study", "retro"],
        "surface": True,
        "desc": "tall wooden media console",
    },
    "psx_mega/display_cabinet_mp_1.glb": {
        "id": "display_cabinet",
        "cat": "bed_storage",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["museum", "shop", "dining", "parlor"],
        "desc": "glass-front display cabinet",
    },
    "psx_mega/display_cabinet_mp_2.glb": {
        "id": "china_cabinet",
        "cat": "bed_storage",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["museum", "dining", "store", "parlor"],
        "desc": "double glass showcase cabinet",
    },
    "psx_mega/shelf_mp_2.glb": {
        "id": "bookcase_small",
        "cat": "bed_storage",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["study", "bedroom", "office", "pantry"],
        "desc": "medium wooden shelf unit",
    },
    "psx_mega/shelf_mp_4.glb": {
        "id": "bookshelf_tall",
        "cat": "bed_storage",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["library", "study", "office", "living_room"],
        "desc": "tall wooden bookcase",
    },
    "psx_mega/shelf_mp_6.glb": {
        "id": "wall_shelf",
        "cat": "bed_storage",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["study", "garage", "kitchen", "storage"],
        "desc": "narrow utility shelf",
    },
    "psx_mega/wardrobe_mp_1.glb": {
        "id": "wardrobe",
        "cat": "bed_storage",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["bedroom", "attic", "hotel", "closet"],
        "desc": "tall wooden wardrobe",
    },
    "psx_mega/tv_mp_1.glb": {
        "id": "crt_tv",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["living_room", "bedroom", "motel", "retro", "analog"],
        "light": {"color": "#7898b0", "energy": 0.45, "range": 3.5, "pos": [0.0, 0.42, -0.24]},
        "emissive": "preserve",
        "desc": "bulky 90s CRT television",
    },
    "psx_mega/tv_remote_mp_1.glb": {
        "id": "tv_remote",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.25,
        "yaw": 0,
        "tags": ["living_room", "motel", "retro"],
        "desc": "television remote control",
    },
    "psx_mega/vhs_tape_1.glb": {
        "id": "vhs_tape",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.25,
        "yaw": 0,
        "tags": ["living_room", "video", "retro", "analog"],
        "desc": "black VHS cassette tape",
    },
    "psx_mega/cassette_tape_mp_1.glb": {
        "id": "cassette_tape",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.35,
        "yaw": 0,
        "tags": ["bedroom", "music", "car", "retro", "analog"],
        "desc": "audio cassette tape",
    },
    "psx_mega/pc_monitor_mp_1.glb": {
        "id": "crt_monitor",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["office", "study", "bedroom", "lab", "retro"],
        "light": {"color": "#80b898", "energy": 0.4, "range": 3.0, "pos": [0.0, 0.28, -0.22]},
        "emissive": "preserve",
        "desc": "beige CRT computer monitor",
    },
    "psx_mega/pc_keyboard_mp_1.glb": {
        "id": "keyboard",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["office", "desk", "study", "retro"],
        "desc": "mechanical PC keyboard",
    },
    "psx_mega/pc_mouse_mp_1.glb": {
        "id": "mouse",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.2,
        "yaw": 180,
        "tags": ["office", "desk", "study"],
        "desc": "beige corded computer mouse",
    },
    "psx_mega/pc_mp_1.glb": {
        "id": "desktop_pc",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["office", "desk", "study", "retro"],
        "desc": "beige 90s desktop tower",
    },
    "psx_mega/floppy_disc_1.glb": {
        "id": "floppy_disk",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.35,
        "yaw": 0,
        "tags": ["office", "desk", "retro"],
        "desc": "3.5-inch floppy disk",
    },
    "psx_mega/cell_phone_1.glb": {
        "id": "flip_phone",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.25,
        "yaw": 0,
        "tags": ["desk", "nightstand", "retro", "call"],
        "desc": "early 2000s candybar phone",
    },
    "psx_mega/cell_phone_3.glb": {
        "id": "cell_phone",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.25,
        "yaw": 0,
        "tags": ["desk", "nightstand", "retro", "call"],
        "desc": "old mobile phone",
    },
    "psx_mega/walkie_talkie_1.glb": {
        "id": "walkie_talkie",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.1,
        "yaw": 0,
        "tags": ["security", "forest", "industrial", "bunker"],
        "desc": "handheld radio transceiver",
    },
    "psx_mega/walkie_talkie_2.glb": {
        "id": "radio_handset",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.1,
        "yaw": 0,
        "tags": ["security", "camp", "station"],
        "desc": "rugged two-way radio",
    },
    "psx_mega/handheld_game_console_1.glb": {
        "id": "handheld_console",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.25,
        "yaw": 0,
        "tags": ["bedroom", "childhood", "retro"],
        "desc": "pocket handheld game console",
    },
    "psx_mega/handheld_tablet_1.glb": {
        "id": "clipboard_tablet",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.2,
        "yaw": 0,
        "tags": ["hospital", "office", "lab"],
        "desc": "small electronic notepad",
    },
    "psx_mega/dosimeter_1.glb": {
        "id": "dosimeter",
        "cat": "electronics",
        "anchor": "surface",
        "scale": 1.1,
        "yaw": 0,
        "tags": ["bunker", "lab", "industrial"],
        "desc": "analog radiation meter",
    },
    "psx_mega/vending_machine_1.glb": {
        "id": "vending_machine",
        "cat": "electronics",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["hallway", "subway", "station", "motel", "diner", "street"],
        "light": {"color": "#d8ecff", "energy": 0.9, "range": 5.5, "pos": [0.0, 1.15, -0.38]},
        "emissive": "preserve",
        "desc": "illuminated soda vending machine",
    },
    "psx_mega/flashlight_mp_1.glb": {
        "id": "flashlight",
        "cat": "lighting",
        "anchor": "surface",
        "scale": 1.2,
        "yaw": 0,
        "tags": ["basement", "forest", "attic", "desk"],
        "light": {"color": "#ffe8ba", "energy": 0.65, "range": 4.5, "pos": [0.0, 0.06, -0.16]},
        "emissive": "preserve",
        "desc": "heavy metal flashlight",
    },
    "psx_mega/ceiling_fan_mp_1_1_light_on.glb": {
        "id": "ceiling_fan_light",
        "cat": "lighting",
        "anchor": "ceiling",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["bedroom", "living_room", "diner", "office"],
        "light": {"color": "#ffd898", "energy": 2.2, "range": 12.0, "pos": [0.0, -0.5, 0.0]},
        "emissive": "preserve",
        "desc": "hanging ceiling fixture light",
    },
    "psx_mega/ceiling_lamp_1_on.glb": {
        "id": "ceiling_lamp_panel",
        "cat": "lighting",
        "anchor": "ceiling",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["office", "hospital", "school", "corridor"],
        "light": {"color": "#e8f2ff", "energy": 2.6, "range": 14.0, "pos": [0.0, -0.25, 0.0]},
        "emissive": "preserve",
        "desc": "square recessed ceiling lamp",
    },
    "psx_mega/ceiling_lamp_2_on.glb": {
        "id": "ceiling_lamp_strip",
        "cat": "lighting",
        "anchor": "ceiling",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["hallway", "basement", "kitchen", "hospital"],
        "light": {"color": "#eef4ff", "energy": 2.4, "range": 13.0, "pos": [0.0, -0.25, 0.0]},
        "emissive": "preserve",
        "desc": "rectangular ceiling fixture",
    },
    "psx_mega/ceiling_lamp_4_on.glb": {
        "id": "fluorescent_lamp",
        "cat": "lighting",
        "anchor": "ceiling",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["subway", "hospital", "garage", "office", "hallway"],
        "light": {"color": "#dff0ff", "energy": 2.8, "range": 14.0, "pos": [0.0, -0.2, 0.0]},
        "emissive": "preserve",
        "desc": "twin-tube fluorescent ceiling light",
    },
    "psx_mega/ceiling_lamp_mp_1_on.glb": {
        "id": "pendant_lamp",
        "cat": "lighting",
        "anchor": "ceiling",
        "scale": 1.0,
        "yaw": 0,
        "tags": ["kitchen", "bedroom", "bar", "basement"],
        "light": {"color": "#ffcf86", "energy": 2.2, "range": 11.0, "pos": [0.0, -0.25, 0.0]},
        "emissive": "preserve",
        "desc": "hanging metal shade lamp",
    },
    "psx_mega/lamp_1_on.glb": {
        "id": "wall_lamp_bar",
        "cat": "lighting",
        "anchor": "wall",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["bathroom", "mirror", "hallway", "motel"],
        "light": {"color": "#ffe2ae", "energy": 1.5, "range": 8.5, "pos": [0.0, 0.0, -0.2]},
        "emissive": "preserve",
        "desc": "wall-mounted vanity tube lamp",
    },
    "psx_mega/lamp_2_on.glb": {
        "id": "wall_sconce",
        "cat": "lighting",
        "anchor": "wall",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["corridor", "apartment", "motel", "church"],
        "light": {"color": "#ffcb82", "energy": 1.6, "range": 9.0, "pos": [0.0, 0.0, -0.2]},
        "emissive": "preserve",
        "desc": "glass bulkhead wall sconce",
    },
    "psx_mega/lamp_3_on.glb": {
        "id": "wall_fluorescent",
        "cat": "lighting",
        "anchor": "wall",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["subway", "tunnel", "garage", "hospital"],
        "light": {"color": "#dff0ff", "energy": 1.9, "range": 10.0, "pos": [0.0, -0.1, -0.25]},
        "emissive": "preserve",
        "desc": "industrial wall fluorescent light",
    },
    "psx_mega/lamp_5_on.glb": {
        "id": "cage_wall_lamp",
        "cat": "lighting",
        "anchor": "wall",
        "scale": 1.0,
        "yaw": 180,
        "tags": ["basement", "tunnel", "industrial", "dock"],
        "light": {"color": "#ffd28a", "energy": 1.6, "range": 9.0, "pos": [0.0, -0.05, -0.25]},
        "emissive": "preserve",
        "desc": "caged bunker wall lamp",
    },
    # Clutter / tabletop details
    "psx_mega/ashtray_1.glb": {"id": "ashtray", "cat": "clutter", "anchor": "surface", "scale": 1.35, "yaw": 0, "tags": ["living_room", "bar", "motel", "desk"], "desc": "glass ashtray"},
    "psx_mega/cigs_packet_1.glb": {"id": "cigarette_pack", "cat": "clutter", "anchor": "surface", "scale": 1.35, "yaw": 0, "tags": ["bar", "motel", "desk"], "desc": "crumpled cigarette pack"},
    "psx_mega/cig_2.glb": {"id": "cigarette", "cat": "clutter", "anchor": "surface", "scale": 1.6, "yaw": 0, "tags": ["ashtray", "desk", "bar"], "desc": "smoldering cigarette"},
    "psx_mega/lighter_mp_1.glb": {"id": "lighter", "cat": "clutter", "anchor": "surface", "scale": 1.4, "yaw": 0, "tags": ["bar", "camp", "desk"], "desc": "metal pocket lighter"},
    "psx_mega/matchbox_1.glb": {"id": "matchbox", "cat": "clutter", "anchor": "surface", "scale": 1.45, "yaw": 0, "tags": ["kitchen", "cabin", "desk"], "desc": "striker matchbox"},
    "psx_mega/book_mp_1.glb": {"id": "closed_book", "cat": "clutter", "anchor": "surface", "scale": 1.15, "yaw": 0, "tags": ["study", "bedroom", "library", "desk"], "desc": "hardcover book"},
    "psx_mega/open_book_mp_1.glb": {"id": "open_book", "cat": "clutter", "anchor": "surface", "scale": 1.15, "yaw": 180, "tags": ["study", "desk", "church", "altar"], "desc": "open readable book"},
    "psx_mega/notebook_1.glb": {"id": "notebook", "cat": "clutter", "anchor": "surface", "scale": 1.25, "yaw": 0, "tags": ["desk", "school", "journal"], "desc": "spiral notebook"},
    "psx_mega/photo_frame_mp_1.glb": {"id": "photo_frame_portrait", "cat": "clutter", "anchor": "surface", "scale": 1.25, "yaw": 180, "tags": ["bedroom", "living_room", "desk", "memory"], "desc": "standing vertical photo frame"},
    "psx_mega/photo_frame_mp_2.glb": {"id": "photo_frame", "cat": "clutter", "anchor": "surface", "scale": 1.25, "yaw": 180, "tags": ["bedroom", "living_room", "desk", "memory"], "desc": "standing horizontal photo frame"},
    "psx_mega/key_mp_1.glb": {"id": "brass_key", "cat": "clutter", "anchor": "surface", "scale": 1.8, "yaw": 0, "tags": ["desk", "door", "hotel", "mystery"], "desc": "old brass key"},
    "psx_mega/keycard_1.glb": {"id": "keycard", "cat": "clutter", "anchor": "surface", "scale": 1.5, "yaw": 0, "tags": ["hotel", "office", "lab"], "desc": "plastic keycard"},
    "psx_mega/cash_1.glb": {"id": "cash_stack", "cat": "clutter", "anchor": "surface", "scale": 1.25, "yaw": 0, "tags": ["desk", "motel", "diner", "register"], "desc": "folded paper bills"},
    "psx_mega/canned_food_mp_1.glb": {"id": "canned_food", "cat": "food", "anchor": "surface", "scale": 1.15, "yaw": 0, "tags": ["kitchen", "pantry", "shelter"], "desc": "tin can of food"},
    "psx_mega/tin_can_mp_1_rusty.glb": {"id": "rusty_can", "cat": "clutter", "anchor": "surface", "scale": 1.15, "yaw": 0, "tags": ["alley", "basement", "abandoned"], "desc": "dented rusty tin can"},
    "psx_mega/glass_bottle_1.glb": {"id": "glass_bottle", "cat": "food", "anchor": "surface", "scale": 1.05, "yaw": 0, "tags": ["bar", "kitchen", "table", "alley"], "desc": "amber glass bottle"},
    "psx_mega/glass_bottle_2.glb": {"id": "liquor_bottle", "cat": "food", "anchor": "surface", "scale": 1.05, "yaw": 0, "tags": ["bar", "table", "study"], "desc": "green glass bottle"},
    "psx_mega/plate_mp_1.glb": {"id": "plate", "cat": "food", "anchor": "surface", "scale": 1.0, "yaw": 0, "tags": ["kitchen", "dining", "diner"], "desc": "ceramic dinner plate"},
    "psx_mega/fork_mp_1.glb": {"id": "fork", "cat": "food", "anchor": "surface", "scale": 1.25, "yaw": 0, "tags": ["kitchen", "dining", "diner"], "desc": "metal dinner fork"},
    "psx_mega/spoon_mp_1.glb": {"id": "spoon", "cat": "food", "anchor": "surface", "scale": 1.25, "yaw": 0, "tags": ["kitchen", "dining", "diner"], "desc": "metal spoon"},
    "psx_mega/knife_mp_1.glb": {"id": "kitchen_knife", "cat": "clutter", "anchor": "surface", "scale": 1.05, "yaw": 0, "tags": ["kitchen", "table"], "desc": "steel kitchen knife"},
    "psx_mega/butcher_knife_mp_1.glb": {"id": "cleaver", "cat": "clutter", "anchor": "surface", "scale": 1.0, "yaw": 0, "tags": ["kitchen", "basement", "horror"], "desc": "heavy butcher knife"},
    "psx_mega/planter_pot_mp_1_full.glb": {"id": "potted_plant", "cat": "nature", "anchor": "floor", "scale": 1.3, "yaw": 0, "tags": ["living_room", "office", "apartment", "lobby"], "desc": "leafy indoor potted plant"},
    "psx_mega/potted_cactus_mp_1.glb": {"id": "potted_cactus", "cat": "nature", "anchor": "surface", "scale": 1.2, "yaw": 0, "tags": ["desk", "windowsill", "motel"], "desc": "small potted cactus"},
    "psx_mega/toy_brick_1.glb": {"id": "toy_block", "cat": "clutter", "anchor": "surface", "scale": 2.2, "yaw": 0, "tags": ["bedroom", "nursery", "childhood"], "desc": "plastic toy brick"},
    "psx_mega/bandage_mp_1.glb": {"id": "bandage_box", "cat": "medical", "anchor": "surface", "scale": 1.35, "yaw": 0, "tags": ["bathroom", "hospital", "cabinet"], "desc": "gauze bandage roll"},
    "psx_mega/pills_bottle_1.glb": {"id": "pill_bottle", "cat": "medical", "anchor": "surface", "scale": 1.45, "yaw": 0, "tags": ["bathroom", "bedroom", "hospital", "nightstand"], "desc": "orange prescription bottle"},
    "psx_mega/pills_bottle_2.glb": {"id": "medicine_bottle", "cat": "medical", "anchor": "surface", "scale": 1.45, "yaw": 0, "tags": ["bathroom", "hospital", "cabinet"], "desc": "tall medicine bottle"},
    "psx_mega/pills_packet_1.glb": {"id": "blister_pack", "cat": "medical", "anchor": "surface", "scale": 1.45, "yaw": 0, "tags": ["nightstand", "hospital", "bathroom"], "desc": "foil pill blister pack"},
    "psx_mega/syringe_mp_1.glb": {"id": "syringe", "cat": "medical", "anchor": "surface", "scale": 1.4, "yaw": 0, "tags": ["hospital", "lab", "alley"], "desc": "medical syringe"},
    "psx_mega/cross_1.glb": {"id": "cross_small", "cat": "graveyard", "anchor": "surface", "scale": 1.0, "yaw": 0, "tags": ["church", "bedroom", "altar"], "desc": "wooden crucifix"},
    "psx_mega/cross_mp_2.glb": {"id": "cross_ornate", "cat": "graveyard", "anchor": "surface", "scale": 1.0, "yaw": 0, "tags": ["church", "altar"], "desc": "brass altar cross"},
    "psx_mega/padlock_1.glb": {"id": "padlock", "cat": "clutter", "anchor": "surface", "scale": 1.5, "yaw": 180, "tags": ["locker", "basement", "gate"], "desc": "rusted steel padlock"},
    "psx_mega/brick_1.glb": {"id": "brick", "cat": "clutter", "anchor": "floor", "scale": 1.0, "yaw": 0, "tags": ["ruins", "alley", "construction"], "desc": "red clay brick"},
    "psx_mega/cardboard_box_1.glb": {"id": "cardboard_box_low", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["attic", "basement", "moving", "apartment", "storage"], "surface": True, "desc": "low taped moving box"},
    "psx_mega/cardboard_box_2.glb": {"id": "cardboard_box", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["attic", "basement", "moving", "storage", "office"], "surface": True, "desc": "tall moving cardboard box"},
    "psx_mega/wooden_crate_1.glb": {"id": "crate_low", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["warehouse", "dock", "basement"], "surface": True, "desc": "low wooden crate"},
    "psx_mega/wooden_crate_4.glb": {"id": "wooden_crate", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["warehouse", "dock", "cargo", "garage"], "surface": True, "desc": "heavy wooden shipping crate"},
    "psx_mega/supply_crate_1.glb": {"id": "supply_crate", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["bunker", "camp", "warehouse"], "surface": True, "desc": "reinforced supply case"},
    "psx_mega/metal_barrel_mp_1.glb": {"id": "metal_barrel", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["garage", "alley", "dock", "factory"], "surface": True, "desc": "rusted steel oil drum"},
    "psx_mega/metal_barrel_mp_2.glb": {"id": "drum_barrel", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["factory", "subway", "warehouse"], "surface": True, "desc": "dark industrial drum"},
    "psx_mega/jerrycan_1.glb": {"id": "jerrycan", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["garage", "trunk", "road"], "desc": "metal fuel jerrycan"},
    "psx_mega/car_battery_1.glb": {"id": "car_battery", "cat": "industrial", "anchor": "floor", "scale": 1.0, "yaw": 0, "tags": ["garage", "workshop", "basement"], "desc": "lead-acid car battery"},
    "psx_mega/hand_saw_1.glb": {"id": "hand_saw", "cat": "industrial", "anchor": "surface", "scale": 1.0, "yaw": 0, "tags": ["garage", "workshop", "shed"], "desc": "carpenter hand saw"},
    "psx_mega/screwdriver_mp_1.glb": {"id": "screwdriver", "cat": "industrial", "anchor": "surface", "scale": 1.25, "yaw": 0, "tags": ["garage", "workshop", "desk"], "desc": "flathead screwdriver"},
    # Wall & Structural Props (PSX Mega Pack)
    "psx_mega/clock_1.glb": {"id": "wall_clock", "cat": "wall_prop", "anchor": "wall", "scale": 1.15, "yaw": 0, "tags": ["living_room", "kitchen", "classroom", "office"], "desc": "round analog wall clock"},
    "psx_mega/clock_2.glb": {"id": "station_clock", "cat": "wall_prop", "anchor": "wall", "scale": 1.25, "yaw": 0, "tags": ["station", "school", "office"], "desc": "utility wall clock"},
    "psx_mega/painting_1.glb": {"id": "framed_painting", "cat": "wall_prop", "anchor": "wall", "scale": 1.2, "yaw": 180, "tags": ["living_room", "hallway", "bedroom", "parlor"], "desc": "dark framed painting"},
    "psx_mega/cobweb_1.glb": {"id": "cobweb", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["attic", "basement", "abandoned"], "desc": "corner cobweb"},
    "psx_mega/cobweb_2.glb": {"id": "cobweb_wide", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["attic", "basement", "abandoned"], "desc": "torn cobweb"},
    "psx_mega/electrical_outlet_1.glb": {"id": "wall_outlet", "cat": "wall_prop", "anchor": "wall", "scale": 1.2, "yaw": 180, "tags": ["bedroom", "office", "hallway"], "desc": "electrical wall outlet"},
    "psx_mega/light_switch_1.glb": {"id": "light_switch", "cat": "wall_prop", "anchor": "wall", "scale": 1.2, "yaw": 180, "tags": ["hallway", "bedroom", "office"], "desc": "plastic wall switch"},
    "psx_mega/vent_1.glb": {"id": "air_vent", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["office", "hospital", "subway", "hallway"], "desc": "louvered metal air vent"},
    "psx_mega/vent_2.glb": {"id": "grate_vent", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["basement", "tunnel", "industrial"], "desc": "duct ventilation grate"},
    "psx_mega/monitoring_screen_mp_1.glb": {"id": "wall_monitor", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["hospital", "security", "lab", "bunker"], "light": {"color": "#74d49c", "energy": 0.6, "range": 3.5, "pos": [0.0, 0.0, -0.35]}, "emissive": "preserve", "desc": "wall-mounted CRT security monitor"},
    "psx_mega/pipe_valve_holder_large_1.glb": {"id": "pipe_valve", "cat": "wall_prop", "anchor": "wall", "scale": 1.2, "yaw": 180, "tags": ["basement", "boiler", "tunnel"], "desc": "red industrial pipe valve"},
    "psx_mega/window_metal_bars_single.glb": {"id": "barred_window", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["prison", "basement", "hospital", "alley"], "desc": "iron-barred window frame"},
    "psx_mega/elevator_buttons_1.glb": {"id": "elevator_buttons", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["hotel", "office", "hospital", "elevator"], "desc": "illuminated elevator call panel"},
    "psx_mega/elevator_screen_1.glb": {"id": "floor_indicator", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["hotel", "elevator", "lobby"], "desc": "elevator floor display"},
    "psx_mega/elevator_sign_1.glb": {"id": "exit_sign", "cat": "wall_prop", "anchor": "wall", "scale": 1.0, "yaw": 180, "tags": ["hallway", "subway", "office", "hotel"], "emissive": "preserve", "light": {"color": "#ff6248", "energy": 0.55, "range": 3.5, "pos": [0.0, 0.0, -0.15]}, "desc": "glowing corridor sign"},
    "psx_mega/door_1_loose.glb": {"id": "wooden_door", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["bedroom", "hallway", "apartment"], "desc": "paneled wooden door"},
    "psx_mega/door_3_loose.glb": {"id": "metal_door", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["basement", "hospital", "subway"], "desc": "heavy painted security door"},
    "psx_mega/doorway_door_mp_1.glb": {"id": "doorway_frame", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["hallway", "apartment", "office"], "desc": "framed interior doorway"},
    "psx_mega/elevator_1.glb": {"id": "elevator_cab", "cat": "door_structure", "scale": 1.0, "yaw": 180, "tags": ["hotel", "office", "hospital", "lobby"], "desc": "open vintage elevator cabin"},
    "psx_mega/elevator_doorway_1.glb": {"id": "elevator_doors", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["hotel", "office", "lobby"], "desc": "closed steel elevator doors"},
    "psx_mega/pillar_1.glb": {"id": "concrete_pillar", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["subway", "garage", "lobby", "industrial"], "desc": "square concrete support column"},
    "psx_mega/pipe_1.glb": {"id": "vertical_pipe", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["basement", "boiler", "tunnel", "industrial"], "desc": "floor-to-ceiling rusted pipe"},
    "psx_mega/pipe_1_corner.glb": {"id": "pipe_elbow", "cat": "industrial", "scale": 1.0, "yaw": 0, "tags": ["basement", "industrial"], "desc": "angled pipe elbow"},
    "psx_mega/stairs_5_concrete.glb": {"id": "concrete_stairs", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["subway", "stairwell", "garage", "street"], "desc": "flight of concrete steps"},
    "psx_mega/stairs_5_wood.glb": {"id": "wooden_stairs", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["home", "attic", "cabin"], "desc": "flight of wooden stairs"},
    "psx_mega/tunnel_1.glb": {"id": "subway_tunnel", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["subway", "sewer", "underground", "train"], "desc": "tiled underground tunnel arch"},
    "psx_mega/toilet_mp_1.glb": {"id": "toilet", "cat": "bathroom", "scale": 1.0, "yaw": 180, "tags": ["bathroom", "motel", "public"], "desc": "porcelain toilet"},
    "psx_mega/toilet_cabin_mp_1.glb": {"id": "restroom_stall", "cat": "bathroom", "scale": 1.0, "yaw": 180, "tags": ["bathroom", "station", "school"], "desc": "partitioned restroom stall"},

    # --- CC0 Kenney Furniture & Kitchen (normalized ~2.0x tabletop -> meters) ---
    "cc0/furniture/bathroomSink.glb": {"id": "bathroom_sink", "cat": "bathroom", "scale": 1.85, "yaw": 180, "tags": ["bathroom", "motel", "home"], "desc": "ceramic pedestal sink"},
    "cc0/furniture/bathtub.glb": {"id": "bathtub", "cat": "bathroom", "scale": 1.45, "yaw": 0, "tags": ["bathroom", "home", "motel"], "desc": "deep porcelain bathtub"},
    "cc0/furniture/bear.glb": {"id": "teddy_bear", "cat": "clutter", "anchor": "surface", "scale": 1.0, "yaw": 180, "tags": ["bedroom", "childhood", "attic"], "desc": "stitched plush teddy bear"},
    "cc0/furniture/bookcaseOpen.glb": {"id": "open_bookcase", "cat": "bed_storage", "scale": 2.0, "yaw": 180, "tags": ["study", "living_room", "bedroom"], "desc": "open wooden bookcase"},
    "cc0/furniture/coatRackStanding.glb": {"id": "coat_rack", "cat": "bed_storage", "scale": 2.1, "yaw": 0, "tags": ["hallway", "entryway", "office"], "desc": "standing wooden coat rack"},
    "cc0/furniture/desk.glb": {"id": "study_desk", "cat": "table", "scale": 2.0, "yaw": 180, "tags": ["office", "bedroom", "study", "school"], "surface": True, "desc": "drawer writing desk"},
    "cc0/furniture/kitchenBar.glb": {"id": "kitchen_bar", "cat": "kitchen", "scale": 2.0, "yaw": 180, "tags": ["kitchen", "diner", "bar"], "surface": True, "desc": "kitchen island bar counter"},
    "cc0/furniture/kitchenCabinet.glb": {"id": "kitchen_counter", "cat": "kitchen", "scale": 2.0, "yaw": 180, "tags": ["kitchen", "diner"], "surface": True, "desc": "kitchen base counter cabinet"},
    "cc0/furniture/kitchenCabinetUpper.glb": {"id": "wall_cabinet", "cat": "wall_prop", "anchor": "wall", "scale": 2.0, "yaw": 180, "tags": ["kitchen"], "desc": "mounted upper kitchen cabinet"},
    "cc0/furniture/kitchenCoffeeMachine.glb": {"id": "coffee_maker", "cat": "kitchen", "anchor": "surface", "scale": 1.5, "yaw": 180, "tags": ["kitchen", "diner", "office", "breakroom"], "desc": "drip coffee maker"},
    "cc0/furniture/kitchenFridge.glb": {"id": "fridge", "cat": "kitchen", "scale": 2.0, "yaw": 180, "tags": ["kitchen", "apartment", "motel"], "desc": "vintage refrigerator"},
    "cc0/furniture/kitchenFridgeLarge.glb": {"id": "fridge_large", "cat": "kitchen", "scale": 2.0, "yaw": 180, "tags": ["kitchen", "home", "diner"], "desc": "double-door refrigerator"},
    "cc0/furniture/kitchenMicrowave.glb": {"id": "microwave", "cat": "kitchen", "anchor": "surface", "scale": 1.55, "yaw": 180, "tags": ["kitchen", "motel", "breakroom"], "desc": "countertop microwave oven"},
    "cc0/furniture/kitchenSink.glb": {"id": "kitchen_sink", "cat": "kitchen", "scale": 2.0, "yaw": 180, "tags": ["kitchen", "apartment"], "surface": True, "desc": "kitchen sink counter"},
    "cc0/furniture/kitchenStove.glb": {"id": "kitchen_stove", "cat": "kitchen", "scale": 2.0, "yaw": 180, "tags": ["kitchen", "home", "diner"], "surface": True, "desc": "four-burner kitchen stove"},

    # --- CC0 Food Pack (scaled down from giant Unity units -> table scale) ---
    "cc0/food/bowl-soup.glb": {"id": "soup_bowl", "cat": "food", "anchor": "surface", "scale": 0.45, "yaw": 0, "tags": ["kitchen", "dining", "diner"], "desc": "warm bowl of soup"},
    "cc0/food/burger.glb": {"id": "burger", "cat": "food", "anchor": "surface", "scale": 0.48, "yaw": 0, "tags": ["diner", "kitchen", "table"], "desc": "diner hamburger"},
    "cc0/food/cake.glb": {"id": "birthday_cake", "cat": "food", "anchor": "surface", "scale": 0.55, "yaw": 0, "tags": ["dining", "kitchen", "birthday"], "desc": "frosted birthday cake"},
    "cc0/food/cup-coffee.glb": {"id": "coffee_cup", "cat": "food", "anchor": "surface", "scale": 0.65, "yaw": 0, "tags": ["diner", "desk", "kitchen", "office"], "desc": "ceramic coffee cup"},
    "cc0/food/cup-saucer.glb": {"id": "saucer", "cat": "food", "anchor": "surface", "scale": 0.55, "yaw": 0, "tags": ["kitchen", "parlor"], "desc": "porcelain saucer"},
    "cc0/food/mug.glb": {"id": "coffee_mug", "cat": "food", "anchor": "surface", "scale": 0.48, "yaw": 0, "tags": ["desk", "kitchen", "diner", "office"], "desc": "heavy ceramic mug"},
    "cc0/food/pie.glb": {"id": "pie", "cat": "food", "anchor": "surface", "scale": 0.34, "yaw": 0, "tags": ["diner", "kitchen", "dining"], "desc": "baked fruit pie"},
    "cc0/food/plate-broken.glb": {"id": "broken_plate", "cat": "food", "anchor": "surface", "scale": 0.36, "yaw": 0, "tags": ["kitchen", "dining", "abandoned"], "desc": "shattered ceramic plate"},
    "cc0/food/soda-can.glb": {"id": "soda_can", "cat": "food", "anchor": "surface", "scale": 0.5, "yaw": 0, "tags": ["desk", "arcade", "diner", "street"], "desc": "aluminum soda can"},
    "cc0/food/wine-red.glb": {"id": "wine_bottle", "cat": "food", "anchor": "surface", "scale": 0.48, "yaw": 0, "tags": ["dining", "parlor", "kitchen"], "desc": "red wine bottle"},

    # --- CC0 Vehicles: Cars, Trains, Boats ---
    "cc0/car/ambulance.glb": {"id": "ambulance", "cat": "vehicle", "scale": 1.35, "yaw": 180, "tags": ["street", "hospital", "emergency", "road"], "desc": "vintage emergency ambulance"},
    "cc0/car/delivery.glb": {"id": "delivery_van", "cat": "vehicle", "scale": 1.35, "yaw": 180, "tags": ["street", "alley", "warehouse", "road"], "desc": "box delivery van"},
    "cc0/car/hatchback-sports.glb": {"id": "hatchback_car", "cat": "vehicle", "scale": 1.35, "yaw": 180, "tags": ["street", "garage", "parking"], "desc": "compact hatchback car"},
    "cc0/car/police.glb": {"id": "police_car", "cat": "vehicle", "scale": 1.35, "yaw": 180, "tags": ["street", "road", "station", "emergency"], "desc": "patrol police cruiser"},
    "cc0/car/sedan.glb": {"id": "sedan_car", "cat": "vehicle", "scale": 1.35, "yaw": 180, "tags": ["street", "driveway", "garage", "road", "parking"], "desc": "retro passenger sedan"},
    "cc0/car/suv.glb": {"id": "suv_car", "cat": "vehicle", "scale": 1.35, "yaw": 180, "tags": ["street", "camp", "road"], "desc": "station wagon SUV"},
    "cc0/car/taxi.glb": {"id": "taxi_cab", "cat": "vehicle", "scale": 1.35, "yaw": 180, "tags": ["city", "street", "station"], "desc": "yellow city taxi cab"},
    "cc0/retro_urban/truck-flat.glb": {"id": "pickup_truck", "cat": "vehicle", "scale": 2.4, "yaw": 0, "tags": ["road", "farm", "garage", "alley"], "desc": "flatbed utility truck"},
    "cc0/retro_urban/truck-green.glb": {"id": "utility_truck", "cat": "vehicle", "scale": 2.4, "yaw": 0, "tags": ["street", "industrial", "farm"], "desc": "box truck"},
    "cc0/retro_urban/truck-grey.glb": {"id": "cargo_truck", "cat": "vehicle", "scale": 2.4, "yaw": 0, "tags": ["industrial", "warehouse", "alley"], "desc": "grey cargo truck"},
    "cc0/train/railroad-rail-straight.glb": {"id": "rail_tracks", "cat": "vehicle", "scale": 1.6, "yaw": 0, "tags": ["train", "station", "subway"], "desc": "straight steel train rails"},
    "cc0/train/railroad-straight.glb": {"id": "railroad_track", "cat": "vehicle", "scale": 1.6, "yaw": 0, "tags": ["train", "station", "country"], "desc": "timber railroad track bed"},
    "cc0/train/train-carriage-box.glb": {"id": "boxcar", "cat": "vehicle", "scale": 1.9, "yaw": 0, "tags": ["train", "freight", "yard"], "desc": "wooden freight boxcar"},
    "cc0/train/train-electric-city-a.glb": {"id": "commuter_train", "cat": "vehicle", "scale": 1.9, "yaw": 180, "tags": ["train", "station", "city"], "desc": "passenger train coach"},
    "cc0/train/train-electric-subway-a.glb": {"id": "subway_car", "cat": "vehicle", "scale": 1.9, "yaw": 180, "tags": ["subway", "underground", "station", "train"], "desc": "metallic subway passenger car"},
    "cc0/train/train-locomotive-passenger-a.glb": {"id": "train_locomotive", "cat": "vehicle", "scale": 1.9, "yaw": 180, "tags": ["train", "station", "railroad"], "desc": "heavy train locomotive"},
    "cc0/train/train-tram-classic.glb": {"id": "streetcar_tram", "cat": "vehicle", "scale": 1.8, "yaw": 0, "tags": ["street", "city", "station"], "desc": "classic streetcar tram"},
    "cc0/watercraft/boat-fishing-small.glb": {"id": "fishing_boat", "cat": "vehicle", "scale": 1.0, "yaw": 0, "tags": ["harbor", "dock", "shore", "water"], "desc": "small cabin fishing boat"},
    "cc0/watercraft/boat-row-small.glb": {"id": "rowboat", "cat": "vehicle", "scale": 0.9, "yaw": 0, "tags": ["lake", "shore", "dock", "water"], "desc": "wooden rowboat"},
    "cc0/watercraft/boat-sail-a.glb": {"id": "sailboat", "cat": "vehicle", "scale": 0.9, "yaw": 0, "tags": ["shore", "harbor", "sea"], "desc": "masted wooden sailboat"},
    "cc0/watercraft/buoy.glb": {"id": "buoy", "cat": "vehicle", "scale": 1.0, "yaw": 0, "tags": ["shore", "harbor", "water"], "desc": "floating channel buoy"},
    "cc0/watercraft/cargo-container-a.glb": {"id": "shipping_container", "cat": "industrial", "scale": 1.85, "yaw": 0, "tags": ["dock", "yard", "warehouse"], "desc": "corrugated shipping container"},

    # --- CC0 Mini Arcade & Retro Urban ---
    "cc0/mini_arcade/air-hockey.glb": {"id": "air_hockey", "cat": "arcade", "scale": 1.7, "yaw": 0, "tags": ["arcade", "game_room", "basement"], "desc": "air hockey table"},
    "cc0/mini_arcade/arcade-machine.glb": {"id": "arcade_cabinet", "cat": "arcade", "scale": 2.35, "yaw": 180, "tags": ["arcade", "mall", "diner", "retro"], "light": {"color": "#74d8ff", "energy": 0.75, "range": 4.0, "pos": [0.0, 1.35, -0.45]}, "emissive": "preserve", "desc": "glowing CRT arcade cabinet"},
    "cc0/mini_arcade/cash-register.glb": {"id": "cash_register", "cat": "electronics", "anchor": "surface", "scale": 0.55, "yaw": 180, "tags": ["diner", "shop", "counter", "store"], "desc": "store cash register"},
    "cc0/mini_arcade/claw-machine.glb": {"id": "claw_machine", "cat": "arcade", "scale": 1.9, "yaw": 180, "tags": ["arcade", "mall", "lobby"], "light": {"color": "#ffc6e8", "energy": 0.75, "range": 4.0, "pos": [0.0, 1.2, -0.45]}, "emissive": "preserve", "desc": "glass prize claw machine"},
    "cc0/mini_arcade/pinball.glb": {"id": "pinball_machine", "cat": "arcade", "scale": 1.65, "yaw": 180, "tags": ["arcade", "bar", "basement", "retro"], "light": {"color": "#ffe080", "energy": 0.7, "range": 3.8, "pos": [0.0, 1.05, -0.45]}, "emissive": "preserve", "desc": "vintage pinball table"},
    "cc0/mini_arcade/ticket-machine.glb": {"id": "ticket_kiosk", "cat": "arcade", "scale": 1.85, "yaw": 180, "tags": ["station", "subway", "arcade", "lobby"], "desc": "ticket dispenser kiosk"},
    "cc0/retro_urban/detail-awning-wide.glb": {"id": "shop_awning", "cat": "door_structure", "anchor": "wall", "scale": 2.4, "yaw": 0, "tags": ["street", "diner", "shop"], "desc": "striped storefront awning"},
    "cc0/retro_urban/detail-barrier-strong-type-a.glb": {"id": "concrete_barrier", "cat": "industrial", "scale": 2.2, "yaw": 0, "tags": ["street", "road", "tunnel", "construction"], "desc": "road safety barrier"},
    "cc0/retro_urban/detail-barrier-type-a.glb": {"id": "saferoad_sign", "cat": "industrial", "scale": 2.2, "yaw": 0, "tags": ["street", "road", "alley"], "desc": "striped sawhorse barricade"},
    "cc0/retro_urban/detail-bench.glb": {"id": "park_bench", "cat": "seating", "scale": 2.2, "yaw": 0, "tags": ["park", "station", "street", "courtyard"], "desc": "slatted wooden park bench"},
    "cc0/retro_urban/detail-cables-type-a.glb": {"id": "overhead_wires", "cat": "door_structure", "anchor": "ceiling", "scale": 3.0, "yaw": 0, "tags": ["street", "alley", "station"], "desc": "hanging power cables"},
    "cc0/retro_urban/detail-dumpster-closed.glb": {"id": "dumpster_closed", "cat": "industrial", "scale": 2.1, "yaw": 180, "tags": ["alley", "street", "backlot"], "desc": "heavy metal alleyway dumpster"},
    "cc0/retro_urban/detail-dumpster-open.glb": {"id": "dumpster_open", "cat": "industrial", "scale": 2.1, "yaw": 180, "tags": ["alley", "street", "abandoned"], "desc": "open trash dumpster"},
    "cc0/retro_urban/detail-light-double.glb": {"id": "street_lamp_double", "cat": "lighting", "scale": 3.8, "yaw": 0, "tags": ["street", "park", "plaza", "station"], "light": {"color": "#ffd28c", "energy": 2.5, "range": 14.0, "pos": [0.0, 3.4, 0.0]}, "emissive": "preserve", "desc": "tall double-arm streetlamp"},
    "cc0/retro_urban/detail-light-single.glb": {"id": "street_lamp", "cat": "lighting", "scale": 3.8, "yaw": 0, "tags": ["street", "alley", "graveyard", "park"], "light": {"color": "#ffd28c", "energy": 2.3, "range": 13.0, "pos": [0.0, 3.4, -0.35]}, "emissive": "preserve", "desc": "tall iron streetlamp"},
    "cc0/retro_urban/detail-light-traffic.glb": {"id": "traffic_light", "cat": "lighting", "scale": 3.5, "yaw": 0, "tags": ["street", "intersection", "city"], "light": {"color": "#ff6b45", "energy": 1.3, "range": 8.0, "pos": [0.0, 3.2, -0.4]}, "emissive": "preserve", "desc": "urban traffic signal pole"},
    "cc0/retro_urban/tree-large.glb": {"id": "urban_tree", "cat": "nature", "scale": 2.9, "yaw": 0, "tags": ["park", "street", "yard", "garden"], "desc": "tall broad street tree"},
    "cc0/retro_urban/tree-park-large.glb": {"id": "park_tree", "cat": "nature", "scale": 2.9, "yaw": 0, "tags": ["park", "courtyard", "neighborhood"], "desc": "rounded park shade tree"},
    "cc0/retro_urban/tree-pine-large.glb": {"id": "urban_pine", "cat": "nature", "scale": 2.9, "yaw": 0, "tags": ["park", "woods", "graveyard"], "desc": "tall evergreen pine tree"},
    "cc0/retro_urban/tree-shrub.glb": {"id": "shrub", "cat": "nature", "scale": 2.2, "yaw": 0, "tags": ["park", "garden", "yard"], "desc": "low green bush shrub"},

    # --- CC0 Graveyard, Candles, & Gothic ---
    "cc0/graveyard/altar-stone.glb": {"id": "stone_altar", "cat": "graveyard", "scale": 1.65, "yaw": 0, "tags": ["church", "cathedral", "crypt", "ritual"], "surface": True, "desc": "carved stone altar"},
    "cc0/graveyard/altar-wood.glb": {"id": "wooden_altar", "cat": "graveyard", "scale": 1.65, "yaw": 0, "tags": ["church", "chapel"], "surface": True, "desc": "ornate wooden altar"},
    "cc0/graveyard/bench.glb": {"id": "wooden_pew", "cat": "seating", "scale": 1.85, "yaw": 180, "tags": ["church", "cathedral", "graveyard", "park"], "desc": "carved chapel pew bench"},
    "cc0/graveyard/bench-damaged.glb": {"id": "broken_pew", "cat": "seating", "scale": 1.85, "yaw": 180, "tags": ["ruins", "graveyard", "church"], "desc": "splintered old bench"},
    "cc0/graveyard/candle.glb": {"id": "candle", "cat": "lighting", "anchor": "surface", "scale": 1.15, "yaw": 0, "tags": ["church", "altar", "bedroom", "ritual"], "light": {"color": "#ff9e42", "energy": 0.9, "range": 5.5, "pos": [0.0, 0.24, 0.0]}, "emissive": "preserve", "desc": "dripping wax pillar candle"},
    "cc0/graveyard/candle-multiple.glb": {"id": "candle_cluster", "cat": "lighting", "anchor": "surface", "scale": 1.25, "yaw": 0, "tags": ["church", "altar", "graveyard", "seance"], "light": {"color": "#ffa448", "energy": 1.2, "range": 6.5, "pos": [0.0, 0.28, 0.0]}, "emissive": "preserve", "desc": "cluster of lit wax candles"},
    "cc0/graveyard/lantern-candle.glb": {"id": "candle_lantern", "cat": "lighting", "anchor": "surface", "scale": 1.1, "yaw": 0, "tags": ["graveyard", "porch", "cabin", "path"], "light": {"color": "#ffb054", "energy": 1.1, "range": 7.0, "pos": [0.0, 0.22, 0.0]}, "emissive": "preserve", "desc": "iron candle lantern"},
    "cc0/graveyard/lantern-glass.glb": {"id": "oil_lantern", "cat": "lighting", "anchor": "surface", "scale": 1.1, "yaw": 0, "tags": ["cabin", "camp", "dock", "mine"], "light": {"color": "#ffbc68", "energy": 1.15, "range": 7.5, "pos": [0.0, 0.22, 0.0]}, "emissive": "preserve", "desc": "warm glass storm lantern"},
    "cc0/graveyard/coffin-old.glb": {"id": "coffin", "cat": "graveyard", "scale": 2.2, "yaw": 0, "tags": ["graveyard", "crypt", "funeral"], "desc": "weathered wooden coffin"},
    "cc0/graveyard/column-large.glb": {"id": "stone_column", "cat": "graveyard", "scale": 2.3, "yaw": 0, "tags": ["cathedral", "graveyard", "ruins"], "desc": "fluted stone column"},
    "cc0/graveyard/cross-column.glb": {"id": "cross_monument", "cat": "graveyard", "scale": 1.8, "yaw": 0, "tags": ["graveyard", "church", "courtyard"], "desc": "tall stone cross monument"},
    "cc0/graveyard/cross.glb": {"id": "grave_cross", "cat": "graveyard", "scale": 1.6, "yaw": 0, "tags": ["graveyard", "hill", "memorial"], "desc": "weathered stone cross"},
    "cc0/graveyard/crypt-large.glb": {"id": "mausoleum", "cat": "graveyard", "scale": 2.1, "yaw": 180, "tags": ["graveyard", "cemetery"], "desc": "stone family mausoleum"},
    "cc0/graveyard/crypt.glb": {"id": "crypt", "cat": "graveyard", "scale": 2.0, "yaw": 0, "tags": ["graveyard", "church"], "desc": "low stone burial crypt"},
    "cc0/graveyard/debris.glb": {"id": "stone_rubble", "cat": "graveyard", "scale": 1.8, "yaw": 0, "tags": ["ruins", "graveyard", "alley"], "desc": "crumbled stone rubble pile"},
    "cc0/graveyard/gravestone-broken.glb": {"id": "gravestone_broken", "cat": "graveyard", "scale": 1.9, "yaw": 0, "tags": ["graveyard", "ruins"], "desc": "chipped broken headstone"},
    "cc0/graveyard/gravestone-cross.glb": {"id": "gravestone_cross", "cat": "graveyard", "scale": 1.7, "yaw": 0, "tags": ["graveyard", "cemetery"], "desc": "crucifix headstone"},
    "cc0/graveyard/gravestone-decorative.glb": {"id": "gravestone_ornate", "cat": "graveyard", "scale": 1.85, "yaw": 0, "tags": ["graveyard", "cemetery"], "desc": "carved gothic headstone"},
    "cc0/graveyard/gravestone-round.glb": {"id": "gravestone", "cat": "graveyard", "scale": 1.85, "yaw": 0, "tags": ["graveyard", "cemetery"], "desc": "rounded stone headstone"},
    "cc0/graveyard/iron-fence.glb": {"id": "iron_fence", "cat": "graveyard", "scale": 2.0, "yaw": 0, "tags": ["graveyard", "park", "mansion", "street"], "desc": "wrought-iron fence section"},
    "cc0/graveyard/stone-wall.glb": {"id": "low_stone_wall", "cat": "graveyard", "scale": 2.0, "yaw": 0, "tags": ["graveyard", "courtyard", "garden", "ruins"], "desc": "low stone boundary wall"},
    "cc0/graveyard/pine-crooked.glb": {"id": "dead_pine", "cat": "nature", "scale": 2.2, "yaw": 0, "tags": ["graveyard", "swamp", "forest", "horror"], "desc": "gnarled crooked pine tree"},
    "cc0/graveyard/pine.glb": {"id": "gothic_pine", "cat": "nature", "scale": 2.2, "yaw": 0, "tags": ["graveyard", "forest", "mountain"], "desc": "tall dark evergreen tree"},

    # --- CC0 Nature, Survival & Exterior PSX Landmarks ---
    "cc0/nature/tree_oak.glb": {"id": "oak_tree", "cat": "nature", "scale": 3.8, "yaw": 0, "tags": ["forest", "park", "orchard", "yard"], "desc": "full green oak tree"},
    "cc0/nature/tree_oak_dark.glb": {"id": "dark_oak", "cat": "nature", "scale": 3.8, "yaw": 0, "tags": ["forest", "night", "woods"], "desc": "deep green oak tree"},
    "cc0/nature/tree_oak_fall.glb": {"id": "autumn_tree", "cat": "nature", "scale": 3.8, "yaw": 0, "tags": ["orchard", "autumn", "park", "forest"], "desc": "warm autumn-leaf tree"},
    "cc0/nature/tree_palm.glb": {"id": "palm_tree", "cat": "nature", "scale": 3.5, "yaw": 0, "tags": ["beach", "shore", "tropical"], "desc": "curved coastal palm tree"},
    "cc0/nature/tree_palmDetailedTall.glb": {"id": "tall_palm", "cat": "nature", "scale": 3.6, "yaw": 0, "tags": ["beach", "shore", "island"], "desc": "tall detailed palm tree"},
    "cc0/nature/tree_pineDefaultA.glb": {"id": "pine_default", "cat": "nature", "scale": 3.6, "yaw": 0, "tags": ["forest", "mountain", "camp"], "desc": "conical forest pine tree"},
    "cc0/nature/cactus_tall.glb": {"id": "cactus", "cat": "nature", "scale": 2.4, "yaw": 0, "tags": ["desert", "road", "canyon"], "desc": "tall saguaro cactus"},
    "cc0/nature/campfire_stones.glb": {"id": "fire_ring", "cat": "nature", "scale": 1.75, "yaw": 0, "tags": ["camp", "forest", "shore"], "desc": "stone firepit ring"},
    "cc0/survival/campfire-pit.glb": {"id": "campfire", "cat": "lighting", "scale": 3.4, "yaw": 0, "tags": ["camp", "forest", "shore", "woods"], "light": {"color": "#ff8838", "energy": 2.4, "range": 12.0, "pos": [0.0, 0.45, 0.0]}, "emissive": "preserve", "desc": "smoldering wood campfire pit"},
    "cc0/survival/chest.glb": {"id": "wooden_chest", "cat": "bed_storage", "scale": 2.4, "yaw": 180, "tags": ["attic", "bedroom", "cabin", "shore"], "surface": True, "desc": "metal-bound storage chest"},
    "cc0/nature/canoe.glb": {"id": "canoe", "cat": "vehicle", "scale": 2.7, "yaw": 0, "tags": ["lake", "shore", "camp", "dock"], "desc": "wooden river canoe"},
    "cc0/nature/fence_planks.glb": {"id": "wood_fence", "cat": "nature", "scale": 2.0, "yaw": 0, "tags": ["farm", "orchard", "yard", "cabin"], "desc": "rustic plank fence"},
    "cc0/nature/rock_largeA.glb": {"id": "flat_boulder", "cat": "nature", "scale": 2.2, "yaw": 0, "tags": ["shore", "forest", "mountain"], "desc": "wide mossy boulder"},
    "cc0/m3_psx/pine_tree.glb": {"id": "pine_tree", "cat": "nature", "scale": 1.05, "yaw": 0, "tags": ["forest", "woods", "cabin", "road"], "desc": "gritty PSX pine tree"},
    "cc0/m3_psx/pine_tree_snow.glb": {"id": "snow_pine", "cat": "nature", "scale": 1.05, "yaw": 0, "tags": ["snow", "winter", "orchard", "mountain", "forest"], "desc": "snow-dusted evergreen pine"},
    "cc0/m3_psx/rock.glb": {"id": "boulder", "cat": "nature", "scale": 0.9, "yaw": 0, "tags": ["forest", "shore", "ruins", "desert"], "desc": "jagged dark rock boulder"},
    "cc0/m3_psx/rock_grassy.glb": {"id": "mossy_rock", "cat": "nature", "scale": 0.9, "yaw": 0, "tags": ["forest", "meadow", "graveyard"], "desc": "moss-covered boulder"},
    "cc0/m3_psx/small_rock.glb": {"id": "rock_small", "cat": "nature", "scale": 1.1, "yaw": 0, "tags": ["forest", "shore", "graveyard", "path"], "desc": "small weathered stone"},
    "cc0/m3_psx/forklift.glb": {"id": "forklift", "cat": "industrial", "scale": 0.9, "yaw": 0, "tags": ["warehouse", "dock", "factory"], "emissive": "strip", "desc": "industrial yellow forklift"},
    "cc0/m3_psx/uncomfortable_chair.glb": {"id": "wooden_armchair", "cat": "seating", "scale": 0.2, "yaw": 90, "tags": ["attic", "basement", "cabin", "study"], "desc": "aged wooden chair"},
    "cc0/m3_psx/casa_abandonada_2.glb": {"id": "abandoned_house", "cat": "door_structure", "scale": 0.85, "yaw": 0, "tags": ["rural", "forest", "neighborhood", "horror"], "desc": "abandoned two-story house"},
    "cc0/m3_psx/BrickBuilding.glb": {"id": "brick_building", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["city", "street", "alley"], "desc": "brick city apartment facade"},
    "cc0/m3_psx/IndustrialBuilding.glb": {"id": "industrial_building", "cat": "door_structure", "scale": 1.0, "yaw": 0, "tags": ["street", "alley", "warehouse", "station"], "desc": "industrial warehouse facade"},
}

SKIP_PATHS = {
    "psx_mega/tv_mp_1_1.glb",
    "psx_mega/book_mp_2.glb",
}


def inspect_glb_flags(abs_path: Path) -> tuple[str, bool]:
    """Return (alpha_mode, has_emissive) from GLB JSON chunk."""
    with abs_path.open("rb") as f:
        header = f.read(20)
        clen, _ = struct.unpack("<2I", header[12:20])
        g = json.loads(f.read(clen))
    alphas = set()
    has_emissive = False
    for m in g.get("materials", []):
        am = m.get("alphaMode", "OPAQUE")
        name = (m.get("name") or "").lower()
        alphas.add((am, name))
        ef = m.get("emissiveFactor")
        if ef and any(x > 0.01 for x in ef):
            has_emissive = True
    alpha_mode = "opaque"
    if any(am != "OPAQUE" for am, _ in alphas):
        # True semi-transparent glass vs foliage/carpet/cobweb cutout
        if all("glass" in name for am, name in alphas if am != "OPAQUE"):
            alpha_mode = "blend_glass"
        else:
            alpha_mode = "cutout"
    return alpha_mode, has_emissive


def rotate_extents_y(min_v: list[float], max_v: list[float], yaw_deg: int) -> tuple[list[float], list[float]]:
    rad = math.radians(yaw_deg)
    c, s = math.cos(rad), math.sin(rad)
    xs = []
    ys = [min_v[1], max_v[1]]
    zs = []
    for x in (min_v[0], max_v[0]):
        for z in (min_v[2], max_v[2]):
            # Godot rotation_y(+theta): x' = x*cos + z*sin, z' = -x*sin + z*cos
            xs.append(x * c + z * s)
            zs.append(-x * s + z * c)
    return [min(xs), min(ys), min(zs)], [max(xs), max(ys), max(zs)]


def build_entry(raw: dict) -> dict | None:
    res_path: str = raw["path"]
    rel = res_path.replace("res://assets/models/", "")
    if rel in SKIP_PATHS:
        return None
    if rel not in OVERRIDES:
        raise KeyError(f"Missing catalog override for {rel}")
    ov = OVERRIDES[rel]
    sc = float(ov.get("scale", 1.0))
    yaw = int(ov.get("yaw", 0))
    anchor = ov.get("anchor", "floor")

    rmin, rmax = rotate_extents_y(raw["min"], raw["max"], yaw)
    smin = [v * sc for v in rmin]
    smax = [v * sc for v in rmax]
    span_x = smax[0] - smin[0]
    span_y = smax[1] - smin[1]
    span_z = smax[2] - smin[2]

    # Center XZ cleanly in rotated space.
    ox = -0.5 * (smin[0] + smax[0])
    oz = -0.5 * (smin[2] + smax[2])

    # Vertical alignment depends on anchor mode:
    if anchor == "ceiling":
        # Hang down from ceiling (local y = 0 flush with fixture top)
        oy = -smax[1]
    elif anchor == "wall":
        # Vertically centered for wall placement (~1.65m up wall), flush back against local z=0
        oy = -0.5 * (smin[1] + smax[1])
        # Back of wall object sits at max_z (since front points toward -Z). Shift so back = +0.02
        oz = -smax[2] + 0.02
    else:
        # Floor / surface: rest bottom on y = 0
        embed = 0.03 if (ov["cat"] == "nature" and rel.startswith(("cc0/m3_psx/", "cc0/graveyard/pine"))) else 0.0
        oy = -smin[1] - embed

    footprint = max(0.08, min(6.0, round(max(span_x, span_z) * 0.5, 3)))
    height = max(0.02, round(span_y, 3))

    surface_top = -1.0
    if ov.get("surface", False):
        if "surface_override_ratio" in ov:
            surface_top = round(height * float(ov["surface_override_ratio"]), 3)
        else:
            ft = float(raw.get("flat_top_y", raw["size"][1])) * sc
            # Clamp to plausible upper resting surface (>= 55% height, <= height)
            if ft < height * 0.55:
                ft = height
            surface_top = round(min(height, ft), 3)

    abs_glb = REPO_ROOT / "assets" / "models" / rel
    alpha_mode, glb_emissive = inspect_glb_flags(abs_glb)
    emissive_mode = ov.get("emissive", "preserve" if glb_emissive and "light" in ov else "none")

    entry = {
        "id": ov["id"],
        "path": res_path,
        "category": ov["cat"],
        "anchor": anchor,
        "desc": ov["desc"],
        "tags": ov["tags"],
        "scale": round(sc, 3),
        "yaw_deg": yaw,
        "offset": [round(ox, 3), round(oy, 3), round(oz, 3)],
        "size": [round(span_x, 3), round(span_y, 3), round(span_z, 3)],
        "footprint": footprint,
        "height": height,
        "surface_top": surface_top,
        "alpha_mode": alpha_mode,
        "emissive": emissive_mode,
        "textured": int(raw.get("tex_mats", 0)) > 0,
    }
    if "light" in ov:
        entry["light"] = ov["light"]
    return entry


def main() -> None:
    raw_list = json.loads(RAW_METRICS_PATH.read_text())
    entries = []
    seen_ids = set()
    for raw in sorted(raw_list, key=lambda x: x["path"]):
        entry = build_entry(raw)
        if entry is None:
            continue
        assert entry["id"] not in seen_ids, f"Duplicate id: {entry['id']}"
        seen_ids.add(entry["id"])
        entries.append(entry)

    out = {
        "version": 1,
        "count": len(entries),
        "assets": entries,
    }
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    OUT_PATH.write_text(json.dumps(out, indent=2) + "\n")
    print(f"Wrote {len(entries)} assets -> {OUT_PATH}")
    cats: dict[str, int] = {}
    for e in entries:
        cats[e["category"]] = cats.get(e["category"], 0) + 1
    print("Categories:", dict(sorted(cats.items())))


if __name__ == "__main__":
    main()
