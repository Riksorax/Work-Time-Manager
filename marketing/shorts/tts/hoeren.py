"""Liest den Ton als Text zurück (Whisper „small“, CPU, damit die Grafikkarte frei bleibt).
Aufruf (macht pruefen.mjs): python hoeren.py a.wav b.wav …  Ausgabe: je Datei eine JSON-Zeile.
Erwartet WAV mit 16 kHz mono; so wird PyAV zum Dekodieren nicht gebraucht.
"""
import json
import sys
import wave

import numpy as np
from faster_whisper import WhisperModel

sys.stdout.reconfigure(encoding="utf-8")
modell = WhisperModel("small", device="cpu", compute_type="int8")
for datei in sys.argv[1:]:
    with wave.open(datei) as w:
        ton = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768
    abschnitte, _ = modell.transcribe(ton, language="de")
    print(json.dumps({"datei": datei, "text": " ".join(s.text.strip() for s in abschnitte)}, ensure_ascii=False), flush=True)
