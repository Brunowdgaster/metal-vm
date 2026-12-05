#!/usr/bin/env bash
#
# verifica.sh — os portes executam o MESMO bytecode e produzem a MESMA saída.
#
#   bash ports/verifica.sh            # todos os portes compilados
#   bash ports/verifica.sh nim d      # só esses
#
# ## O contrato de um porte
#
# Um porte do núcleo mínimo recebe um `.fbc` **montado pela implementação em
# C** e tem de imprimir exatamente o que o `.expected` do caso diz. Nada mais:
# sem montador, sem `--stats`, sem desmontador.
#
# Isso é mais forte do que parece. O `.fbc` é um formato binário com
# little-endian explícito, operandos de 1, 4 e 8 bytes e endereços absolutos.
# Qualquer porte que erre a decodificação de um operando, o sinal de um i32 ou
# a semântica de frame falha aqui — e falha de um jeito que aponta o caso.
#
# ## Por que a montagem vem do C e não de cada porte
#
# O montador do C já é verificado byte a byte contra o de Rust por
# `tests/cross_compat.sh`. Reescrevê-lo em cinco linguagens mediria paciência,
# não a linguagem. O que o porte demonstra é a **execução**: decodificação
# binária, máquina de pilha, frames e memória.
#
# ## Falha alto, de propósito
#
# Sétima encarnação da mesma lição deste portfólio: se o binário do porte não
# existe, este script **não** pula em silêncio — ele diz que o porte não foi
# compilado e conta como falha. Harness que pula teste é harness que mente.

set -uo pipefail

cd "$(dirname "$0")/.."

C_BIN="${C_BIN:-build-switch/fvm}"
CASOS_DIR="tests/cases"
FBC_DIR="${TMPDIR:-/tmp}/fvm_portes"

# porte -> binário. Único lugar que precisa mudar ao acrescentar uma linguagem.
declare -A BINARIO=(
  [cpp]="ports/cpp/fvm_cpp"
  [zig]="ports/zig/fvm_zig"
  [nim]="ports/nim/fvm_nim"
  [odin]="ports/odin/fvm_odin"
  [d]="ports/d/fvm_d"
  [v]="ports/v/fvm_v"
  [ada]="ports/ada/fvm_ada"
  # O porte em WebAssembly não produz binário nativo: WebAssembly não é
  # nativo. O "binário" é um invólucro que chama o node com o .wasm, e o
  # contrato não muda — recebe um .fbc, imprime o que o .expected diz.
  [wasm]="ports/wasm/fvm_wasm"
  # Forth é interpretado, então o "binário" é um invólucro que chama o gforth
  # — mesma situação do WebAssembly, e o contrato é idêntico.
  [forth]="ports/forth/fvm_forth"
  # O Vala compila para C e e compilado como qualquer binario nativo. O que
  # ele traz de diferente nao esta no contrato e sim no MODELO DE MEMORIA:
  # contagem de referencia DA LINGUAGEM, nao de biblioteca como o
  # shared_ptr do porte em C++. O ports/vala/ciclo.sh mede o que ela cobra.
  [vala]="ports/vala/fvm_vala"
)

ORDEM=(cpp zig nim odin d v ada wasm forth vala)

