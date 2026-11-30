"""Hörtest mit Zyphra/ZONOS3-Mini-hf für die Werbestimme der Kurzvideos (#575).

Erzeugt deutsche Hörproben zum Vergleich mit der aktuell gewählten Qwen3-TTS-Stimme.
Modell: `Zyphra/ZONOS3-Mini-hf` (Gewichte Apache-2.0, Programmcode MIT, siehe
NOTICE und licenses/ im Modell). Verwendet `dtype=torch.float32` auch auf der
Grafikkarte (eine GTX 1060 unterstützt kein bfloat16) und weicht bei zu wenig
Grafikspeicher automatisch auf die CPU aus.

Aufruf (aus `marketing/shorts/`):

    tts/.venv-zonos3/bin/python tts/hoertest_zonos3.py
    tts/.venv-zonos3/bin/python tts/hoertest_zonos3.py --variante a-wolfgang-roh --variante b-wolfgang-sprechtext

Schreibt die WAV-Dateien nach `out/hoertest/` und gibt je Satz Länge und
Rechenzeit sowie die Gesamtlänge aus. Mit `SHORTS_GERAET=cpu|cuda` lässt sich
das Rechengerät erzwingen.
"""

from __future__ import annotations

import argparse
import os
import re
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import numpy as np
import soundfile
import torch
from transformers import AutoModel

from sprechtext import sprechtext

HIER = Path(__file__).parent
AUS = HIER.parent / "out" / "hoertest"
REFERENZ_WAV = HIER / "referenz" / "qwen-werbesprecher.wav"
MODELL_ID = "Zyphra/ZONOS3-Mini-hf"
PAUSE_SEKUNDEN = 0.3
SEED_BASIS = 42

TEXTE: dict[str, list[str]] = {
    "K": [
        "8:07 Uhr da, 45 Minuten Pause. Wann ist Feierabend?",
        "Die App weiß es schon: 16:52 Uhr.",
        "Work Time Manager. Kostenlos bei Google Play.",
    ],
    "P": [
        "Du hast durchgearbeitet. Keine Pause eingetragen. Und jetzt?",
        "Tipp einfach auf Beenden.",
        "Die App ergänzt die Pause von selbst. 30 Minuten.",
    ],
}


@dataclass(frozen=True)
class Variante:
    name: str
    beschreibung: str
    nutze_sprechtext: bool
    voice: str | None = None
    klon_pfad: Path | None = None
    speaking_rate: float | None = None
    speaker_cfg_scale: float | None = None


def erstelle_varianten(c_nutze_sprechtext: bool = True) -> list[Variante]:
    """Alle Hörtest-Varianten (a bis d)."""
    return [
        Variante(
            name="a-wolfgang-roh",
            beschreibung='a) voice="Wolfgang", Standardtempo, Rohtext (zyphra-textnorm)',
            nutze_sprechtext=False,
            voice="Wolfgang",
        ),
        Variante(
            name="b-wolfgang-sprechtext",
            beschreibung='b) voice="Wolfgang", Standardtempo, sprechtext() + text_normalization=False',
            nutze_sprechtext=True,
            voice="Wolfgang",
        ),
        Variante(
            name="c-wolfgang-rate14",
            beschreibung="c) voice=\"Wolfgang\", speaking_rate=14",
            nutze_sprechtext=c_nutze_sprechtext,
            voice="Wolfgang",
            speaking_rate=14.0,
        ),
        Variante(
            name="c-wolfgang-rate15",
            beschreibung="c) voice=\"Wolfgang\", speaking_rate=15",
            nutze_sprechtext=c_nutze_sprechtext,
            voice="Wolfgang",
            speaking_rate=15.0,
        ),
        Variante(
            name="c-wolfgang-rate16",
            beschreibung="c) voice=\"Wolfgang\", speaking_rate=16",
            nutze_sprechtext=c_nutze_sprechtext,
            voice="Wolfgang",
            speaking_rate=16.0,
        ),
        Variante(
            name="d-klon-qwen",
            beschreibung="d) Klon qwen-werbesprecher.wav, Standardtempo",
            nutze_sprechtext=c_nutze_sprechtext,
            klon_pfad=REFERENZ_WAV,
        ),
        Variante(
            name="d-klon-qwen-cfg13",
            beschreibung="d) Klon qwen-werbesprecher.wav, speaker_cfg_scale=1.3",
            nutze_sprechtext=c_nutze_sprechtext,
            klon_pfad=REFERENZ_WAV,
            speaker_cfg_scale=1.3,
        ),
    ]


