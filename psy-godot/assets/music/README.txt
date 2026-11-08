Title screen music (MainMenu)
=============================

Drop your track into this folder (psy-godot/assets/music/) or into psy-godot/:

  opening.ogg
  opening.mp3
  opening.wav
  opening.mp4   (or .m4a, .aac, .flac, .webm, .mov, .opus)

Any single audio/video file placed in this folder will also be picked up even
if it is not named "opening".

If you drop in opening.mp4 (or another video/container format) and ffmpeg is
installed, the title screen automatically extracts the audio to
assets/music/opening.ogg on first launch so Godot can play and export it.

To convert manually with ffmpeg:

  ffmpeg -i opening.mp4 -vn -c:a libvorbis -q:a 6 assets/music/opening.ogg

Or drag any imported AudioStream onto the "Music" property of the MainMenu root
node in scenes/main_menu.tscn.
