"""Sprecherstimme für ein Video erzeugen (#575, Schritt S1).

Aufruf (aus `marketing/shorts/`, in der Umgebung mit `requirements-piper.txt`):

    python tts/synth.py videos/de/<id>.yaml [--engine piper] [--stimme de_DE-thorsten-high]

Schreibt je Satz eine WAV-Datei nach `out/<id>/stimme/<nr>.wav` und dazu
`dauer.json` mit der Länge jedes Satzes; daraus entsteht die Zeitsteuerung
des Videos. Die Sätze werden über alle Szenen durchnummeriert (01, 02, …).

Liegt unter `videos/de/<id>/stimme/<nr>.wav` schon eine Datei (selbst
eingesprochen oder von einem anderen Dienst), wird sie genommen statt
synthetisiert. Engine und Stimme stehen in `einstellungen.yaml` (`stimme:`).
Die Stimme bekommt den Sprechtext aus `sprechtext.py`, in `dauer.json` steht
zusätzlich der Originaltext.

Stille am Anfang und Ende jeder Datei wird bis auf `ton_rest` Sekunden
(`einstellungen.yaml`) abgeschnitten; `dauer.json` trägt die gekürzte Länge.
"""

from __future__ import annotations

import argparse
import array
import json
import os
import shutil
import subprocess
import sys
import time
import wave
from pathlib import Path
from typing import Callable

import yaml

from sprechtext import sprechtext

HIER = Path(__file__).parent
WURZEL = HIER.parent
STIMMEN = HIER / "stimmen"

# Eine Engine vertont eine Liste (Sprechtext, Zieldatei) mit der gewählten Stimme.
Engine = Callable[[list[tuple[str, Path]], dict], None]


def saetze(beschreibung: dict) -> list[str]:
    """Alle Sätze in Sprechreihenfolge (wie `saetzeMitNummer` in lib/schema.mjs)."""
    ergebnis = []
    for szene in beschreibung.get("szenen") or []:
        for satz in szene.get("saetze") or []:
            if not isinstance(satz, str) or not satz.strip():
                raise ValueError(f"Leerer Satz in Szene „{szene.get('art')}“")
            ergebnis.append(satz.strip())
    return ergebnis


def laenge(datei: Path) -> float:
    try:
        with wave.open(str(datei)) as w:
            return w.getnframes() / w.getframerate()
    except (wave.Error, EOFError) as fehler:
        raise ValueError(f"{datei}: keine lesbare WAV-Datei (PCM erwartet): {fehler}") from fehler