def ermittle_revision(model: Any) -> str:
    """Liest den Commit-Hash der geladenen Hub-Revision aus Modell-Modul oder Cache."""
    modul = type(model).__module__
    treffer = re.search(r"\.([0-9a-f]{40})\.", modul)
    if treffer:
        return treffer.group(1)
    commit_hash = getattr(getattr(model, "config", None), "_commit_hash", None)
    if commit_hash:
        return str(commit_hash)
    return "unbekannt"


def waehle_geraet() -> str:
    vorgabe = os.environ.get("SHORTS_GERAET", "").strip().lower()
    if vorgabe in ("cpu", "cuda"):
        return vorgabe
    return "cuda" if torch.cuda.is_available() else "cpu"


def lade_modell(geraet: str) -> tuple[Any, str, str]:
    lade_start = time.monotonic()
    model = AutoModel.from_pretrained(MODELL_ID, trust_remote_code=True, dtype=torch.float32)
    revision = ermittle_revision(model)
    if geraet == "cuda":
        try:
            model = model.to("cuda")
        except (torch.cuda.OutOfMemoryError, RuntimeError) as fehler:
            print(f"WARNUNG: Wechsel auf CUDA fehlgeschlagen ({fehler}); weiche auf CPU aus.", flush=True)
            torch.cuda.empty_cache()
            model = model.to("cpu")
            geraet = "cpu"
    print(
        f"Modell {MODELL_ID} geladen in {time.monotonic() - lade_start:.1f} s "
        f"(Revision: {revision}, Gerät: {geraet}, dtype: float32)",
        flush=True,
    )
    return model, geraet, revision


def baue_optionen(variante: Variante, klon_cache: dict[Path, tuple[np.ndarray, int]]) -> dict[str, Any]:
    optionen: dict[str, Any] = {}
    if variante.voice is not None:
        optionen["voice"] = variante.voice
    if variante.klon_pfad is not None:
        if variante.klon_pfad not in klon_cache:
            wav, sr = soundfile.read(variante.klon_pfad, dtype="float32", always_2d=True)
            klon_cache[variante.klon_pfad] = (wav.T, sr)
        audio, sr = klon_cache[variante.klon_pfad]
        optionen["speaker_audio"] = audio
        optionen["speaker_sample_rate"] = sr
    if variante.nutze_sprechtext:
        optionen["text_normalization"] = False
    if variante.speaking_rate is not None:
        optionen["condition_values"] = {"speaking_rate": variante.speaking_rate}
    if variante.speaker_cfg_scale is not None:
        optionen["speaker_cfg_scale"] = variante.speaker_cfg_scale
    return optionen


