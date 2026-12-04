# Linha de base visual

Capturas da interface antes da refatoração modular (commit `1d132c2`, tag `baseline-pre-modular`).

- `scripts/snapshots.sh check` gera capturas novas e compara com estas.
- `scripts/snapshots.sh update` troca a linha de base (revise as imagens antes de commitar).
- Precisa de `python3` com Pillow (`pip3 install pillow`).

A comparação **não é exata**: pulsos e animações mudam algumas regiões entre rodadas (medido: até 0,5% dos pixels
em 15 de 27 capturas, e cerca de 35% nas `3-mini` e `4-mini-risky`, cuja borda pulsa com o relógio). Por isso cada imagem tolera 1% de
pixels diferentes (as duas minis toleram 45%). Serve para pegar regressões grandes, não diferenças sutis: sempre olhe as imagens.