def kuerze(datei: Path, rest: float, schwelle_db: float = -42.0) -> bool:
    """Schneidet Stille am Anfang und Ende ab, bis auf `rest` Sekunden.

    Als Stille gilt alles unter `schwelle_db` relativ zum lautesten Wert der
    Datei. Nur 16-Bit-PCM; andere Formate und Dateien ohne Ton bleiben, wie sie
    sind. Ein zweiter Lauf ändert nichts mehr. Gibt zurück, ob gekürzt wurde.
    """
    with wave.open(str(datei)) as w:
        parameter = w.getparams()
        roh = w.readframes(w.getnframes())
    if parameter.sampwidth != 2:
        return False
    werte = array.array("h")
    werte.frombytes(roh)
    if sys.byteorder == "big":
        werte.byteswap()
    kanaele = parameter.nchannels
    spitze = max((abs(wert) for wert in werte), default=0)
    if spitze == 0:
        return False
    schwelle = spitze * 10 ** (schwelle_db / 20)
    laut = [i for i, wert in enumerate(werte) if abs(wert) > schwelle]
    puffer = int(rest * parameter.framerate)
    anfang = max(0, laut[0] // kanaele - puffer)
    ende = min(len(werte) // kanaele, laut[-1] // kanaele + 1 + puffer)
    if anfang == 0 and ende == len(werte) // kanaele:
        return False
    teil = werte[anfang * kanaele : ende * kanaele]
    if sys.byteorder == "big":
        teil.byteswap()
    with wave.open(str(datei), "wb") as w:
        w.setparams(parameter)
        w.writeframes(teil.tobytes())
    return True


def piper(auftraege: list[tuple[str, Path]], stimme: dict) -> None:
    modell = STIMMEN / f"{stimme['stimme']}.onnx"
    if not modell.exists():
        raise FileNotFoundError(
            f"Stimmmodell {modell} fehlt. `python hoertest.py piper` lädt die Piper-Stimmen."
        )
    for text, ziel in auftraege:
        befehl = [sys.executable, "-m", "piper", "-m", str(modell), "-f", str(ziel)]
        if stimme.get("sprecher") is not None:
            befehl += ["-s", str(stimme["sprecher"])]
        subprocess.run(befehl, input=text, text=True, check=True)


def chatterbox(auftraege: list[tuple[str, Path]], stimme: dict) -> None:
    import torchaudio
    from chatterbox.mtl_tts import ChatterboxMultilingualTTS

    modell = ChatterboxMultilingualTTS.from_pretrained(device="cpu")
    vorlage = stimme.get("stimme") or None
    for text, ziel in auftraege:
        ton = modell.generate(text, language_id="de", audio_prompt_path=vorlage)
        # 16 Bit PCM, damit `wave` die Länge lesen kann.
        torchaudio.save(str(ziel), ton, modell.sr, encoding="PCM_S", bits_per_sample=16)


def omnivoice(auftraege: list[tuple[str, Path]], stimme: dict) -> None:
    """OmniVoice mit fester Stimmvorlage.

    `stimme` ist der Name einer Vorlage unter `tts/referenz/`: `<name>.wav`
    und `<name>.txt` (der darin gesprochene Text). Jeder Satz wird als Klon
    dieser Vorlage erzeugt, damit die Stimme über alle Sätze und Videos gleich
    bleibt; ein Stimmentwurf per Beschreibung fiele bei jedem Satz anders aus.
    """
    import soundfile
    import torch
    from omnivoice import OmniVoice

    name = stimme.get("stimme")
    wav, txt = HIER / "referenz" / f"{name}.wav", HIER / "referenz" / f"{name}.txt"
    if not name or not wav.exists() or not txt.exists():
        raise FileNotFoundError(f"Stimmvorlage fehlt: {wav} und {txt} werden gebraucht")
    # Gerät: SHORTS_GERAET=cpu|cuda erzwingt eines; sonst die Grafikkarte, wenn PyTorch eine findet
    # (dafür muss PyTorch mit CUDA installiert sein), andernfalls die CPU. Auf der CPU dauert ein
    # Satz je nach Rechner eine bis über zehn Minuten.
    geraet = os.environ.get("SHORTS_GERAET", "").strip().lower()
    if geraet not in ("cpu", "cuda"):
        geraet = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"OmniVoice rechnet auf: {geraet}", flush=True)
    modell = OmniVoice.from_pretrained(
        "k2-fsa/OmniVoice",
        device_map="cuda:0" if geraet == "cuda" else "cpu",
        dtype=torch.float16 if geraet == "cuda" else torch.float32,
    )
    vorlage = modell.create_voice_clone_prompt(
        ref_audio=str(wav), ref_text=txt.read_text(encoding="utf-8").strip()
    )
    for nr, (text, ziel) in enumerate(auftraege):
        torch.manual_seed(nr)  # gleicher Text, gleiche Vorlage -> gleiches Ergebnis
        beginn = time.monotonic()
        ton = modell.generate(text=text, language="German", voice_clone_prompt=vorlage)
        soundfile.write(str(ziel), ton[0], 24000, subtype="PCM_16")
        print(f"Satz {nr + 1} von {len(auftraege)} vertont ({time.monotonic() - beginn:.0f} s): {ziel.name}", flush=True)


def qwen(auftraege: list[tuple[str, Path]], stimme: dict) -> None:
    """Qwen3-TTS (Apache-2.0) mit fester Stimmvorlage.

    `stimme` ist der Name einer Vorlage unter `tts/referenz/`: `<name>.wav` und `<name>.txt` (der darin
    gesprochene Text, ausgeschrieben wie der Sprechtext). Jeder Satz entsteht als Klon dieser Vorlage
    mit dem Base-Modell, damit die Stimme über alle Sätze und Videos gleich bleibt. Die Vorlage selbst
    stammt aus einem Stimmentwurf (VoiceDesign) und ist im Repo abgelegt.
    """
    import soundfile
    import torch
    from qwen_tts import Qwen3TTSModel

    name = stimme.get("stimme")
    wav, txt = HIER / "referenz" / f"{name}.wav", HIER / "referenz" / f"{name}.txt"
    if not name or not wav.exists() or not txt.exists():
        raise FileNotFoundError(f"Stimmvorlage fehlt: {wav} und {txt} werden gebraucht")
    geraet = os.environ.get("SHORTS_GERAET", "").strip().lower()
    if geraet not in ("cpu", "cuda"):
        geraet = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"Qwen3-TTS rechnet auf: {geraet}", flush=True)
    modell = Qwen3TTSModel.from_pretrained(
        "Qwen/Qwen3-TTS-12Hz-1.7B-Base",
        device_map="cuda:0" if geraet == "cuda" else "cpu",
        dtype=torch.float16 if geraet == "cuda" else torch.float32,
    )
    vorlage = modell.create_voice_clone_prompt(
        ref_audio=str(wav), ref_text=txt.read_text(encoding="utf-8").strip()
    )
    for nr, (text, ziel) in enumerate(auftraege):
        torch.manual_seed(nr)
        beginn = time.monotonic()
        wavs, sr = modell.generate_voice_clone(text=text, language="German", voice_clone_prompt=vorlage)
        soundfile.write(str(ziel), wavs[0], sr, subtype="PCM_16")
        print(f"Satz {nr + 1} von {len(auftraege)} vertont ({time.monotonic() - beginn:.0f} s): {ziel.name}", flush=True)


