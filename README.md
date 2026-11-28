# psy

psy is a first-person psychological horror game about perception and memory, built in Godot. You wake in a Victorian bedroom. Wind your watch and each blink takes you between the bedroom and a stormy prairie, where a figure draws closer. Voices react to your actions and speak to each other; eventually, the Operator calls and asks you to describe a place. That place becomes a memory you can enter through a painting.

The world changes as you play: memories decay, the bedroom begins to merge with them, and traces of earlier nights return in later runs. In the Perception Studio, you can describe what you saw or felt and turn it into visual effects for someone else to see. The Imagined City turns past memories into districts that change as you watch or neglect them. These interactions answer the prompt by turning imagined places and experiences into spaces people can explore.

## Run the game

1. Install [Godot 4.7](https://godotengine.org/download) (standard edition).
2. Clone the repository with `git clone https://github.com/Solus-QE/psy.git` and import `psy-godot/project.godot` in Godot.
3. Press **F5**.

The game works offline without API keys: memories use an offline generator, and voices use scripted lines, placeholder audio, and subtitles. Optional services add AI-generated memories, dialogue, and speech.

Move with **WASD**, look with the mouse, and interact with **E**. Press **Q** to raise the watch, then **E** to wind it; left click to blink. Answer the phone and describe a place, then enter the painting. After the first memory, press **G** for the Studio; hold **Tab** to compare a perception with the normal room. Use **Esc** for audio and visual comfort settings.

## Optional AI setup

Install Python 3.10 or newer. From `psy/psy-godot`, copy `tools/memory_proxy/.env.example` to `tools/memory_proxy/.env` and add an [OpenRouter API key](https://openrouter.ai/keys) as `OPENROUTER_API_KEY`. Start the memory proxy:

```sh
python3 tools/memory_proxy/memory_proxy.py
```

In a second terminal, start the voice director:

```sh
python3 tools/voice_director/voice_director.py
```

For spoken voices, copy `tools/voice_director/.env.example` to `tools/voice_director/.env`, set `VOICE_TTS_PROVIDER=gemini` and add a [Gemini API key](https://aistudio.google.com/). Install the Gemini SDK in a virtual environment and run the director with that environment's Python:

```sh
python3 -m venv tools/voice_director/.venv
tools/voice_director/.venv/bin/pip install -r tools/voice_director/requirements-tts.txt
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py
```

On Windows, use `py -3` for Python and `tools\voice_director\.venv\Scripts\pip.exe` and `python.exe` for the virtual environment. Keep `.env` files private. The [setup guide](psy-godot/docs/SETUP_GUIDE.md) covers Windows and macOS commands, AgentRelay, other voice providers, configuration, and troubleshooting.

## Optional: call your phone

The Operator can call your own phone using a spare phone paired to the computer. You need a spare phone with a cellular line that can make calls from its normal Phone app, a Linux computer with Bluetooth, PipeWire 1.4 or newer, `busctl`, `pw-play`, `pw-record`, and `pw-dump`, and Gemini TTS configured above. Save the spare phone's number as a contact on the phone you will answer.

On the spare phone, open Bluetooth settings. On the computer, run `bluetoothctl`, then enter:

```text
agent on
default-agent
discoverable on
scan on
```

When the spare phone appears, use its displayed address:

```text
scan off
pair XX:XX:XX:XX:XX:XX
trust XX:XX:XX:XX:XX:XX
connect XX:XX:XX:XX:XX:XX
exit
```

Confirm pairing on the phone and allow call audio sharing. From `psy-godot`, check the connection and start the director (with the memory proxy running in another terminal):

```sh
python3 tools/voice_director/phone_bluetooth.py --check
tools/voice_director/.venv/bin/python tools/voice_director/voice_director.py --phone bluetooth
```

When the in-game phone rings, answer with **E**, enter your number, and confirm the call. Describe a place after the Operator speaks. To try the flow without a phone, start the director with `--phone sim` instead. See the [phone guide](psy-godot/docs/PHONE_SYSTEM.md) for dependencies, settings, and troubleshooting.

## Team

Alexander Jameson - Created a large part of the memory system, city system, and the main room.

Guru Anish Agneeswaran - Developed Git & GitHub workflow, worked on storyline, helped develop and fix memory system, created the plains.

## Demo

Demo video: https://www.youtube.com/watch?v=HY9-voPocy8