if [ $# -gt 0 ]; then
  ORDEM=("$@")
fi

echo
echo "=============================================================="
echo "  Portes do núcleo mínimo da Forge VM"
echo "=============================================================="
echo

if [ ! -x "$C_BIN" ]; then
  echo "A implementação de referência em C não existe em '$C_BIN'."
  echo "Rode: bash build.sh"
  exit 1
fi

# ------------------------------------------------- bytecode, montado uma vez
#
# Os mesmos arquivos .fbc servem todos os portes. Montar uma vez e reusar não é
# só economia: garante que os portes recebam BYTES IDÊNTICOS, e não bytes
# equivalentes montados em momentos diferentes.
mkdir -p "$FBC_DIR"
casos=()

for f in "$CASOS_DIR"/*.fasm; do
  nome=$(basename "$f" .fasm)
  if ! "$C_BIN" asm "$f" -o "$FBC_DIR/$nome.fbc" >/dev/null 2>&1; then
    echo "FALHA: o C não conseguiu montar $nome.fasm"
    echo "       (o binário em C está velho? rode 'bash build.sh')"
    exit 1
  fi
  casos+=("$nome")
done

echo "bytecode montado pelo C: ${#casos[@]} casos em $FBC_DIR"
echo

# Linha de base: o próprio C executando o bytecode que montou. Se isto falhar,
# o problema não está em porte nenhum.
base_ok=0
for nome in "${casos[@]}"; do
  obtido=$("$C_BIN" exec "$FBC_DIR/$nome.fbc" 2>&1)
  if [ "$obtido" = "$(cat "$CASOS_DIR/$nome.expected")" ]; then
    base_ok=$((base_ok + 1))
  else
    echo "FALHA NA LINHA DE BASE: o C divergiu em $nome"
    exit 1
  fi
done

echo "linha de base (C executa o próprio bytecode): $base_ok/${#casos[@]}"
echo

# ----------------------------------------------------------------- os portes
total_falhas=0
declare -A RESULTADO

for porte in "${ORDEM[@]}"; do
  bin="${BINARIO[$porte]:-}"

  if [ -z "$bin" ]; then
    echo "porte desconhecido: $porte"
    total_falhas=$((total_falhas + 1))
    continue
  fi

  printf '%-6s ' "$porte"

  # Dois estados diferentes, e a mensagem tem de dizer QUAL.
  #
  # A versão anterior dizia "NÃO COMPILADO" para os dois, e isso apontou para
  # a causa errada numa execução de CI real: o `ports/wasm/fvm_wasm` estava no
  # repositório, mas sem o bit de execução (o git grava o modo, e um `chmod`
  # num volume NTFS não chega ao índice). O log dizia para compilar um
  # arquivo que já existia.
  if [ ! -e "$bin" ]; then
    echo "NÃO COMPILADO ($bin não existe) — conta como falha"
    RESULTADO[$porte]="não compilado"
    total_falhas=$((total_falhas + 1))
    continue
  fi

  if [ ! -x "$bin" ]; then
    echo "SEM BIT DE EXECUÇÃO ($bin existe) — conta como falha"
    echo "       corrija com: git update-index --chmod=+x $bin"
    RESULTADO[$porte]="não executável"
    total_falhas=$((total_falhas + 1))
    continue
  fi

  ok=0
  falhas=()

  for nome in "${casos[@]}"; do
    obtido=$("$bin" "$FBC_DIR/$nome.fbc" 2>&1)
    esperado=$(cat "$CASOS_DIR/$nome.expected")

    if [ "$obtido" = "$esperado" ]; then
      ok=$((ok + 1))
    else
      falhas+=("$nome")
    fi
  done

  if [ ${#falhas[@]} -eq 0 ]; then
    echo "$ok/${#casos[@]}"
    RESULTADO[$porte]="$ok/${#casos[@]}"
  else
    echo "$ok/${#casos[@]}  — falhou em: ${falhas[*]}"
    RESULTADO[$porte]="$ok/${#casos[@]}"
    total_falhas=$((total_falhas + ${#falhas[@]}))

    # Mostra o primeiro diff, que é onde está a informação.
    primeiro="${falhas[0]}"
    echo
    echo "       primeiro diff ($primeiro):"
    diff <(cat "$CASOS_DIR/$primeiro.expected") \
         <("$bin" "$FBC_DIR/$primeiro.fbc" 2>&1) \
      | sed 's/^/         /' | head -12
    echo
  fi
done

# --------------------------------------------- o rótulo da CI, conferido
#
# ESTE BLOCO EXISTE PORQUE O RÓTULO JÁ ENVELHECEU DUAS VEZES.
#
# A primeira vez ele dizia "9 casos x 5 portes" com sete compilados. A
# correção de então foi um comentário dizendo que o script imprime os números
# logo abaixo, "então um rótulo errado contradiz a saída no mesmo log".
#
# Não funcionou. O rótulo passou a dizer "10 portes" com este `ORDEM` em
# NOVE, e ficou verde assim por várias execuções. A mitigação dependia de
# alguém LER o log e notar — e ninguém notou.
#
# **Mitigação que depende de alguém notar não é guarda.** Agora os números do
# rótulo são lidos do arquivo da CI e comparados com o que este script
# realmente roda, e divergir é FALHA.
CI_YML=".github/workflows/ci.yml"
if [ -f "$CI_YML" ]; then
  # E ESTA GUARDA JÁ FALHOU DESSE MODO, na primeira execução: o grep pegou o
  # '9 casos x 5 portes' escrito no COMENTÁRIO acima, que narra o erro
  # histórico. Terceira vez no portfólio que uma guarda casa a própria
  # documentação (a primeira foi o `--no-install-recommends` do p12-toolbelt,
  # cujo comentário nomeava a flag que ele devia conferir).
  #
  # Quanto melhor o comentário explica o erro, mais o grep ingênuo o encontra.
  # Por isso o rótulo é lido da linha `- name:`, que é onde ele REALMENTE
  # vale, e não de qualquer linha do arquivo.
  rotulo=$(grep -E '^[[:space:]]*-[[:space:]]*name:' "$CI_YML"            | grep -oE '[0-9]+ casos x [0-9]+ portes' | head -1)
  if [ -z "$rotulo" ]; then
    echo "  FALHA: não achei o rótulo 'N casos x M portes' em $CI_YML"
    total_falhas=$((total_falhas + 1))
  else
    r_casos=$(echo "$rotulo" | awk '{print $1}')
    r_portes=$(echo "$rotulo" | awk '{print $4}')
    if [ "$r_casos" != "${#casos[@]}" ] || [ "$r_portes" != "${#ORDEM[@]}" ]; then
      echo "  FALHA: o rótulo da CI diz '$rotulo', e este script roda"
      echo "         ${#casos[@]} casos x ${#ORDEM[@]} portes."
      echo "         Corrija o rótulo em $CI_YML — ele não é decoração."
      total_falhas=$((total_falhas + 1))
    else
      echo "  o rótulo da CI confere: $rotulo"
    fi
  fi

  # E O MESMO ARQUIVO TINHA DOIS OUTROS RÓTULOS PARADOS, que esta guarda não
  # cobria — descobertos no log da PRIMEIRA execução verde depois de ela
  # entrar:
  #
  #     name: portes (C++, Zig, Nim, Odin, D, V, Ada, WebAssembly, Forth)
  #     name: compila os nove portes
  #
  # O primeiro lista as linguagens e não tinha o Vala; o segundo dizia NOVE
  # compilando DEZ. A lição é que guardar *um* rótulo não cura a doença: cada
  # contagem escrita à mão precisa da sua própria conferência, ou volta a
  # envelhecer.
  #
  # Esta confere a segunda, contra as linhas `valac`/`(cd ports/` que o passo
  # realmente executa.
  nome_compila=$(grep -oE 'constroi os [0-9]+ de [0-9]+ portes' "$CI_YML" | head -1)
  if [ -n "$nome_compila" ]; then
    # Quantos portes aquele passo compila de fato: uma linha `(cd ports/...)`
    # por toolchain, mais o valac, mais o involucro do WebAssembly.
    # E A CONTAGEM TAMBEM ESTAVA ERRADA, e a guarda achou isso: o passo nao
    # compila DEZ portes. Ele constroi NOVE -- o Forth e interpretado e nao
    # tem nada a compilar -- e as nove linhas nao tem a mesma forma: o C++ sai
    # por um `g++` direto, o WebAssembly por um involucro, os demais por
    # `(cd ports/...)` ou pelo `valac`.
    #
    # Por isso o rotulo passou a dizer "9 de 10", que e a verdade, em vez de
    # "dez", que arredondava a favor.
    n_build=$(grep -cE '^[[:space:]]+(\(cd ports/|valac -o ports/|g\+\+ .*ports/|bash ports/wasm/constroi)' "$CI_YML")
    decl=$(echo "$nome_compila" | awk '{print $3}')
    decl_tot=$(echo "$nome_compila" | awk '{print $5}')
    if [ "$decl" != "$n_build" ] || [ "$decl_tot" != "${#ORDEM[@]}" ]; then
      echo "  FALHA: a CI diz '$nome_compila'; o passo constrói $n_build"
      echo "         e este script roda ${#ORDEM[@]} portes."
      total_falhas=$((total_falhas + 1))
    else
      echo "  e o de construção também: $nome_compila"
    fi
  fi
fi

echo
echo "=============================================================="

if [ "$total_falhas" -eq 0 ]; then
  echo "  Todos os portes verificados executam o bytecode do C."
  exit 0
else
  echo "  $total_falhas divergência(s)."
  exit 1
fi
