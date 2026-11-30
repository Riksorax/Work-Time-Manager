"""Hörtest mit Qwen3-TTS VoiceDesign für die Werbestimme der Kurzvideos (#575).

Erzeugt deutsche Hörproben mit dem Apache-2.0-Modell
`Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign` (siehe `LIZENZEN.md`).

Aufruf (aus `marketing/shorts/`):

    tts/.venv-qwen/bin/python tts/hoertest_qwen.py

Schreibt die WAV-Dateien nach `out/hoertest/` und gibt je Probe Dateiname,
Tonlänge in Sekunden und Rechenzeit aus. Mit `SHORTS_GERAET=cpu|cuda` lässt
sich das Rechengerät erzwingen.
"""

from __future__ import annotations

import argparse
import os
import time
import wave
from pathlib import Path

from sprechtext import sprechtext

HIER = Path(__file__).parent
AUS = HIER.parent / "out" / "hoertest"
MODELL_ID = "Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign"
SEED = 22

TEXTE: dict[str, list[str]] = {
    "A": [
        "Du bist um 8:07 Uhr gekommen, hattest 45 Minuten Pause. Wann darfst du heute gehen?",
        "Schluss mit Rechnen im Kopf. Die App weiß es schon: 16:52 Uhr.",
        "Work Time Manager. Jetzt kostenlos bei Google Play.",
    ],
    "K": [
        "8:07 Uhr da, 45 Minuten Pause. Wann ist Feierabend?",
        "Die App weiß es schon: 16:52 Uhr.",
        "Work Time Manager. Kostenlos bei Google Play.",
    ],
}

# Qwen3-TTS VoiceDesign reagiert auf Tempo- und Stilvorgaben im `instruct`-Feld
# auf Englisch deutlich zuverlässiger als auf Deutsch (mit deutschen Prompts fiel
# Text K trotz „zügig“ / „schnelles Tempo“ auf 13,5–18,4 s mit Atemgeräuschen ab).
# Die Sprachausgabe selbst bleibt über `language="German"` akzentfreies Deutsch.
STIMMEN: dict[str, str] = {
    "werbesprecher": (
        "Energetic, fast-talking male German commercial voiceover actor in his early thirties, medium pitch, "
        "clear and present studio voice. Brisk, upbeat and persuasive like a modern app ad: "
        "curious and approachable opening, excited and punchy answer with emphasis, "
        "friendly clear call to action at the end. Accent-free standard German, fast speaking rate, "
        "punchy short-form video pacing, lively intonation, clean studio recording."
    ),
    "youtuber": (
        "Male German speaker, late twenties, medium pitch, friendly and approachable like a tech YouTuber "
        "sharing a genuine insider tip: enthusiastic, smiling in his voice, not over the top, "
        "talking directly to the viewer. Speaks briskly at a fast, upbeat pace. "
        "Accent-free standard German, fast speaking rate, lively intonation, tight pacing, clean studio recording."
    ),
}


def laenge(datei: Path) -> float:
    with wave.open(str(datei)) as w:
        return w.getnframes() / w.getframerate()


def waehle_geraet() -> str:
    import torch

    vorgabe = os.environ.get("SHORTS_GERAET", "").strip().lower()
    if vorgabe in ("cpu", "cuda"):
        return vorgabe
    return "cuda" if torch.cuda.is_available() else "cpu"


def main() -> None:
    parser = argparse.ArgumentParser(description="Qwen3-TTS VoiceDesign Hörproben erzeugen")
    parser.add_argument(
        "--stimme",
        action="append",
        choices=list(STIMMEN),
        help="Nur bestimmte Stimmen erzeugen (Standard: alle)",
    )
    parser.add_argument(
        "--text",
        action="append",
        choices=list(TEXTE),
        help="Nur bestimmte Texte erzeugen (Standard: alle)",
    )
    args = parser.parse_args()

    import soundfile
    import torch
    from qwen_tts import Qwen3TTSModel

    stimmen_auswahl = args.stimme or list(STIMMEN)
    texte_auswahl = args.text or list(TEXTE)

    geraet = waehle_geraet()
    if geraet == "cuda":
        gpu_name = torch.cuda.get_device_name(0)
        print(f"Qwen3-TTS rechnet auf: cuda:0 ({gpu_name}, float16)", flush=True)
    else:
        print("Qwen3-TTS rechnet auf: cpu (float32)", flush=True)

    lade_start = time.monotonic()
    modell = Qwen3TTSModel.from_pretrained(
        MODELL_ID,
        device_map="cuda:0" if geraet == "cuda" else "cpu",
        dtype=torch.float16 if geraet == "cuda" else torch.float32,
    )
    print(f"Modell geladen in {time.monotonic() - lade_start:.1f} s", flush=True)

    AUS.mkdir(parents=True, exist_ok=True)
    sprechtexte = {schluessel: sprechtext(" ".join(TEXTE[schluessel])) for schluessel in texte_auswahl}
    for schluessel, text in sprechtexte.items():
        print(f"Sprechtext {schluessel}: {text}", flush=True)

    for stimme_name in stimmen_auswahl:
        beschreibung = STIMMEN[stimme_name]
        for text_name in texte_auswahl:
            ziel = AUS / f"qwen-{stimme_name}-{text_name}.wav"
            torch.manual_seed(SEED)
            beginn = time.monotonic()
            wavs, sr = modell.generate_voice_design(
                text=sprechtexte[text_name],
                instruct=beschreibung,
                language="German",
            )
            if geraet == "cuda":
                torch.cuda.synchronize()
            rechenzeit = time.monotonic() - beginn
            soundfile.write(str(ziel), wavs[0], sr, subtype="PCM_16")
            dauer = laenge(ziel)
            print(f"{ziel.name}: {dauer:.2f} s Ton, {rechenzeit:.1f} s Rechenzeit", flush=True)
            if geraet == "cuda":
                torch.cuda.empty_cache()


if __name__ == "__main__":
    main()
