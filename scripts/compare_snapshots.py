#!/usr/bin/env python3
"""Compara capturas de tela novas com a linha de base (Tests/Baseline/screens).

As capturas não são idênticas pixel a pixel entre rodadas: pulsos e animações mudam algumas regiões.
Por isso a comparação tolera uma fração pequena de pixels diferentes por imagem.
Uso: compare_snapshots.py <pasta com capturas novas> [--max-pct 1.0]
"""
import os, sys
from PIL import Image, ImageChops

BASE = os.path.join(os.path.dirname(__file__), "..", "Tests", "Baseline", "screens")
THRESHOLD = 24                 # diferença mínima por canal para um pixel contar como diferente
OVERRIDE = {"3-mini.png": 45.0, "4-mini-risky.png": 45.0,  # a borda da mini pulsa com o relógio: muda muito de uma rodada para outra
            "2b-extended-3.png": 2.0}                       # a estrela respira/gira com o relógio: oscila em torno de 1%

def pct_diff(a, b):
    d = ImageChops.difference(a, b).convert("L").point(lambda v: 255 if v > THRESHOLD else 0)
    n = sum(d.histogram()[255:])
    return 100.0 * n / (a.size[0] * a.size[1])

def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    new_dir = sys.argv[1]
    limit = float(sys.argv[sys.argv.index("--max-pct") + 1]) if "--max-pct" in sys.argv else 1.0
    bad, missing, ok = [], [], 0
    files = [f for f in sorted(os.listdir(BASE)) if f.endswith(".png")]
    if not files:
        sys.exit("linha de base vazia: nada para comparar")
    for f in files:
        p = os.path.join(new_dir, f)
        if not os.path.exists(p): missing.append(f); continue
        a, b = Image.open(os.path.join(BASE, f)).convert("RGB"), Image.open(p).convert("RGB")
        if a.size != b.size: bad.append((f, f"tamanho {b.size} != {a.size}")); continue
        pct = pct_diff(a, b)
        if pct > OVERRIDE.get(f, limit): bad.append((f, f"{pct:.2f}% dos pixels mudaram"))
        else: ok += 1
    print(f"{ok} capturas dentro da tolerância")
    for f in missing: print("FALTOU:", f)
    for f, why in bad: print("DIFERENTE:", f, "-", why)
    sys.exit(1 if bad or missing else 0)

main()