ENGINES: dict[str, Engine] = {"piper": piper, "chatterbox": chatterbox, "omnivoice": omnivoice, "qwen": qwen}


def vertone(
    beschreibung: dict,
    vorlagen: Path,
    aus: Path,
    stimme: dict,
    engines: dict[str, Engine] | None = None,
    regeln: list[dict] | None = None,
    rest: float = 0.0,
) -> dict:
    """Schreibt die WAV-Dateien und `dauer.json` nach `aus`, gibt den Inhalt zurück.

    `rest` größer 0 kürzt die Stille am Anfang und Ende jeder Datei auf diese Länge.
    """
    engines = ENGINES if engines is None else engines
    if stimme.get("engine") not in engines:
        raise ValueError(f"Unbekannte Engine „{stimme.get('engine')}“ (erlaubt: {', '.join(engines)})")
    aus.mkdir(parents=True, exist_ok=True)
    kennung = {k: stimme.get(k) for k in ("engine", "stimme", "sprecher")}
    try:
        alt = json.loads((aus / "dauer.json").read_text(encoding="utf-8"))
        vorher = {e["nr"]: e for e in alt["saetze"]} if alt.get("stimme") == kennung else {}
    except (OSError, ValueError, KeyError):
        vorher = {}

    eintraege, auftraege = [], []
    for i, text in enumerate(saetze(beschreibung), start=1):
        nr = f"{i:02d}"
        ziel = aus / f"{nr}.wav"
        eintrag = {"nr": nr, "datei": ziel.name, "text": text, "sprechtext": sprechtext(text, regeln)}
        vorlage = vorlagen / f"{nr}.wav"
        if vorlage.exists():
            laenge(vorlage)  # unlesbare Vorlage früh und mit Pfad melden
            shutil.copyfile(vorlage, ziel)
            eintrag["quelle"] = "vorlage"
        else:
            eintrag["quelle"] = "synthese"
            alter = vorher.get(nr, {})
            unveraendert = alter.get("quelle") == "synthese" and alter.get("sprechtext") == eintrag["sprechtext"]
            if not (unveraendert and ziel.exists()):
                auftraege.append((eintrag["sprechtext"], ziel))
        eintraege.append(eintrag)

    if auftraege:
        engines[stimme["engine"]](auftraege, stimme)
    for eintrag in eintraege:
        ziel = aus / eintrag["datei"]
        if not ziel.exists():
            raise FileNotFoundError(f"Satz {eintrag['nr']}: die Engine hat {ziel} nicht geschrieben")
        if rest > 0:
            kuerze(ziel, rest)
        eintrag["sekunden"] = round(laenge(ziel), 3)
    # Reste eines früheren, längeren Sprechtexts entfernen.
    gueltig = {e["datei"] for e in eintraege}
    for rest in aus.glob("*.wav"):
        if rest.name not in gueltig:
            rest.unlink()

    ergebnis = {"stimme": kennung, "saetze": eintraege}
    (aus / "dauer.json").write_text(json.dumps(ergebnis, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return ergebnis


def main() -> None:
    parser = argparse.ArgumentParser(description="Sprecherstimme je Satz erzeugen")
    parser.add_argument("beschreibung", type=Path, help="videos/<sprache>/<id>.yaml")
    parser.add_argument("--engine", choices=sorted(ENGINES))
    parser.add_argument("--stimme")
    parser.add_argument("--aus", type=Path, help="Zielordner (Standard: out/<id>/stimme)")
    args = parser.parse_args()

    einstellungen = yaml.safe_load((WURZEL / "einstellungen.yaml").read_text(encoding="utf-8")) or {}
    stimme = dict(einstellungen.get("stimme") or {})
    if args.engine:
        stimme["engine"] = args.engine
    if args.stimme is not None:
        stimme["stimme"] = args.stimme

    beschreibung = yaml.safe_load(args.beschreibung.read_text(encoding="utf-8")) or {}
    video_id = args.beschreibung.stem
    aus = args.aus or WURZEL / "out" / video_id / "stimme"
    try:
        ergebnis = vertone(beschreibung, args.beschreibung.with_suffix("") / "stimme", aus, stimme, rest=float(einstellungen.get("ton_rest") or 0)
        )
    except (ValueError, FileNotFoundError) as fehler:
        sys.exit(f"Fehler: {fehler}")
    for e in ergebnis["saetze"]:
        print(f"{e['nr']}  {e['sekunden']:6.2f} s  {e['quelle']:8}  {e['text']}")
    print(f"{len(ergebnis['saetze'])} Sätze, {sum(e['sekunden'] for e in ergebnis['saetze']):.1f} s Ton -> {aus}")


if __name__ == "__main__":
    main()
