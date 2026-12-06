# metal-vm — a mesma máquina virtual, em C e em Rust

<!-- APRESENTACAO: gerado por p12-toolbelt/lua/apresenta.lua -->

## Sobre este repositório — **P01 de 14**

### O que este projeto faz

**Um programa que executa outros programas.**

Um computador só entende as instruções do seu próprio processador. Uma
*máquina virtual* é um programa que **finge ser um processador**: ela lê uma
lista de instruções simplificadas — chamada *bytecode* — e as executa uma por
uma. É assim que Java e Python funcionam por baixo.

Aqui essa máquina foi escrita **dez vezes, em dez linguagens diferentes**. As
dez têm de executar o mesmo programa e chegar ao mesmo resultado — e um
programa confere isso, em vez de alguém confiar.

### Por que ele existe

Este é o **projeto P01 — `metal-vm`**, o primeiro de **catorze projetos** de um portfólio
cuja finalidade é demonstrar domínio do **maior número possível de
linguagens de programação** — hoje **102 linguagens distintas**, e cada
uma **verificada por execução**, não por aparecer numa lista.

São catorze projetos em **quinze repositórios**: o décimo quinto é o **índice**, que guarda o
plano, o ambiente e a contagem do conjunto — e não é um projeto.

O que isso quer dizer, concretamente: nenhuma linguagem entra na contagem
por ter um arquivo no repositório. Ela entra quando existe uma suíte que a
**roda** e compara o resultado com uma referência independente — e quando
essa suíte passa na integração contínua, numa máquina limpa. São
**121 de 132** itens feitos no conjunto.

