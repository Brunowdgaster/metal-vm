#!/usr/bin/env bash
# ciclo.sh -- o preco da contagem de referencia, medido em vez de descrito.
#
#     bash ports/vala/ciclo.sh
#
# ## O que isto mede
#
# O porte em Vala nao tem coletor: `Arr` e um `class` comum e o valac emite
# `g_object_ref`/`g_object_unref` nos lugares onde o C precisava de ~200 linhas
# de mark & sweep. Todo o modelo de memoria desta VM esta na palavra `class`.
#
# Contagem de referencia pura, no entanto, NAO coleta ciclos. E a ISA desta VM
# define closure como ARRAY COMUM:
#
#     closure = [ endereco_do_codigo, capturado_0, ... ]
#
# entao uma closure que capture a si mesma e exatamente um ciclo. No C, o mark
# & sweep a recicla sem tratamento nenhum. Aqui ela VAZA.
#
# ## Por que medir, e nao escrever a ressalva no README
#
# "Contagem de referencia vaza ciclos" e verdade de manual. O que este script
# estabelece e que vaza NESTA VM, NESTE porte, e QUANTO -- com um par de
# entradas que diferem por UMA instrucao.
#
#     ports/vala/ciclo.fasm      item 0 = o proprio array   (ciclo)
#     ports/vala/sem_ciclo.fasm  item 0 = o inteiro 7       (controle)
#
# Mesma contagem de instrucoes, mesma contagem de alocacoes, mesmo laco de
# 200.000 voltas. A unica variavel e o ciclo.
#
# (Os dois .fbc tem 4 bytes de diferenca, porque `LOAD` tem operando de 4
# bytes e `PUSH` de 8. E a diferenca de TAMANHO do bytecode, nao de trabalho.)
set -uo pipefail
cd "$(dirname "$0")/../.."

C_BIN="${C_BIN:-build-switch/fvm}"
VALA_BIN=ports/vala/fvm_vala
RUINS=0

if [ ! -x "$C_BIN" ]; then
    echo "  a referencia em C nao existe em '$C_BIN' -- rode: bash build.sh" >&2
    exit 1
fi
if [ ! -x "$VALA_BIN" ]; then
    echo "  o porte em Vala nao esta compilado em '$VALA_BIN'" >&2
    echo "  compile com: valac -o $VALA_BIN ports/vala/fvm.vala" >&2
    exit 1
fi
command -v /usr/bin/time >/dev/null 2>&1 || { echo "  /usr/bin/time ausente" >&2; exit 127; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for n in ciclo sem_ciclo; do
    if ! "$C_BIN" asm "ports/vala/$n.fasm" -o "$TMP/$n.fbc" > /dev/null 2>&1; then
        echo "  FALHA  o C nao montou ports/vala/$n.fasm"
        exit 1
    fi
done

# As duas entradas tem de ter a MESMA contagem de instrucoes, senao a
# comparacao de memoria mede trabalho diferente em vez do ciclo. Guarda que
# falha se alguem editar um .fasm e nao o outro.
ic=$(grep -cE '^[[:space:]]+[A-Z]' ports/vala/ciclo.fasm)
is=$(grep -cE '^[[:space:]]+[A-Z]' ports/vala/sem_ciclo.fasm)
if [ "$ic" != "$is" ]; then
    echo "  FALHA  os dois .fasm divergiram: $ic contra $is instrucoes"
    echo "         a comparacao de memoria mediria trabalho, nao o ciclo"
    exit 1
fi

pico() {  # $1 = binario, $2... = argumentos. Imprime o pico de RSS em KB.
    /usr/bin/time -f '%M' "$@" 2>&1 >/dev/null | tail -1
}

echo
echo "pico de memoria: as mesmas 200.000 alocacoes, com e sem ciclo"
echo "  (as duas entradas diferem por UMA instrucao: $ic instrucoes cada)"
echo
printf '  %-24s %-14s %-14s %s\n' implementacao "com ciclo" "sem ciclo" fator
printf '  %-24s %-14s %-14s %s\n' ------------------------ -------------- -------------- -----

mb() { awk -v k="$1" 'BEGIN { printf "%.1f MB", k / 1024 }'; }

vc=$(pico "$VALA_BIN" "$TMP/ciclo.fbc")
vs=$(pico "$VALA_BIN" "$TMP/sem_ciclo.fbc")
cc=$(pico "$C_BIN" exec "$TMP/ciclo.fbc")
cs=$(pico "$C_BIN" exec "$TMP/sem_ciclo.fbc")

fator() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1fx", (b > 0 ? a / b : 0) }'; }

printf '  %-24s %-14s %-14s %s\n' "Vala (refcount)" "$(mb "$vc")" "$(mb "$vs")" "$(fator "$vc" "$vs")"
printf '  %-24s %-14s %-14s %s\n' "C (mark & sweep)"  "$(mb "$cc")" "$(mb "$cs")" "$(fator "$cc" "$cs")"
echo

# A afirmacao do README tem de ser VERIFICAVEL, nos dois sentidos:
#
#   1. o Vala TEM de vazar no ciclo -- se nao vazar, a ressalva esta errada e
#      o README esta mentindo a favor do proprio porte;
#   2. o C NAO pode vazar -- se vazar, o contraste nao existe e a medicao nao
#      esta medindo o que diz.
if awk -v a="$vc" -v b="$vs" 'BEGIN { exit !(a > b * 2) }'; then
    echo "  ok      o porte em Vala VAZA no ciclo (mais que o dobro)"
else
    echo "  FALHA   o porte em Vala nao vazou -- a ressalva do README esta errada"
    echo "          com ciclo $(mb "$vc"), sem ciclo $(mb "$vs")"
    RUINS=$((RUINS + 1))
fi

if awk -v a="$cc" -v b="$cs" 'BEGIN { exit !(a < b * 1.5) }'; then
    echo "  ok      e o C com mark & sweep fica PLANO nas duas entradas"
else
    echo "  FALHA   o C tambem cresceu: o contraste medido nao existe"
    echo "          com ciclo $(mb "$cc"), sem ciclo $(mb "$cs")"
    RUINS=$((RUINS + 1))
fi

# E as duas entradas tem de produzir a MESMA saida: se o ciclo mudasse o
# resultado, a diferenca de memoria poderia ser de trabalho, nao de vazamento.
a=$("$VALA_BIN" "$TMP/ciclo.fbc" 2>&1)
b=$("$VALA_BIN" "$TMP/sem_ciclo.fbc" 2>&1)
if [ "$a" = "$b" ]; then
    echo "  ok      e as duas entradas dao a mesma saida ($a)"
else
    echo "  FALHA   as saidas divergem: '$a' contra '$b'"
    RUINS=$((RUINS + 1))
fi

echo
echo "  A leitura honesta: o Vala entrega o modelo de memoria inteiro na"
echo "  palavra \`class\`, e cobra num caso que a propria ISA desta VM sabe"
echo "  construir. Mesma situacao do porte em C++ com shared_ptr, e diferente"
echo "  do ORC do Nim, que coleta ciclos."
echo
if [ $RUINS -eq 0 ]; then
    echo "  a medicao do ciclo confere"
else
    echo "  $RUINS falha(s)"
fi
exit $((RUINS > 0))
