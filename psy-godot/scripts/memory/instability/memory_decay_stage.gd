class_name MemoryDecayStage
extends Resource
## One named stage of a memory's deterioration. Stages are keyframes on the
## instability level: at `start_level` every channel listed here has reached
## its value, and channels ease (smoothstep) toward the next stage's values.
## Channels not listed keep the previous stage's value.
##
## Channels (0..1):
##   blur           surfaces lose clarity (memory_surface.gdshader, post)
##   translucency   objects fade toward transparency (ObjectFadeEffect)
##   deform         architecture bends and sags (memory_surface.gdshader)
##   detail_loss    small details vanish, out of view (ObjectFadeEffect)
##   relocate       familiar objects turn up elsewhere (MemoryShiftEffect)
##   audio_fragment the memory's sound tears and echoes (SoundscapeEffect)
##   persistence    afterimages and trails (AfterimageFx)
##   merge          the Victorian room re-forms inside the memory (RoomMergeEffect)
##   merge_light    the memory's light becomes the room's light
##   merge_audio    the room's sounds come through, then take over

@export var id: String = ""
@export var display_name: String = ""
@export_range(0.0, 1.0) var start_level: float = 0.0
@export var channels: Dictionary = {}


static func make(p_id: String, p_name: String, p_start: float, p_channels: Dictionary) -> MemoryDecayStage:
	var s := MemoryDecayStage.new()
	s.id = p_id
	s.display_name = p_name
	s.start_level = p_start
	s.channels = p_channels
	return s