O índice — o plano dos catorze projetos, o ambiente completo e a contagem
auditável — está em
**[poliglota](https://github.com/Brunowdgaster/poliglota)**, onde este repositório
aparece como **P01**.

### As quinze linguagens deste projeto

- **Ada**
- **Assembly ARM64**
- **Assembly RISC-V**
- **Assembly x86-64**
- **C**
- **C++**
- **D**
- **Forth**
- **Nim**
- **Odin**
- **Rust**
- **V**
- **Vala**
- **WebAssembly**
- **Zig**

### As ferramentas usadas, e por quê

Dez compiladores, um por porte, e **nenhum deles escolhido por gosto**: cada
um existe porque responde a uma pergunta sobre modelo de memória. Do `apt`
vêm `gcc`/`g++`, `nim`, `gnat` (Ada), `ldc` (D), `clang`, `gforth` (Forth),
`valac` (Vala) e o `wabt` (que monta o porte em WebAssembly escrito à mão).
Zig, Odin e V vêm de *release* oficial no GitHub, extraídos em
`~/toolchains/`. O Rust vem do `rustup`.

As duas ferramentas que mais importam aqui não compilam nada: `cmake` declara
o build, e o par **`gcc-aarch64-linux-gnu`/`gcc-riscv64-linux-gnu` + `qemu-user`**
permite *executar* o mesmo bytecode em **ARM64 e RISC-V** sem ter essas
máquinas — é o que transforma "o código é portável" em um teste que roda.

Toda ferramenta instalada para este portfólio está registrada no
**[AMBIENTE.md](https://github.com/Brunowdgaster/poliglota/blob/main/AMBIENTE.md)**
do índice — com versão, tamanho em disco, **o comando que a desinstala**
e o motivo de ela existir. **Nada foi pago**: a regra declarada do
portfólio é usar apenas o que é gratuito e sem cadastro.

### Como foi desenvolvido

O eixo é um só: a mesma máquina virtual, dez vezes, e `cmp` entre as saídas.
Isso é mais severo que testes unitários — não há margem de interpretação em
"os bytes são iguais".

E o projeto mede o que as linguagens **não** têm em comum: o porte em Vala
vaza memória em ciclos de referência (**22,2 MB contra 3,3 MB do C**, medido
com `/usr/bin/time`), porque contagem de referência pura não coleta ciclos.
Essa divergência é mantida e documentada, não corrigida: ela é o conteúdo.

O método é o mesmo nos catorze repositórios: **a afirmação
vem sempre com o comando que a verifica**. Quando uma ferramenta falta, a
suíte diz `pulado` em vez de passar em silêncio — e a variável de
ambiente **`P01_EXIGE=1`** transforma pulo em falha, que é o modo que a
integração contínua usa. *Verde porque a ferramenta faltou* não é verde.

<!-- FIM APRESENTACAO -->

Uma VM de bytecode com montador, desmontador, coletor de lixo e quatro
configurações de execução comparadas sob medição. As duas implementações
produzem **bytecode byte a byte idêntico** e executam o arquivo uma da outra.
Projeto 01 de 14 de um portfólio poliglota — índice em
[Brunowdgaster/poliglota](https://github.com/Brunowdgaster/poliglota).

```
$ fvm run tests/cases/fib.fasm
6765

$ fvm run bench/loop.fasm --stats
450000015000000

--- estatisticas ---
instrucoes      : 390000012
tempo           : 0.949686 s
throughput      : 410.66 Mops/s
coletas de GC   : 0
dispatch        : switch
```

## Objetivo do experimento

Um interpretador é um objeto quase ideal para isolar efeitos de linguagem, de
compilador e de hardware. O laço quente tem umas poucas dezenas de instruções e
executa centenas de milhões de vezes, então qualquer custo por instrução
aparece amplificado e medível. É o microscópio: pequeno o suficiente para se
controlar tudo, repetitivo o suficiente para o efeito emergir do ruído.

O projeto usa esse microscópio para responder **três perguntas sobre custo**, e
foi desenhado para que cada uma seja medida variando **uma coisa só**:

| pergunta | o que varia | o que fica fixo |
|---|---|---|
| 1. Quanto custa a estratégia de *dispatch*? | `switch` × computed goto | linguagem, código, flags, máquina |
| 2. Quanto custa a segurança do Rust? | C × Rust seguro | algoritmo, ISA, carga, máquina |
| 3. O que o *ownership* obriga a mudar? | representação dos objetos | semântica do GC, pontos de coleta |

E, como o CI acabou rodando em duas CPUs diferentes da minha, apareceu uma
quarta variável que **eu não tinha planejado controlar**: a própria máquina. Foi
ela que derrubou metade das conclusões — e virou o resultado mais interessante
do projeto.

### O que o experimento mantém fixo, e por quê

Comparar duas implementações só significa algo se todo o resto for igual. O que
foi deliberadamente igualado:

- **A carga de trabalho exata.** Os três programas de benchmark são
  determinísticos, então as duas implementações executam **a mesma contagem de
  instruções** — 390.000.012 no `loop`, 26.925.370 no `fib(30)`. Isso é
  verificado em toda execução, e é o que permite comparar *throughput* em vez
  de tempo bruto.
- **O bytecode.** As duas VMs leem o mesmo `.fbc`, e os dois montadores emitem
  bytes idênticos — 54/54 verificações. Sem isso, uma diferença de desempenho
  poderia ser apenas um montador gerando código melhor que o outro.
- **A contabilidade de memória.** O GC em Rust calcula bytes com a fórmula do
  layout C, e não com o `size_of` real das structs Rust, para que as duas
  implementações disparem coletas **nos mesmos pontos**: 1.831 coletas e
  479.868.480 bytes liberados, idênticos nas duas. Sem isso o Rust coletaria
  menos vezes e pareceria mais rápido por um motivo irrelevante.
- **A interface de linha de comando**, byte a byte, para que um único harness
  meça as duas sem nenhum caso especial. Dois harnesses medem duas coisas.
- **A semântica aritmética**: `wrapping_*` no Rust, porque estouro de inteiro
  com sinal é comportamento indefinido em C e o `-O3` explora isso.
- **O nível de otimização**: `-O3` e `opt-level=3`, **sem LTO em nenhum dos
  dois**. Ligar LTO só no Rust daria vantagem artificial.

### O que conta como resposta

Um número só vale como resposta se vier com a condição em que foi obtido. Por
isso toda tabela deste projeto reporta **dispersão** ao lado do valor, e por
isso a pergunta 1 foi escrita desde o início como *quanto se ganha, e qual é a
confiança desse número numa máquina real, com ruído real*.

A consequência prática aparece abaixo: um resultado é publicado como
estabelecido só quando **reproduz em hardwares diferentes**. Os que não
reproduziram estão listados como não reproduzidos, não escondidos.

### O que este projeto não é

Não é um interpretador para uso real — não tem ponto flutuante, string,
dicionário nem closure, e não tem JIT. A VM é o **instrumento**, não o produto.

O produto são três coisas: as respostas medidas, o aparato que as produz
(harness com dispersão, suíte de compatibilidade cruzada, CI em 9
configurações) e um formato de bytecode provado estável, que é o substrato do
P02 — uma linguagem que compila para ele — e do P09, uma CPU RISC-V em Verilog
que o executa.

## Resultado

### O que ficou estabelecido

Reproduziu em CPUs diferentes, com dispersão reportada:

**1. A segurança do Rust custa 41–47 % no dispatch** — e 45–53 % em código com
muita chamada de função. Medido num i5-8250U de notebook e num AMD EPYC de
servidor, mesma ordem de grandeza:

| | `loop` | `fib(30)` |
|---|---|---|
| i5-8250U | −46,5 % | −53,1 % |
| runner EPYC 9V74 | −40,9 % | −45,5 % |

Esta é a resposta da pergunta 2 e o resultado mais sólido do projeto. E a
causa está **medida**, não suposta: o `perf` mostra que o Rust executa
**49,79 instruções x86 por instrução de bytecode contra 29,86 do C** (+66,7 %) e
**12,24 saltos contra 6,85** (+78,7 %). Esses ~5,4 saltos extras por despacho são
os testes de limite de cada indexação mais o desvio que o `?` gera após cada
chamada auxiliar.

**2. O ownership obriga a arena com handles, e isso apaga a desvantagem do Rust
na carga de alocação.** Um grafo de objetos com ciclos não passa pelo borrow
checker, então `Value::Obj` carrega um índice e não um ponteiro. Resultado
medido: na carga dominada por GC as quatro configurações empatam dentro de
±5 % — reciclar um slot de arena iguala `malloc`/`free` por objeto, e os 41 %
perdidos no dispatch desaparecem. Resposta da pergunta 3.

**3. Computed goto rende 3–4 % quando a carga é dominada por alocação**, nas
três máquinas. É a única parte da pergunta 1 com resposta reprodutível.

**4. As duas implementações são intercambiáveis no nível do bytecode.** 54/54
verificações: cada VM executa o `.fbc` da outra, os dois montadores emitem
bytes idênticos e os dois desmontadores produzem texto idêntico.

**5. O coletor funciona, e funciona igual nas duas.** Na carga de 3 milhões de
arrays descartados:

> **480 MB de lixo reciclados mantendo o heap vivo em 256 KB**, em 1.831
> coletas — os três números idênticos em C e em Rust.

E o contrateste, com 100 arrays alcançáveis e coleta forçada: **0 bytes
liberados**, que é o resultado correto. Um GC que libera 1 byte ali está
errado, e o teste falha.

### O que não reproduziu

**O ganho do computed goto no laço apertado.** Mesma origem de código, mesmas
flags, três CPUs:

| | `loop` sw → goto | `fib(30)` sw → goto | `alloc` sw → goto | dispersão |
|---|---|---|---|---|
| **i5-8250U** notebook | 398,1 → 445,3 (**+11,8 %**) | 353,7 → 374,9 (+6,0 %) | 119,7 → 123,0 (+2,8 %) | 120–220 % |
| **runner #1** CPU n/i | 631,5 → 566,6 (**−10,3 %**) | 600,9 → 596,9 (−0,7 %) | 236,9 → 243,5 (+2,8 %) | 0,2–2,6 % |
| **runner #2** EPYC 9V74 | 410,7 → 423,4 (**+3,1 %**) | 399,9 → 425,0 (+6,3 %) | 150,2 → 156,3 (+4,1 %) | 0,5–1,9 % |

**O sinal muda com a CPU.** Não existe número publicável aqui — e dizer isso é
a resposta, não a ausência dela.

O `perf` explicou **por quê**, e no caminho refutou a explicação que este README
oferecia antes. A taxa de erro de salto é de **0,051 % no `switch` e 0,059 % no
computed goto**: o preditor acerta as duas praticamente sempre, então não há
nada para o computed goto melhorar nessa frente. O folclore da área — repetido
desde Ertl & Gregg (2003) — atribui o ganho à predição, e **isto não se aplica a
esta CPU**.

O ganho real é executar menos trabalho: **25,71 instruções x86 por instrução de
bytecode contra 29,86** (−13,9 %) e **4,85 saltos contra 6,85** (−29,2 %). Os
dois saltos a menos são exatamente os dois que o `switch` obriga: o teste de
faixa do opcode contra `OP__COUNT` e o salto de volta ao topo do laço.

E é por isso que o sinal inverte entre CPUs: o goto economiza ~14 % em
instruções, mas tem IPC *menor* (3,29 contra 3,48). O resultado é a diferença
entre duas quantidades da mesma ordem, e qual domina depende da microarquitetura.
Rohou, Swamy e Seznec descreveram esse quadro em *Branch Prediction and the
Performance of Interpreters — Don't Trust Folklore* (CGO 2015); este projeto
reencontrou o resultado por conta própria, inclusive errando a hipótese primeiro.

Números completos em [docs/BENCH.md](docs/BENCH.md#contadores-de-hardware-o-que-o-perf-mostrou).

**A vantagem do Rust na alocação**, que uma versão anterior deste README
afirmava: +3,7 % num hardware, −4,3 % no outro. É empate, não vitória.

**E uma descoberta de método:** runner compartilhado não é linha de base. Os
dois runners `ubuntu-latest` executaram **binários idênticos** e deram 631,5 e
410,7 Mops/s — 54 % de diferença, porque o modelo de CPU muda a cada execução.
Dispersão baixa *dentro* de uma execução (0,2 %) não garante comparabilidade
*entre* execuções. É por isso que o job de benchmark do CI mede e **não** falha
por regressão.

> **Histórico das três versões desta seção**, porque o processo é parte do
> resultado: a v1 publicou "+11,8 %" de uma máquina só; a v2, com o runner #1,
> inverteu para "−10,3 %, e esta é a confiável" — repetindo o mesmo erro com
> uma máquina mais limpa; a v3, esta, tem três máquinas e conclui que o efeito
> no laço apertado não está determinado. Nenhuma correção veio de mudança de
> opinião: cada uma veio de uma medição nova. O `git log` tem as três.

## Compatibilidade entre as implementações

`tests/cross_compat.sh` faz 54 verificações, todas passando:

```
C monta    -> C executa          ✓     Rust monta -> Rust executa    ✓
C monta    -> RUST executa       ✓     Rust monta -> C executa       ✓
os dois .fbc sao byte a byte identicos ✓
os dois desmontadores produzem texto identico ✓
```

A quinta linha é a mais forte: não basta os dois rodarem, os montadores têm de
emitir **exatamente os mesmos bytes**. Qualquer divergência de ordem de
operando, de endianness ou de resolução de rótulo apareceria ali.

## Como rodar

**Linux, macOS ou WSL** — C (requer gcc ou clang, make, cmake):

```bash
bash build.sh            # dispatch por switch
bash build.sh goto       # computed goto (só GCC/Clang)
bash tests/run_tests.sh build-goto/fvm
```

**Os dez portes** — cada um precisa só da sua toolchain, e `verifica.sh`
falha alto no que não estiver compilado em vez de pular em silêncio:

```bash
cd ports/nim  && nim c -d:release --hints:off --out:fvm_nim fvm.nim
cd ports/odin && odin build fvm.odin -file -o:speed -out:fvm_odin   # precisa de clang
cd ports/d    && ldc2 -O3 --release -of=fvm_d fvm.d
cd ports/v    && v -prod -o fvm_v fvm.v
cd ports/ada  && gnatmake -O2 -o fvm_ada fvm.adb
valac -o ports/vala/fvm_vala ports/vala/fvm.vala

# e, sem toolchain própria: g++ para o C++, zig, wat2wasm + node, gforth

bash ports/verifica.sh         # 11 casos × 10 portes contra o .fbc do C
bash ports/verifica.sh nim d   # só esses dois
bash ports/mede.sh             # a tabela comparativa
```

> A tabela de `ports/mede.sh` só vale com a máquina ociosa. Jogo aberto em
> outra janela contamina qualquer número de tempo, por disputa de núcleo e por
> *throttling* térmico — a coluna de dispersão é o detector, e a primeira
> execução desta tabela foi descartada exatamente por isso.

Rust (requer cargo):

```bash
cargo build --release --manifest-path rust/Cargo.toml
bash tests/run_tests.sh rust/target/release/fvm
cargo test --release --manifest-path rust/Cargo.toml   # 9 testes unitários
```

As duas juntas:

```bash
bash tests/cross_compat.sh build-goto/fvm rust/target/release/fvm
REPS=15 bash bench/run_bench.sh build-goto/fvm rust/target/release/fvm
```

**Windows com MSVC** (o script acha o `vcvars64.bat` sozinho):

```powershell
.\build.ps1
.\tests\run_tests.ps1
```

> ⚠️ **Windows 11 com Smart App Control ligado bloqueia o `fvm.exe` compilado
> pelo MSVC.** Ver [Limites conhecidos](#limites-conhecidos) — não é bug do
> projeto, e a causa é interessante. O binário Rust **não** é bloqueado.

CLI, idêntica nas duas implementações:

```
fvm run  prog.fasm [--stats] [--trace]   monta e executa
fvm asm  prog.fasm -o prog.fbc           só monta
fvm exec prog.fbc  [--stats]             executa bytecode
fvm dis  prog.fasm | prog.fbc            desmonta
fvm version                              versão e opções de build
```

A interface ser byte a byte igual não é capricho: é o que permite a
`run_tests.sh`, `cross_compat.sh` e `run_bench.sh` receberem qualquer um dos
binários como argumento. Se a interface divergisse, cada implementação
precisaria do seu harness — e dois harnesses medem duas coisas diferentes.

## Arquitetura

```
  prog.fasm                      prog.fbc
      │                              │
      ▼                              ▼
  ┌────────┐   relocations     ┌───────────┐
  │montador│──────────────────▶│  Chunk    │   bytecode: opcode u8
  └────────┘  (patch de labels)│  code[]   │   + operando little-endian
      │                        └─────┬─────┘
      │  mesma tabela de opcodes     │
      │                              ▼
      │                        ┌───────────┐      ┌──────────────┐
      └───────────────────────▶ │ dispatch  │─────▶│  coletor     │
         (desmontador)          │           │      │ mark & sweep │
                               │ C: switch │      │              │
                               │ C: goto   │◀─────│ raízes = a   │
                               │ Rust:match│      │ pilha inteira│
                               └─────┬─────┘      └──────────────┘
                                     ▼
                            pilha de operandos
                         (locais = slots da pilha)
```

Três decisões estruturais, idênticas nas duas implementações:

1. **Uma única tabela de opcodes** serve ao montador e ao desmontador. Sem
   isso, os dois divergem na primeira instrução nova — é o bug clássico de
   toolchain caseiro, e é o que `cross_compat.sh` detectaria.
2. **Locais são slots da pilha de operandos.** Logo o conjunto de raízes do GC
   é a pilha inteira, e não existe uma segunda estrutura que alguém possa
   esquecer de percorrer.
3. **O corpo das instruções é escrito uma vez por linguagem**, e as variantes
   são escolhidas em tempo de compilação: em C, três macros
   (`VM_BEGIN`/`VM_CASE`/`VM_NEXT`) geram `switch` ou computed goto; em Rust,
   o módulo `stack.rs` troca a representação da pilha. Duas cópias do
   interpretador divergiriam na primeira correção de bug.

Conjunto de instruções, modelo de frames e formato do `.fbc`:
[docs/ISA.md](docs/ISA.md).

## `CALLI`: a instrução que o projeto P02 pediu

O P01 afirmava que o bytecode foi "desenhado para o P02 estender". O
[forge-lang](https://github.com/Brunowdgaster/forge-lang) chegou ao ponto de
precisar de **closures**, e a afirmação foi testada: quanto da VM precisa mudar?

**Resposta: uma instrução.**

```
CALLI <nargs u8>     -- chamada indireta: o destino vem dos dados
```

Uma closure é um array comum, `[endereço, capturados...]`, então o heap e o
coletor existentes bastam — inclusive para uma closure que capture a si mesma,
porque o mark & sweep já trata ciclos. A closure fica como **slot 0** do frame
e não é desempilhada, de modo que as capturas saem de `LOAD 0; PUSH i; AGET`,
tudo com instruções que já existiam. `RET` não mudou.

Para montar a closure faltava o endereço do código como valor. Em vez de um
segundo opcode, **`PUSH` passou a aceitar rótulo**, resolvido pelo montador
como imediato de 64 bits. Alocar a closure é `NEWARR` + `ASET`.

Custo total medido no diff: **~45 linhas somando as duas VMs**, mais 10 no
montador de cada uma. `CALLI` entrou no fim do enum (opcode 31), então todo
`.fbc` anterior continua válido byte a byte.

Dois casos de teste escritos à mão exercitam a instrução
(`tests/cases/closure.fasm` e `closure_dispatch.fasm`, este último escolhendo
entre duas closures numa tabela em tempo de execução), e a compatibilidade
cruzada subiu de 42 para 54 verificações — os dois montadores concordam byte a
byte sobre `CALLI` e sobre `PUSH <rótulo>`.

Do lado do compilador, o forge agora compila ordem superior, lambdas com
captura, composição e aplicação parcial encadeada. O coletor recicla closures
descartadas como qualquer outro objeto: num teste que aloca 5.000 delas, **2
coletas, 320 KB reciclados, e a closure ainda alcançável sobreviveu**.

## Os dez portes: C++, Zig, Nim, Odin, D, V, Ada, WebAssembly, Forth e Vala

Além das duas implementações de referência (C e Rust), o bytecode é executado
por **dez portes do núcleo mínimo**, em `ports/`. Eles recebem o `.fbc`
montado pelo C e produzem **saída byte a byte idêntica** nos 11 casos de
`tests/cases/`.

> **Esta seção dizia "os cinco portes: Nim, Odin, D, V e Ada" até o décimo
> entrar.** Cinco já era errado quando o C++ e o Zig chegaram, e a capa do
> repositório passou a subdeclarar o trabalho pela metade. É a mesma doença
> do rótulo da CI — contagem escrita à mão, conferida por ninguém — e a
> correção foi a mesma: o `ports/verifica.sh` agora **falha** se os números
> do rótulo divergirem do que ele roda.

```
bash ports/verifica.sh    # 11 casos × 10 portes
bash ports/vala/ciclo.sh  # o preço da contagem de referência, medido
bash ports/mede.sh        # linhas × compilação × execução × RSS
```

**São portes, declarados como tais**: executam, e não montam. Sem montador, sem
desmontador, sem `--stats`. O montador do C já é verificado byte a byte contra
o de Rust, e reescrevê-lo dez vezes mediria paciência, não a linguagem.

| impl | linhas | build | `fib` | RSS no `gc.fasm` | memória |
|---|---|---|---|---|---|
| **C** (ref.) | 1.299 | — | **11,1 ms** | 3.136 KiB | mark & sweep próprio |
| **Rust** (ref.) | 1.221 | — | 15,1 ms | **2.648 KiB** | arena + mark & sweep |
| **Nim** | **255** | **1,2 s** | 13,9 ms | 2.968 KiB | ORC (contagem de refs) |
| **Odin** | 439 | 8,1 s | 14,6 ms | 5.020 KiB | arena, não recicla |
| **D** | 479 | 11,1 s | 17,4 ms | 5.492 KiB | GC de rastreamento |
| **V** | 410 | 9,3 s | 21,2 ms | 8.696 KiB | arena, não recicla |
| **Ada** | 471 | 7,3 s | 15,9 ms | 12.028 KiB | arena, não recicla |

11 repetições alternadas, mínimo, duas execuções completas reproduzindo dentro
de 4%. `ports/README.md` tem o ensaio completo; três resultados valem o resumo
aqui.

### O Nim fez em 255 linhas, e errou do mesmo jeito que o C

A quinta parte das linhas do C, 25% mais lento. A razão é que `case object` e
ORC entregam, somados, a maior parte do que em C são 1.299 linhas.

E o porte em Nim errou **exatamente** o bug que a implementação em C teve:

```nim
template push(v: Value) =
  pilha[sp] = v      # ERRADO: sp é avaliado antes do pop() dentro de v
  inc sp
```

É o `vm->stack[vm->sp++] = (v)` de novo, porque **template de Nim substitui
texto, igual ao pré-processador do C**. A diferença: em C era comportamento
indefinido que o MSVC aceitou calado; em Nim a ordem é definida e o código
estava simplesmente errado. Nos dois casos, quem pegou foi teste.

### A restrição do V chegou ao desenho que o Rust escolheu

`type Value = i64 | &FvmArray` não compila: *"sum type cannot hold a reference
type"*. A saída foi um **handle** para uma arena — que é **o mesmo desenho de
`rust/src/gc.rs`**, onde o motivo era outro: o borrow checker não aceita grafo
de objetos com donos múltiplos.

Duas linguagens, duas restrições sem relação entre si, a mesma solução. E o
preço foi real: o V tem coletor, mas a arena mantém tudo alcançável pelo
índice, então ele não recicla nada.

### O D tem coletor e ficou agrupado com os que não têm

| | RSS no `gc.fasm` | estratégia |
|---|---|---|
| Rust, C, Nim | 2.648 – 3.136 KiB | reciclam durante o laço |
| **D** | **5.492 KiB** | **tem GC, e não reciclou durante o laço** |
| Odin, V, Ada | 5.020 – 12.028 KiB | não reciclam nunca |

O `gc.fasm` cria 20 mil arrays que ficam inalcançáveis **no `POP` seguinte**. O
ORC do Nim é contagem de referências e devolve ali; o mark & sweep do C dispara
por limiar e coleta **durante** o laço; o GC de rastreamento do D coleta quando
ele decide, e o `GC.collect()` do `OP_GC` só roda depois do pico.

A coluna não mede "tem coletor". Mede **quando** o coletor roda — e para lixo
em rajada, é essa a diferença que aparece no pico de memória.

### E os 11 casos não distinguem nada disso

Os sete passam em 9/9. O `gc.fasm` só confere que `42` é impresso; o
`gc_live.fasm` confere que um array alcançável sobrevive — e numa arena que
nunca libera, sobreviver é trivial.

Os casos verificam **semântica**, não reciclagem. A coluna de RSS existe porque
sem ela a tabela diria que as sete implementações são equivalentes, e elas não
são.

## Linguagens e ferramentas

| Ferramenta | Onde é usada | Por que ela, e não outra | Alternativa descartada |
|---|---|---|---|
| **C (C11)** | implementação de referência: VM, GC, montador, CLI | É a língua franca de interpretadores (CPython, Lua, Ruby MRI). Controle total de layout de memória, sem abstração entre o código e o que a CPU executa — pré-requisito para medir dispatch. E só C/C++ dão acesso a *computed goto*. | **C++** para a referência: RAII e templates ajudariam na ergonomia, mas acrescentariam decisões de abstração que confundiriam a medição. Entra como porte futuro. |
| **Computed goto** (extensão GNU) | variante de dispatch em `c/src/vm.c`, sob `-DFVM_USE_GOTO` | É a técnica que o projeto existe para medir: um salto indireto por opcode em vez de um compartilhado, o que dá ao preditor de saltos pares (opcode→próximo opcode) em vez de um único sítio. | **Threaded code** ou JIT: mais ganho, mas mudam a natureza do programa (passam a gerar código) e não isolam a pergunta do dispatch. |
| **Rust 2021 (sem `unsafe`)** | segunda implementação completa | Responde às perguntas 2 e 3: o custo da segurança em código indexado, e o que o ownership força num GC. Zero `unsafe` é a restrição que dá sentido à medição — com `unsafe`, o porte viraria "C com outra sintaxe". | **`Rc<RefCell<T>>`** para os objetos do heap: é contagem de referências, vaza ciclos (um array que contém a si mesmo nunca seria liberado) e põe contadores no caminho quente — exatamente o que o projeto quer evitar. |
| **Arena com handles** (`rust/src/gc.rs`) | representação dos objetos no Rust: `Value::Obj(usize)` indexa um `Vec` | Um grafo com ciclos e dono compartilhado não satisfaz o ownership; a arena resolve sem `unsafe`. E não é concessão: índices são menores que ponteiros, sobrevivem a realocação e permitem compactação — VMs de produção escolhem isso por conta própria. **O Rust empurrou para o design melhor.** | **Ponteiros crus com `unsafe`**: transcreveria o C e não mediria nada sobre Rust. |
| **CMake 3.16+** | build do C, opções `FVM_USE_GOTO` e `FVM_STATS` | Único sistema que cobre gcc, clang e MSVC com o mesmo arquivo — necessário porque o CI compila nos três. Cada variante de medição é uma `option()`, não um fork do código. | **Makefile puro**: exigiria um `Makefile.msvc` separado, e o Windows é um dos alvos. |
| **Cargo** | build, features e testes do Rust | As features (`stats`, `boxed-stack`) são o equivalente direto das `option()` do CMake, e `cargo test` roda os testes unitários sem nenhuma infraestrutura adicional. | — |
| **gcc 15.2** | build de referência no Linux, variante goto, `-Wall -Wextra -Wpedantic` | Achou dois bugs que o MSVC compilou calado, incluindo um comportamento indefinido real. É também o único dos dois que compila computed goto. | — |
| **MSVC 19.5** | build nativo Windows (`build.ps1`) | Compilar com dois compiladores independentes é revisão de código de graça, e garante que o projeto não depende de extensões GNU no caminho padrão. | — |
| **PowerShell** | `build.ps1`, `tests/run_tests.ps1` | Localiza o MSVC via `vswhere` e injeta o ambiente do `vcvars64.bat`, para que quem clona não precise abrir o "x64 Native Tools Prompt". | **.bat**: não consulta o `vswhere` e trata o resultado sem gambiarra. |
| **Bash** | `build.sh`, `run_tests.sh`, `cross_compat.sh`, `run_bench.sh` | O par POSIX dos scripts acima, e o que o CI Linux executa. O harness de benchmark precisa de ponto flutuante, daí `awk` embutido. | **Python** no benchmark: mais legível, mas acrescentaria dependência de runtime a um projeto cujo ponto é não ter nenhuma. |
| **GitHub Actions** | CI: gcc/clang × switch/goto, MSVC, cargo build/test, e o cross-compat | Roda a suíte nos dois compiladores de C, nas duas linguagens, a cada push. O job de benchmark mede mas **não** falha por regressão: a variância de runner compartilhado é grande demais para servir de *gate*. | — |
| **`.fasm` (DSL própria)** | linguagem de entrada dos testes e benchmarks | Escrever bytecode à mão em hexadecimal tornaria os testes ilegíveis. Com montador próprio, cada caso é um programa de 20 linhas que se lê. | **Gerar os testes de um front-end real**: é o projeto P02, que compila para este bytecode. |

## Decisões e trade-offs

### O que o Rust não tem: computed goto

A variante de computed goto **não é implementável em Rust estável e seguro**. Não há `goto`, não há como tomar o endereço de um rótulo, e o
despacho por chamada em cauda (`become`) depende de feature instável. A
alternativa idiomática é um `match`, que o compilador transforma na mesma
tabela de salto que o `switch` do C já usa.

Isso não é lacuna do porte, é **resultado**: quem precisa da técnica em Rust
escreve `unsafe` com uma tabela de ponteiros de função — e aí perde a
propriedade pela qual escolheu Rust. A comparação justa, portanto, é Rust
`match` contra C `switch`, e é a que as tabelas reportam.

E, depois da medição no runner, essa ausência importa menos do que parecia: a
técnica que falta ao Rust é a mesma que **perde 10 %** no hardware limpo.

### O que o Rust impôs: arena em vez de ponteiros

A versão em C encadeia objetos por ponteiro cru (`Obj *next`) e guarda um
`Obj *` dentro do `Value`. Em Rust isso exigiria `unsafe`: um grafo de objetos
com ciclos não satisfaz o modelo de ownership.

A saída foi uma arena — os objetos vivem num `Vec`, e `Value::Obj(id)` carrega
um índice. Consequências medidas e observadas:

- **Empatou no benchmark de alocação** (±5 % em duas máquinas, com a ordenação
  trocando entre elas): reciclar um slot é um `pop` numa lista de livres, contra
  `malloc`/`free` por objeto. Não supera o alocador do sistema — mas compensa
  inteiramente os 41 % que o Rust perde no dispatch, o que já é o resultado
  relevante.
- **Perdeu ergonomia**: `Value::Obj` não se auto-descreve. Imprimir um valor
  passa a exigir o heap em mão (`format_value(heap, v)`), enquanto em C
  `value_print(v)` desreferencia o ponteiro e se basta.
- **Trocou uma classe de bug por outra, menos grave**: um handle para slot
  liberado não é use-after-free, é um acesso a `None`, detectado. Mas se o
  slot tiver sido reutilizado, o handle antigo passa a ver o objeto novo
  (problema ABA). Aqui isso é impossível porque os únicos handles existentes
  estão na pilha, que é o conjunto de raízes — e isso está escrito no código,
  não presumido.

### Os dois bugs reais em C, e o que cada um ensinou

**1. `sizeof(VM)` > 1 MB na pilha nativa.** A primeira versão declarava
`VM vm;` como variável local. A struct tem 65.536 valores de 16 bytes mais
4.096 frames: ~1,1 MB. A thread principal do Windows tem 1 MB de pilha, então
**todos os 7 testes morriam com 0xC00000FD antes da primeira instrução**. Em
Linux, com 8 MB, teria passado — e o bug só apareceria na máquina de outra
pessoa. *Lição: o limite de pilha é a primeira coisa a verificar em qualquer
estrutura grande.* O porte em Rust tropeçaria no mesmo: `Box::new([_; N])`
materializa o array na pilha antes de mover para o heap, e por isso a pilha é
construída via `Vec` e convertida.

**2. Comportamento indefinido em `PUSH`.** O macro era
`vm->stack[vm->sp++] = (v)`. Quando `v` também lê `vm->sp` — exatamente o caso
de `PUSH(PEEK(0))` no `DUP` — o programa lê e modifica o mesmo objeto sem
ponto de sequência: UB. O MSVC compilou em silêncio e o teste passou por sorte
de ordem de avaliação; o gcc apontou com `-Wsequence-point`. *Lição: um segundo
compilador é uma segunda revisão de código, de graça.* **Em Rust esse bug não
é expressável**: a ordem de avaliação é definida, e o teste
`dup_nao_corrompe_a_pilha` existe para registrar isso.

### A hipótese que a medição refutou, e depois confirmou pequena

A pilha do Rust começou como `Vec<Value>`. Hipótese: um slice de tamanho fixo
com `sp` explícito — estrutura idêntica à do C — seria mais rápido, porque o
`Vec` pode realocar e obriga a reler o ponteiro base.

Primeira medição, em sessões diferentes: a versão `boxed` apareceu **30 % mais
lenta**. Segunda medição, lado a lado na mesma sessão: **5 % mais rápida**,
consistente em três rodadas.

O que estava errado era a primeira *comparação*, não a hipótese. Números de
sessões diferentes não são comparáveis nesta máquina. O efeito real existe mas
é pequeno, e a consequência de engenharia foi manter **as duas** atrás da mesma
interface (`rust/src/stack.rs`, feature `boxed-stack`), para que qualquer
pessoa reproduza a comparação numa sessão só.

### Mark & sweep, e não contagem de referências

Contagem de referências exigiria incrementar e decrementar contadores **no
caminho quente**, contaminando a medição que o projeto quer fazer. E vaza
ciclos. Mark & sweep coleta ciclos sem mecanismo extra e cabe em ~110 linhas.

O preço é pausa *stop-the-world* proporcional ao heap vivo. Para um projeto
cujo foco é dispatch, é o preço certo.

Nas duas implementações a marcação é **iterativa, com pilha explícita de
objetos gray**. A versão recursiva é mais curta e estava escrita primeiro; foi
trocada porque um array suficientemente aninhado estouraria a pilha nativa
durante a coleta — e um GC que quebra com dados do usuário não é um GC.

### `vm->sp` fica na memória, não em registrador (C)

Manter `sp` numa variável local é a otimização óbvia. Não foi feita porque o
GC precisa de `vm->sp` correto no momento de cada alocação, o que exigiria
sincronizar antes de todo `NEWARR` — fácil de escrever, fácil de esquecer ao
adicionar uma instrução, e o bug resultante (um objeto vivo coletado) é dos
mais difíceis que existem. Fica como otimização medida, não como padrão.

### Máquina de pilha, não de registradores

Uma VM de registradores executaria `fib(30)` com cerca de 40 % menos
instruções. Pilha foi escolhida porque o decodificador fica trivial e o
montador dispensa alocação de registradores, isolando o custo de dispatch. A
comparação pilha × registradores é um projeto por si.

### Contabilidade de bytes do GC deliberadamente "errada" no Rust

`rust/src/gc.rs` calcula bytes com a fórmula do layout C (`32 + len * 16`), não
com o `size_of` real das structs Rust. É intencional: com a mesma fórmula, as
duas implementações disparam coletas nos mesmos pontos, e os 1.831 ciclos
batem exatamente. Sem isso, o layout menor do Rust daria menos coletas e uma
vantagem que não teria nada a ver com desempenho.

## Limites conhecidos

- **Medir no CI tem limite estrutural.** O modelo de CPU do runner muda a cada
  execução (54 % de diferença de throughput entre duas), então o job serve para
  verificar que o harness roda, não para comparar commits. Comparação válida
  exige as versões rodando na mesma máquina e na mesma sessão — o que o
  `run_bench.sh` força, por receber vários binários e intercalar as execuções.
- **Portes pendentes.** C++, Zig, Assembly (x86-64, ARM64, RISC-V), Nim, Odin,
  D, V e Ada ainda não existem. Com C e Rust prontos, o projeto já responde às
  três perguntas; os demais ampliam a comparação, não a sustentam.
- **A comparação Rust × C não está exaurida.** Três otimizações plausíveis em
  Rust seguro não foram tentadas: `ip` como iterador em vez de índice,
  `chunks_exact` para operandos, e um enum de erro sem alocação em vez de
  `Result<_, String>`. Até isso ser feito, o número honesto é "esta
  implementação em Rust seguro contra esta em C", não "Rust contra C".
- **Smart App Control bloqueia o binário MSVC no Windows 11.** O `fvm.exe`
  compilado pelo MSVC é bloqueado (`Device Guard`, eventos CodeIntegrity
  3077/3118) em qualquer pasta, enquanto um hello-world do mesmo compilador e
  o binário Rust executam normalmente na mesma máquina. A hipótese é a
  heurística de reputação marcar o padrão de um interpretador — loop de
  dispatch com salto indireto sobre memória gravável — como semelhante a
  *packer* ou *shellcode*. Não há mecanismo de exclusão: as saídas são
  desligar o Smart App Control (irreversível sem redefinir o Windows),
  assinar o binário com certificado de reputação, ou compilar no WSL — foi o
  caminho adotado. **O `build.ps1` e o job MSVC do CI continuam válidos**: o
  bloqueio é da política local da máquina, não do código.
- **Sem tipos além de inteiro e array.** Nada de ponto flutuante, string ou
  dicionário. Closures existem, mas como convenção do compilador sobre arrays —
  a VM não tem um tipo de closure, e isso é deliberado: o `CALLI` valida o que
  precisa validar e nada mais.
- **Pilha de tamanho fixo** (65.536 valores, 4.096 frames). O estouro é
  detectado e reportado nas duas implementações, com teste para isso.
- **Sem JIT.** Deliberado: o projeto mede interpretação.
- **`gray_push` pode falhar silenciosamente sob exaustão de memória** na versão
  em C, durante a coleta: o objeto fica marcado mas seus filhos não são
  percorridos. Acontece só se o `realloc` da pilha de marcação falhar, e está
  anotado no código. A versão em Rust entraria em pânico no lugar — também
  não ideal, e também anotado.

## Roadmap

Em ordem de retorno esperado:

1. ~~**`perf stat`** contando ciclos e *branch misses*.~~ **Feito.** O `perf`
   funciona no WSL2 desta máquina; mediu que a hipótese do preditor estava
   errada e que a do custo de instruções estava certa. Falta rodá-lo **nos
   runners**, para ver se a inversão de sinal aparece nos contadores lá — VMs do
   Azure podem não expor a PMU, então é um teste, não uma promessa.
2. **Rust seguro otimizado**: `ip` como iterador, `chunks_exact`, erro sem
   alocação. Mede quanto da diferença era a linguagem e quanto era a escrita.
3. **Arena no C também**, para isolar "arena × malloc" de "C × Rust" no
   benchmark de alocação — hoje as duas variáveis estão confundidas, e é a
   única forma de saber qual delas explica o empate.
4. **Porte para Zig**, que tem `comptime` e alocadores explícitos — o terceiro
   ponto do triângulo entre controle manual e segurança garantida.
5. **Dispatch em Assembly** (x86-64 e ARM64) para o loop quente.
6. **NaN boxing** nas duas implementações: valores de 8 bytes em vez de 16.
7. **Superinstruções** para pares frequentes.
8. **Comparação com CPython, Lua e LuaJIT** na mesma máquina.

## Aprendizados

- **Três máquinas deram três respostas, e a conclusão principal caiu.** O ganho
  de 11,8 % do computed goto, medido com cuidado no notebook, virou −10,3 %
  num runner e +3,1 % em outro. A lição não é "meça mais": é que **um número de
  uma máquina só não é um resultado**, por mais caprichada que seja a
  metodologia. O que sobrou de sólido foi justamente o que reproduziu nas três.
- **Nem a máquina "limpa" serve de base por si.** Dois runners
  `ubuntu-latest` rodaram binários idênticos e deram 631,5 e 410,7 Mops/s — 54 %
  de diferença, porque o modelo de CPU muda a cada execução. Dispersão baixa
  *dentro* de uma execução não garante comparabilidade *entre* execuções, e
  confundir as duas coisas foi o erro da segunda versão deste README.
- **O CI mediu errado em silêncio.** O harness pulava binários ausentes sem
  reclamar, e a tabela saiu plausível com uma linha a menos. Hoje ele falha com
  erro. *Ferramenta de medição que degrada em silêncio é pior que ferramenta
  quebrada.*
- **O contador de hardware refutou a explicação que eu dava como provável.** A
  hipótese era preditor de saltos; a taxa de erro é 0,05 % nas duas variantes,
  ou seja, não havia nada a melhorar ali. A causa é contagem de instruções, e
  são **dois saltos por despacho** — o teste de faixa do opcode e o retorno ao
  topo do laço. Hipótese plausível, consistente com a literatura popular da
  área, e errada: só o contador resolveu.
- **Um segundo compilador encontrou um UB que a suíte de testes não pegou.**
  Testes verificam o que o código faz; o compilador verifica o que o código
  *significa*.
- **Benchmark errado é pior que nenhum.** Duas tabelas deste projeto afirmaram
  com confiança resultados que a medição seguinte derrubou: uma por ordem de
  execução, outra por comparar sessões diferentes. O que salvou foi reportar a
  dispersão junto com o número.
- **O mínimo é a estatística certa em máquina ruidosa, e isso é verificável:**
  o mínimo variou 0,3 % entre sessões enquanto o máximo variava 3×.
- **O borrow checker não impediu o GC, redirecionou o design** — para arena com
  handles, que empata com `malloc` e apaga a desvantagem do Rust nessa carga.
  Mas cobrou ergonomia em cada operação sobre objeto.
- **Zero `unsafe` tem preço mensurável** (~44 % no dispatch) e benefício
  mensurável (uma classe inteira de bug deixa de ser expressável). O valor do
  projeto é ter os dois números em vez de uma preferência.
- **O conjunto de raízes do GC é decisão de arquitetura, não de
  implementação.** Colocar os locais na pilha de operandos eliminou uma classe
  de bug antes de ela existir, nas duas linguagens.
- **Restrição de ambiente é conteúdo técnico.** O bloqueio do Smart App
  Control ensinou mais sobre política de integridade de código no Windows que
  qualquer tutorial.

## Estado atual

| Parte | Estado |
|---|---|
| VM em C (pilha, frames, 31 instruções) | ✅ completo |
| VM em Rust, zero `unsafe` | ✅ completo |
| Montador com relocations + desmontador (nas duas) | ✅ completo |
| GC mark & sweep iterativo (nas duas) | ✅ completo, contabilidade idêntica |
| Dispatch `switch` e computed goto (C) | ✅ ambos, mesmo corpo de código |
| `CALLI` (chamada indireta) + `PUSH <rótulo>` | ✅ nas duas VMs, pedido pelo P02 |
| Pilha `Vec` e `Box<[T]>` (Rust) | ✅ ambas, mesma interface |
| Suíte `.fasm` (11 casos, 2 de closure) | ✅ 11/11 em C (gcc e MSVC) e em Rust |
| Testes unitários do Rust | ✅ 9/9 |
| Compatibilidade cruzada de bytecode | ✅ 54/54 verificações |
| Harness de benchmark com dispersão | ✅ |
| CI (gcc/clang × switch/goto, MSVC, cargo, cross-compat, bench) | ✅ 9/9 jobs verdes |
| Portes C++, Zig, Assembly, Nim, Odin, D, V, Ada | ⬜ não iniciados |
| `perf`: contadores de hardware no notebook | ✅ mecanismo identificado nas duas comparações |
| `perf` nos runners do CI (para explicar a inversão entre CPUs) | ⬜ pendente, pode não haver PMU |
| Benchmark das 4 configurações em 3 CPUs | ✅ feito; o que reproduz e o que não está separado |

## Licença

MIT.
