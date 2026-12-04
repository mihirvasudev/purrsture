#!/bin/zsh
# One-time: designs Purrsture's voice with ElevenLabs, renders every line in lines.json, then levels them
# to a gentle -18 LUFS and writes Resources/voice/*.m4a (+ lines.json for the subtitles).
# Only the line text is sent. The app itself plays the bundled files offline.
set -euo pipefail
cd "${0:A:h}"
OUT=raw
FINAL=../../Resources/voice
mkdir -p $OUT $FINAL previews
# Uses your own ElevenLabs account (ELEVENLABS_API_KEY or `elevenlabs auth login`).
if [[ ! -s voice_id.txt ]]; then
  elevenlabs text-to-voice design --format json --model-id eleven_ttv_v3 \
    --voice-description "A small, cute, playful cartoon cat character. Bright, warm, slightly raspy young voice with a cheeky, sassy, affectionate tone, quick comic timing, a little purr in the voice, clear English with a neutral accent. Close-mic studio quality." \
    --text "Psst. Hey, you. Yes, you. You're slouching again. Sit up nice and tall for me, and I'll purr. Deal? Good. Now shoulders back, chin level, and let's keep that lovely spine happy all afternoon." \
    > design.json
  python3 - <<'PY'
import json,base64
d=json.load(open('design.json'))
for i,p in enumerate(d['previews']):
    open(f'previews/preview{i}.mp3','wb').write(base64.b64decode(p['audio_base_64']))
open('preview_ids.txt','w').write('\n'.join(p['generated_voice_id'] for p in d['previews']))
PY
  GEN=$(head -1 preview_ids.txt)
  elevenlabs text-to-voice create --format json --voice-name "Purrsture cat" \
    --voice-description "Cute sassy cartoon cat for the Purrsture posture app" --generated-voice-id "$GEN" > created.json
  python3 -c "import json;print(json.load(open('created.json'))['voice_id'])" > voice_id.txt
fi
VOICE=$(cat voice_id.txt)
python3 -c "
import json
d=json.load(open('lines.json'))
for k,v in d.items():
    for i,t in enumerate(v): print(f'{k}_{i}\t{t}')
" | while IFS=$'\t' read -r name text; do
  [[ -s $OUT/$name.mp3 ]] && continue
  elevenlabs say "$text" --voice "$VOICE" --model eleven_v4 --output $OUT/$name.mp3 >/dev/null
  echo "made $name"
done
for f in $OUT/*.mp3; do
  n=${f:t:r}
  [[ -s $FINAL/$n.m4a ]] && continue
  ffmpeg -v error -y -i $f -af "silenceremove=start_periods=1:start_threshold=-50dB,loudnorm=I=-18:TP=-2:LRA=11" -ar 44100 -c:a aac -b:a 96k $FINAL/$n.m4a
done
cp lines.json $FINAL/lines.json
echo "voice ok: $(ls $FINAL/*.m4a | wc -l | tr -d ' ') files"
