#!/usr/bin/env bash
# constroi.sh — monta o .wat em .wasm.
#
# `wat2wasm` é do WABT (WebAssembly Binary Toolkit). Ele não é um compilador:
# é um ASSEMBLER — a tradução de .wat para .wasm é praticamente um para um,
# porque o texto é a sintaxe do próprio bytecode.
#
# E ele VALIDA: tipos de pilha, aridade de cada instrução, alvos de salto.
# O que ele não valida está documentado no fvm.wat: a ORDEM dos 24 blocos
# aninhados do despacho. Essa ordem é semântica, não tipagem.
set -uo pipefail
AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if ! command -v wat2wasm >/dev/null 2>&1; then
    echo "wat2wasm não encontrado. Instale o WABT:  sudo apt-get install wabt" >&2
    exit 127
fi

wat2wasm "$AQUI/fvm.wat" -o "$AQUI/fvm.wasm"
echo "fvm.wasm: $(wc -c < "$AQUI/fvm.wasm") bytes  (de $(wc -l < "$AQUI/fvm.wat") linhas de .wat)"