def generiere_probe(
    model: Any,
    geraet: str,
    variante: Variante,
    text_key: str,
    klon_cache: dict[Path, tuple[np.ndarray, int]],
) -> tuple[Path, float, float, str]:
    rohtexte = TEXTE[text_key]
    optionen = baue_optionen(variante, klon_cache)
    ziel = AUS / f"zonos3-{variante.name}-{text_key}.wav"

    print(f"\n=== {ziel.name} ({variante.beschreibung}, Text {text_key}) ===", flush=True)
    teile: list[np.ndarray] = []
    abtastrate: int | None = None
    rechenzeit_gesamt = 0.0

    for idx, roh in enumerate(rohtexte):
        eingabe = sprechtext(roh) if variante.nutze_sprechtext else roh
        seed = SEED_BASIS + idx
        while True:
            try:
                beginn = time.monotonic()
                out = model.generate(eingabe, language="de", seed=seed, **optionen)
                if geraet == "cuda":
                    torch.cuda.synchronize()
                rechenzeit = time.monotonic() - beginn
                break
            except torch.cuda.OutOfMemoryError as fehler:
                if geraet != "cuda":
                    raise
                print(
                    f"WARNUNG: CUDA-Speicher erschöpft ({fehler}); weiche ab Satz {idx + 1} auf CPU aus.",
                    flush=True,
                )
                torch.cuda.empty_cache()
                model.to("cpu")
                geraet = "cpu"

        wellenform = out.waveform.detach().cpu().numpy().astype(np.float32)
        if wellenform.ndim > 1:
            wellenform = wellenform.squeeze()
        sr = int(out.sampling_rate)
        if abtastrate is None:
            abtastrate = sr
        elif sr != abtastrate:
            raise ValueError(f"Abweichende Abtastrate {sr} Hz statt {abtastrate} Hz")

        satz_laenge = len(wellenform) / sr
        rechenzeit_gesamt += rechenzeit
        print(
            f"  Satz {idx + 1}: {satz_laenge:5.2f} s Ton | {rechenzeit:5.2f} s Rechenzeit | seed={seed} | {eingabe}",
            flush=True,
        )
        if idx > 0:
            teile.append(np.zeros(int(round(PAUSE_SEKUNDEN * sr)), dtype=np.float32))
        teile.append(wellenform)

        if geraet == "cuda":
            torch.cuda.empty_cache()

    assert abtastrate is not None
    gesamt = np.concatenate(teile)
    soundfile.write(str(ziel), gesamt, abtastrate, subtype="PCM_16")
    gesamt_laenge = len(gesamt) / abtastrate
    print(
        f"  -> {ziel.name}: {gesamt_laenge:.2f} s Ton gesamt (inkl. {PAUSE_SEKUNDEN:.1f} s Pausen), "
        f"{rechenzeit_gesamt:.2f} s Rechenzeit gesamt [{geraet}]",
        flush=True,
    )
    return ziel, gesamt_laenge, rechenzeit_gesamt, geraet


def main() -> None:
    varianten_alle = erstelle_varianten()
    varianten_map = {v.name: v for v in varianten_alle}

    parser = argparse.ArgumentParser(description="ZONOS3-Mini Hörproben erzeugen")
    parser.add_argument(
        "--variante",
        action="append",
        choices=list(varianten_map),
        help="Nur bestimmte Varianten erzeugen (Standard: alle)",
    )
    parser.add_argument(
        "--text",
        action="append",
        choices=list(TEXTE),
        help="Nur bestimmte Texte erzeugen (Standard: K und P)",
    )
    args = parser.parse_args()

    auswahl_varianten = [varianten_map[n] for n in (args.variante or list(varianten_map))]
    auswahl_texte = args.text or list(TEXTE)

    geraet = waehle_geraet()
    print(
        f"PyTorch {torch.__version__} | torch.cuda.is_available()={torch.cuda.is_available()}",
        flush=True,
    )
    if geraet == "cuda":
        print(f"Grafikkarte: {torch.cuda.get_device_name(0)}", flush=True)

    model, geraet, _revision = lade_modell(geraet)
    AUS.mkdir(parents=True, exist_ok=True)
    klon_cache: dict[Path, tuple[np.ndarray, int]] = {}

    zusammenfassung: list[tuple[str, float, float, str]] = []
    for variante in auswahl_varianten:
        for text_key in auswahl_texte:
            ziel, dauer, rechenzeit, geraet = generiere_probe(model, geraet, variante, text_key, klon_cache)
            zusammenfassung.append((ziel.name, dauer, rechenzeit, geraet))

    print("\n=== Zusammenfassung ===", flush=True)
    for name, dauer, rechenzeit, dev in zusammenfassung:
        print(f"{name:40s}  {dauer:6.2f} s Ton  |  {rechenzeit:6.2f} s Rechenzeit  [{dev}]", flush=True)


if __name__ == "__main__":
    main()
