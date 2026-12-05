# Portes do núcleo mínimo

**Oito linguagens** executando o mesmo bytecode que a implementação em C
produz, com saída verificada byte a byte — mais **três em Assembly**, que são
um subconjunto declarado e têm suíte própria.

```
bash ports/verifica.sh      # 11 casos × 10 portes, contra o .fbc do C
bash ports/vala/ciclo.sh    # o preço da contagem de referência, medido
bash ports/asm/verifica.sh  # o subconjunto inteiro, em 3 arquiteturas
bash ports/mede.sh          # linhas × compilação × execução × RSS
```

## O contrato, e por que ele é estreito de propósito

Um porte recebe um `.fbc` **montado pela implementação em C** e tem de imprimir
exatamente o que o `.expected` do caso diz. Nada mais:

| tem | não tem |
|---|---|
| decodificação do formato binário | montador |
| máquina de pilha, 32 opcodes | desmontador |
| frames, `CALL`, `CALLI`, closures | `--stats`, `--trace` |
| arrays no heap | coletor próprio (ver abaixo) |

**Por que o montador não entra:** o montador do C já é verificado byte a byte
contra o de Rust por `tests/cross_compat.sh`. Reescrevê-lo em cinco linguagens
mediria paciência, não a linguagem. O que o porte demonstra é a **execução** —
decodificação binária, semântica de pilha e de frame, e gestão de memória.

**O contrato é mais severo do que parece.** O `.fbc` tem little-endian
explícito, operandos de 1, 4 e 8 bytes e endereços absolutos. Errar o sinal de
um `i32`, a ordem de um byte ou a base de um frame falha em um caso específico,
e o caso aponta onde.

> Estes são **portes**, declarados como tais, não implementações de referência.
> As de referência são o C e o Rust, na raiz do repositório, e só elas têm
> montador, coletor próprio e instrumentação.

### Vala — o coletor desapareceu e **nem o tipo aparece**

Este diretório existe para comparar **modelos de memória** no mesmo problema, e
o Vala acrescenta o ponto que faltava: **contagem de referência da
linguagem**.

| porte | o que gerencia a memória |
|---|---|
| C | `malloc` e um mark & sweep de ~200 linhas, à mão |
| Rust | o verificador de empréstimo, em compilação |
| **C++** | `std::shared_ptr` — contagem de referência **de biblioteca** |
| **Vala** | contagem de referência **da linguagem**, sem tipo no uso |
| Nim | o ORC, que **coleta ciclos** |
| Zig, Odin | alocador explícito passado como argumento |
| D | coletor de lixo tradicional |
| V | handle + arena, imposto pelo tipo-soma |
| Ada | pool nomeado |

A diferença com o C++ é **real, e não de grau**: lá, `Value` guarda um
`std::shared_ptr<Array>` e a contagem está **escrita no tipo**. Aqui não existe
tipo de ponteiro inteligente nenhum no arquivo — o modelo de memória inteiro
desta VM está na palavra `class` da linha que declara `Arr`.

#### A pergunta que decidiu o porte, medida antes de escrevê-lo

Uma VM guarda valores numa **pilha**, e aqui a pilha é um array de `struct`. Se
a cópia de uma struct dentro de um array **não** contasse a referência, a pilha
viraria ponteiro solto. Medido com um contador no construtor e no destrutor:

```
objeto criado num escopo, a única referência sobrevivente sendo
a struct dentro do array global:

  vivos após sair do escopo:        1     <- a struct contou a referência
  ainda legível? id=7 itens[0]=99         <- não é memória liberada
  vivos após sobrescrever o slot:   0     <- sobrescrever liberou

duas referências no array, soltas uma a uma:
  vivos com duas refs: 1  ->  solta uma: 1  ->  solta a outra: 0
```

#### E o que ele **não** resolve, medido e não descrito

Contagem de referência pura **não coleta ciclos**, e a ISA desta VM define
closure como **array comum** — então uma closure que capture a si mesma *é* um
ciclo. `bash ports/vala/ciclo.sh` roda duas entradas que diferem por **uma
instrução** (`ports/vala/ciclo.fasm` guarda o próprio array no item 0;
`sem_ciclo.fasm` guarda o inteiro `7`), com as mesmas 25 instruções e as mesmas
200.000 alocações:

| implementação | com ciclo | sem ciclo | fator |
|---|---|---|---|
| **Vala** (refcount) | **22,2 MB** | 3,7 MB | **6,0×** |
| C (mark & sweep) | 3,3 MB | 3,3 MB | 1,0× |

As duas entradas dão **a mesma saída**, então a diferença não é de trabalho: é
vazamento. Mesma situação do porte em C++ com `shared_ptr`, e **diferente** do
ORC do Nim.

O script falha nos **dois** sentidos: se o Vala não vazar, a ressalva acima
está errada; se o C vazar, o contraste medido não existe.

#### `OP_GC` é um no-op, e isso é verificável

Não existe coleta a forçar: a liberação acontece na última solta de referência,
não num instante escolhido pelo programa. Em C, remover a chamada de coleta
quebra o `gc.fasm`. Aqui o opcode é lido, validado e descartado — e o
`gc_live.fasm` continua passando, porque ele mede **sobrevivência do que é
alcançável**, não o ato de coletar.

#### A vantagem injusta: este porte compila para C

A ISA avisa que errar o sinal de uma divisão falha num caso específico, e os
casos `sinais` e `naocobertos` existem para pegar isso. O Vala gera C e deixa
`/` e `%` para o compilador C:

```
-7 / 2 = -3      (trunca para zero, como C)
-7 % 2 = -1      (resto com o sinal do dividendo)
```

Então este porte acerta os casos de sinal **por construção**, não por mérito —
e vale dizê-lo, porque o portfólio tem a medição de que o Algol 68 dá
`-7 MOD 2 = 1` (não-negativo) e o Modula-2 dá `-1`. Um porte que compila para C
não pode discordar do C.

#### Duas regras do Vala que o compilador não explica

**`base` é palavra reservada.** O campo que guarda a base do frame chamava-se
`base`, e o valac o resolveu como a referência à classe base. Os doze erros que
isso produziu nunca dizem a causa:

```
error: Relational operation not supported for types `int' and `GLib.Object'
error: unsupported lvalue in assignment
error: Invalid type for member `base_ant'
```

Nenhum deles é "`base` é reservada". O campo virou `frame_base`, e os doze
desapareceram de uma vez.

**Nome de tipo com menos de três caracteres é recusado:**

```
error: Enum name `Op' is too short
error: Class name `VM' is too short
```

O valac deriva símbolos C a partir do nome do tipo (`op_get_type`, e o corte
entre namespace e tipo), e nomes de duas letras não lhe dão espaço. `Op` virou
`Opcode` e `VM` virou `Maquina`. Esta é a única regra deste porte que não vem
de modelo de memória nem de semântica — vem de o Vala ser, no fim, **um gerador
de C**.

### C++ — o coletor desapareceu, e não virou outro coletor

Em C, um array da VM entra numa lista encadeada de objetos vivos e o `OP_GC`
percorre a pilha marcando o que alcança: são ~200 linhas.

Aqui, `Value` guarda um `std::shared_ptr<Array>`, e a contagem de referências
é feita pelo compilador nos lugares em que o C precisava de código.

**E a diferença com o Nim é real:** o ORC do Nim coleta ciclos; `shared_ptr`
**não**. Uma closure que capture a si mesma vaza no porte em C++. O
`gc_live.fasm` passa porque não constrói ciclo — e dizer isso é mais honesto
que anunciar "o C++ também resolveu".

`std::variant<int64_t, ArrayPtr>` faz o acesso errado lançar
`bad_variant_access`. Não é tão forte quanto o `case object` do Nim, que
recusa em compilação, e é muito mais forte que a união do C.

#### O frame raiz, e as 4 falhas que ele causou

A primeira versão deste porte falhou em **4 dos 9 casos** — `closure`,
`closure_dispatch`, `fib` e `locals`, exatamente os que usam `CALL`. O sintoma
era **saída vazia com retorno zero**.

A causa estava no `vm_run` do C, e não no ISA:

```c
/* Frame raiz: faz com que LOAD/STORE e RET funcionem no nível de topo sem
 * nenhum caso especial no loop quente. */
vm->frames[0].base = 0;
vm->fp = 1;
```

Começando com `fp = 0`, o primeiro `RET` decrementava para zero, caía no ramo
*"RET no frame raiz encerra o programa"*, e terminava antes do `PRINT` que
vinha depois da chamada.

> **Nada no bytecode nem no `docs/ISA.md` menciona esse frame.** Ele é uma
> decisão de implementação que o contrato do porte herda, e descobri-la exigiu
> ler o laço quente do C. É o que este README chama de "contrato mais severo
> do que parece".

### Zig — o alocador na assinatura, e `comptime`

Em C, `malloc` é global e invisível no tipo. Em C++, `shared_ptr` esconde a
alocação. Em Nim, o ORC decide sozinho.

Em Zig, **toda função que aloca recebe um `Allocator`**. Não é cerimônia: é a
resposta para *"quem é dono disto?"* escrita na assinatura, no lugar em que o
C deixa para a documentação.

A consequência: este porte usa uma **arena**, e a liberação é uma linha no
fim. Nenhum array é liberado individualmente — todos morrem juntos.

**E isso é uma decisão, não uma omissão.** O `OP_GC` aqui não coleta; a arena
só cresce. Para os 9 casos basta, e para um programa longo não bastaria.

E `comptime` resolve um problema que o C resolve com array escrito à mão: a
tabela de larguras de operando é **derivada do enum em compilação**, e um
opcode novo sem largura declarada é erro de compilação. Ela alimenta
`validaPrograma`, que percorre o bytecode antes de executar — algo que a
implementação em C **não** faz: lá, um `.fbc` truncado só falha quando o `ip`
passa do fim, possivelmente depois de já ter impresso.

### Assembly — o despacho, e só ele

Os três portes em `ports/asm/` são um **subconjunto declarado**: pilha,
aritmética, comparação, saltos, locais e `PRINT`. Sem heap, sem frames, sem
closures.

O plano do projeto é explícito sobre o porquê: *"Assembly entra no dispatch
loop com medição"*. O subconjunto inteiro é o que **isola o custo do
despacho** — os opcodes de heap passariam por alocador, e a medição mediria o
alocador.

Eles têm suíte própria (`ports/asm/verifica.sh`) porque `ports/verifica.sh`
exige 9/9. Baixar aquela exigência para "os casos que cada porte suportar"
destruiria o que ela garante.

E a suíte verifica **as duas direções**: nos casos suportados a saída é a do
C, byte a byte; nos demais o porte **falha alto**, com código 70. A segunda
importa tanto quanto a primeira — um porte que ignorasse `NEWARR` imprimiria
números errados em silêncio.

#### Sem libc, e por quê

O ponto de entrada é `_start`, e `open`/`read`/`write`/`exit` são `syscall`
direto. A conversão de inteiro para decimal está escrita à mão.

Não é purismo: com libc, o `printf` de um `PRINT` custaria mais que centenas
de despachos, e a medição mediria a libc.

#### O segfault que ensinou o que uma convenção de chamada é

O `control.fasm` deu **segmentation fault** na primeira versão do x86-64.

A causa: `op_jnz` e `op_store` leem o operando para `eax` e **só depois**
chamam `checa1` — que usava `rax` como temporário e sobrescrevia o destino do
salto.

> Em C, o compilador conhece a convenção de chamada e salva o que precisa. Em
> Assembly **não há convenção que proteja nada: quem escreve É a convenção.**
> Um registrador compartilhado entre duas rotinas que nunca se leem é um
> acoplamento invisível.

A correção é `r11`, escolhido por ser *caller-saved* na ABI System V e não ser
usado por nenhum opcode do arquivo — e a escolha está documentada porque ela é
a única coisa que impede o bug de voltar.

### As três arquiteturas, e o que cada conjunto de instruções escolheu

Os três arquivos fazem a mesma coisa, e comparar linha a linha é mais
informativo que qualquer texto sobre RISC e CISC.

#### A comparação `a < b`, que é a tese de cada arquitetura em três linhas

| | instruções | como |
|---|---|---|
| **x86-64** | 3 | `cmp` escreve FLAGS; `setcc` põe 0/1 num **byte**; `movzx` estende |
| **ARM64** | 2 | `cmp` escreve NZCV; `cset` põe 0/1 no registrador **inteiro** |
| **RISC-V** | **1** | `slt` compara **e** escreve 0/1 — não há registrador de condição |

E o preço do RISC-V aparece em `<=` e `>=`, que **não têm instrução**: são
`slt` com os operandos trocados mais um `xori` para inverter. Ter menos
instruções e pagar nos casos derivados é a tese da arquitetura, e ela fica
visível em seis linhas de `op_le` e `op_ge`.

#### O laço de despacho

| | instruções | o que falta |
|---|---|---|
| **x86-64** | 4 | — |
| **ARM64** | 5 | o salto indireto não aceita índice escalado na mesma instrução |
| **RISC-V** | 6 | **não há pós-indexação**: ler o byte e avançar o `ip` são duas instruções |

`ldrb w9, [x19], #1` do ARM64 lê **e** incrementa. No RISC-V são `lbu` e
`addi`, porque carregar e modificar o ponteiro são operações distintas e a
arquitetura não as funde.

#### Três diferenças de sistema, não de instrução

**Não existe `open` no ARM64 nem no RISC-V.** As duas usam a tabela "genérica"
de syscalls, definida depois da limpeza, e só têm `openat(AT_FDCWD, ...)`. O
x86-64 carrega a tabela histórica e tem as duas.

**O endereço de um rótulo custa duas instruções** nas duas arquiteturas de
largura fixa: `adrp`+`add` no ARM64, `auipc`+`addi` no RISC-V (que o montador
esconde atrás de `la`). O x86-64 resolve com `lea reg, [rip + rotulo]`.

**O módulo só existe no RISC-V.** O `rem` vem no mesmo conjunto base da
multiplicação. No ARM64 é `sdiv` seguido de `msub` — `resto = a - (a/b)*b`. No
x86-64, `idiv` entrega quociente e resto em dois registradores de uma vez,
que é o extremo oposto do mesmo problema.

#### E a disciplina de registradores passou a ser escrita antes

O porte x86-64 deu **segmentation fault** porque `checa1` usava `rax`, que era
onde `op_jnz` guardava o destino do salto.

Os portes ARM64 e RISC-V foram escritos com o mapa de registradores no topo do
arquivo — qual registrador é o `ip`, qual é o `sp`, e **qual é reservado às
rotinas auxiliares**. Os dois passaram nos quatro testes na primeira
montagem.

> A diferença entre os três arquivos não é de habilidade: é de **ter declarado
> a convenção antes de escrever o código que depende dela.** Em Assembly não há
> compilador para fazer isso, e foi o segfault que ensinou.

## O que cada linguagem deu, e o que cobrou

### Nim — e o mesmo bug que o C teve

O `case object` do Nim é a tag e a união numa declaração só, com o compilador
recusando o acesso ao campo errado. Em C a mesma estrutura é mantida por
convenção.

O **ORC** cuidou da memória: `gc_live.fasm` guarda 100 arrays vivos dentro de
outro e exige que sobrevivam a uma coleta. O que em C custa um mark & sweep com
pilha cinza explícita, aqui é não fazer nada.

Mas o porte em Nim errou primeiro, e errou **do mesmo jeito que o C**:

```nim
template push(v: Value) =
  pilha[sp] = v      # ERRADO
  inc sp
```

Com `push intVal(vetor(pop()).items.len)` no `ALEN`, o `sp` do lado esquerdo é
avaliado **antes** do `pop()` do lado direito, que decrementa `sp`. O valor vai
para o índice velho, o array continua no topo, e o `PRINT` imprime o array em
vez do tamanho.

É literalmente o bug que a implementação em C teve no macro `PUSH`
(`vm->stack[vm->sp++] = (v)` com `v` lendo `sp`) — porque **template de Nim
substitui texto, igual ao pré-processador do C**.

A diferença: em C era **comportamento indefinido**, o MSVC aceitou calado e só
o gcc com `-Wsequence-point` reclamou. Em Nim a ordem é definida e o código
estava simplesmente errado. Nenhum dos dois compiladores impediu de escrever;
nos dois casos foi **teste** que pegou.

### D — exaustividade que recusa o atalho

`SumType` de `std.sumtype` com `match` que **não compila** se faltar um caso —
a mesma garantia que o Gleam dá no p03-otp-mesh, numa linguagem de sistemas.

E o `final switch` do D fez o que promete: recusou o bloco interno que trata só
o subconjunto aritmético dos opcodes, exigindo um `switch` com `default`
explícito. Reclamação correta.

`littleEndianToNative` resolve a decodificação com o endianness **no nome da
função**; em C são três funções escritas à mão. O GC do runtime cuidou dos
arrays.

### V — a restrição que mudou o desenho

A declaração óbvia não compila:

```
type Value = i64 | &FvmArray
→ error: sum type cannot hold a reference type
```

Tipo-soma em V não aceita referência. E um array da VM **tem** de ser
compartilhado, senão `ASET` mutaria uma cópia.

A saída foi um **handle**: um índice para uma arena dentro da VM. E o
interessante é onde isso chegou — **é exatamente o desenho que a implementação
em Rust deste projeto usa** (`rust/src/gc.rs`), onde o motivo foi outro: o
borrow checker não aceita grafo de objetos com donos múltiplos. Duas
linguagens, duas restrições diferentes, a mesma solução.

O custo foi real: o V **tem** coletor, mas a arena mantém toda array alcançável
pelo índice, então o coletor não tem o que recolher. **Este porte não recicla
memória** — a vantagem que Nim e D tiveram, o V perdeu por uma limitação do
sistema de tipos.

Também apareceu um bug de geração de código: `Value(-n)` faz o V emitir
`&-n` em C, e o `cc` recusa com *"lvalue required as unary '&' operand"*. O
compilador do V aceita; a falha só aparece no backend. Resolvido com um
temporário.

### Odin — o alocador como parâmetro do programa

`union { i64, ^FvmArray }` é uma linha, com tag do compilador e `switch v in
valor` dando acesso só à variante certa. E, diferente do V, **aceita
ponteiro** — então aqui não foi preciso o desenho de handle.

O que distingue o Odin é o `context.allocator`: a decisão de memória do
programa fica em **uma linha no `main`**, não espalhada por cada `malloc` como
em C. Aqui ela é uma `virtual.Arena`.

Odin não tem coletor, e a linguagem não finge que tem. A arena só cresce.

`endian.get_u32` devolve `(valor, ok)` — o `ok` obriga a tratar buffer curto,
que em C é um `memcpy` lendo fora dos limites em silêncio.

### Ada — faixas verificadas no ponto do erro

```ada
subtype Stack_Index is Natural range 0 .. Stack_Max - 1;
```

Não é documentação: é verificação. Índice fora da faixa levanta
`Constraint_Error` **no ponto do erro**, não 200 linhas depois.

Isso importa porque é exatamente a classe de erro que derrubou o porte em Nim.
O tipo não impede aquele bug específico, mas transforma erro de índice em falha
localizada em vez de valor errado silencioso. O `main` captura
`Constraint_Error` separadamente de `Vm_Error` justamente para distinguir "o
bytecode está errado" de "o porte está errado".

`Unchecked_Conversion` é **explícito e nomeado**: reinterpretar 8 bytes como
`Integer_64` exige instanciar a conversão e dar nome a ela. Em C é um cast que
passa desapercebido.

Ada também não tem coletor. Mesma arena, mesma consequência.

## O limite dos casos, medido

> Esta seção dizia **"os 9 casos"** e **"os cinco portes"** enquanto a suíte
> tinha 10 casos e 8 portes, e depois 11 e 10. Números em prosa envelhecem
> sozinhos — os de agora estão aqui porque a tabela logo acima é gerada do
> `ports/verifica.sh`, que imprime os dois. Se divergirem, a contradição fica
> no mesmo arquivo.

Os dez portes passam em **11/11**. E isso não distingue quem recicla memória de
quem nunca libera nada:

* `gc.fasm` cria 20 mil arrays descartados e só confere que `42` é impresso;
* `gc_live.fasm` confere que um array alcançável sobrevive — e numa arena que
  nunca libera, sobreviver é **trivial**.

Os casos verificam **semântica**, não reciclagem. Um porte com coletor perfeito
e um porte sem coletor nenhum são indistinguíveis por eles.

É por isso que `ports/mede.sh` tem uma coluna de **RSS máximo no `gc.fasm`**:
ela mede o que os testes não medem, e é a única evidência de que as três
estratégias de memória da tabela abaixo são de fato diferentes.

| porte | memória | recicla? |
|---|---|---|
| C (referência) | mark & sweep próprio, pilha cinza explícita | sim |
| Rust (referência) | arena com handles + mark & sweep | sim |
| Nim | ORC do runtime | sim |
| D | GC do runtime | sim |
| V | arena (imposta pelo tipo-soma) | **não** |
| Odin | `virtual.Arena` explícita | **não** |
| Ada | arena em `Vector` | **não** |
| C++ | `shared_ptr` | sim, **menos ciclos** |
| Zig | alocador explícito na assinatura | **não** |
| WebAssembly | arena na memória linear | **não** |
| Forth | arena de `ALLOCATE` | **não** |

## A tabela comparativa

Gerada por `bash ports/mede.sh`. Os números de tempo valem **apenas** para
comparação entre os portes, na mesma máquina e na mesma execução — nunca entre
sessões, e nunca contra outra máquina. `docs/BENCH.md` explica por que essa
restrição não é formalidade: neste repositório, dois runners idênticos do
GitHub deram 631 e 411 Mops/s na mesma medição.

Medido em Intel i5-8250U, WSL2, 11 repetições alternadas, mínimo. **Duas
execuções completas**: os mínimos reproduziram dentro de 4%.

<!-- lint-medicao: ignorar — o método está na linha acima da tabela ("11
     repetições alternadas, mínimo", e duas execuções completas dentro de 4%).
     O lint procura o marcador no PARÁGRAFO, e uma linha de tabela é parágrafo
     próprio — então ele não o alcança. É falso positivo da heurística, e a
     dispensa é explícita em vez de silenciosa. -->

| impl | linhas | build | `fib` | RSS no `gc.fasm` | memória |
|---|---|---|---|---|---|
| **C** (ref.) | 1.299 | — | **11,1 ms** | 3.136 KiB | mark & sweep próprio |
| **Rust** (ref.) | 1.221 | — | 15,1 ms | **2.648 KiB** | arena + mark & sweep |
| **Nim** | **255** | **1,2 s** | 13,9 ms | 2.968 KiB | ORC (contagem de referências) |
| **Odin** | 439 | 8,1 s | 14,6 ms | 5.020 KiB | arena, não recicla |
| **D** | 479 | 11,1 s | 17,4 ms | 5.492 KiB | GC de rastreamento |
| **V** | 410 | 9,3 s | 21,2 ms | 8.696 KiB | arena, não recicla |
| **Ada** | 471 | 7,3 s | 15,9 ms | 12.028 KiB | arena, não recicla |

### O que a tabela diz

**O C continua o mais rápido**, e os portes ficam entre 1,25x e 1,9x dele. Para
~400 linhas cada, sem otimização de despacho e sem o `computed goto` que a
implementação em C tem, é um resultado melhor do que eu esperava.

**O Nim fez em 255 linhas** — a quinta parte do C — e ficou 25% mais lento. É a
melhor relação entre esforço e resultado das cinco, e a razão é o `case object`
mais o ORC: os dois pedaços que em C são, somados, a maior parte das 1.299
linhas.

<!-- lint-medicao: ignorar — os mesmos números da tabela acima, com o método
     declarado ali: 11 repetições alternadas, mínimo. -->

**O custo de iterar varia 9x.** Nim compila em 1,2 s; D em 11,1 s. Isso não
aparece em benchmark de execução e é o número que mais afeta escrever o código:
cada erro de digitação custa 1,2 s em Nim e 11 s em D.

### O achado que eu não esperava: D tem coletor e ficou com os que não têm

Olhe a coluna de RSS agrupada:

| | RSS | estratégia |
|---|---|---|
| Rust, C, Nim | 2.648 – 3.136 KiB | reciclam durante o laço |
| **D** | **5.492 KiB** | **tem GC, e não reciclou durante o laço** |
| Odin, V, Ada | 5.020 – 12.028 KiB | não reciclam nunca |

O D tem um coletor de rastreamento de verdade, e `OP_GC` chama `GC.collect()`.
Ainda assim o pico de RSS dele ficou na faixa dos portes **sem** coletor, 1,8x
acima do Nim.

A explicação está na diferença entre as duas estratégias, e o `gc.fasm` é o
teste que a expõe: ele cria 20 mil arrays que ficam inalcançáveis
**imediatamente após o `POP`**.

* o **ORC do Nim** é contagem de referências: o contador chega a zero no `POP`
  e a memória volta ali, então o pico nunca cresce;
* o **mark & sweep do C** dispara por limiar de bytes alocados, então ele
  coleta **durante** o laço e o pico fica em 3,1 MiB;
* o **GC de rastreamento do D** coleta quando ele decide. O `GC.collect()` do
  `OP_GC` só roda no fim, depois do pico já ter acontecido.

Ou seja: a coluna não mede "tem coletor ou não". Mede **quando** o coletor
roda — e, para um programa que gera lixo em rajada, essa é a diferença que
aparece no pico de memória do processo.

Nenhum dos 9 casos de teste distingue isso. Todos os sete passam.


### Por que a medição espera a máquina estar ociosa

Um jogo rodando em outra janela contamina qualquer número de tempo — por
disputa de núcleo e, principalmente, por *throttling* térmico, que persiste
minutos depois de o jogo fechar.

O script alterna os portes a cada repetição, então carga de fundo
aproximadamente constante atinge todos igualmente e a **comparação** sobrevive
mesmo com os absolutos inflados. A coluna de dispersão é o detector: acima de
~15%, o número serve de ordem de grandeza e não de comparação fina.

Isto está escrito aqui porque aconteceu durante o desenvolvimento, e a primeira
execução foi descartada por isso.

## O nono porte: WebAssembly escrito à mão

[`ports/wasm/fvm.wat`](wasm/fvm.wat) — 557 linhas de WAT, montadas em **2 954
bytes** de `.wasm` por `wat2wasm`. **10/10** nos dez casos, na primeira
execução.

### A divisão entre o módulo e o host, que é a decisão do porte

WebAssembly não tem entrada e saída. Então havia uma escolha de quanto deixar
para o JavaScript, e ela decide se o porte mede WebAssembly ou mede node:

| | faz |
|---|---|
| [`roda.mjs`](wasm/roda.mjs) (37 linhas) | lê o arquivo, copia os bytes para a memória linear, escreve o buffer de saída no stdout |
| [`fvm.wat`](wasm/fvm.wat) | **todo o resto** |

"Todo o resto" inclui conferir o magic `FVM1`, decodificar o cabeçalho,
despachar os 32 opcodes, a pilha de valores, os frames, a arena de arrays —
**e a formatação decimal dos inteiros e dos arrays**. O host não sabe o que é
um opcode nem como se imprime um `i64`.

### Três coisas que a linguagem deu, e uma que cobrou

**A memória linear é little-endian por especificação.** O `.fbc` tem operandos
little-endian de 1, 4 e 8 bytes, e aqui lê-los é um `i64.load` — sem montar
byte por byte. Os portes em Assembly ganharam isso do *processador*; este
ganha da *especificação*, o que é uma garantia mais forte: valeria igual num
host big-endian.

**A memória linear começa zerada, também por especificação.** `NEWARR` cria
`n` zeros, e o laço que zera os itens é redundante hoje. Ele ficou porque a
arena nunca reusa memória — e é exatamente essa propriedade que um coletor de
verdade quebraria. A redundância custa um laço e remove a dúvida.

**Recursão é só uma chamada.** `value_print` do C é recursiva porque um array
pode conter arrays; `$esc_val` também é, e não houve nada a resolver.

**E o que cobrou: WebAssembly não tem `switch`.** A única ramificação de
várias vias é `br_table`, que salta para o **fim** de um bloco rotulado. Um
despacho de 32 opcodes exige blocos aninhados, e o aninhamento tem de estar na
ordem **inversa** dos tratadores.

É a mesma armadilha que o C declara no comentário da tabela de `goto` —
*"A ordem desta tabela TEM de seguir o enum Op"* — com uma diferença que
importa: em C a tabela é uma **lista plana** de 32 rótulos, que se lê de uma
vez. Aqui a ordem está codificada no **aninhamento**. Errar um nível não é erro
de sintaxe: o `wat2wasm` aceita, e o opcode executa o tratador do vizinho.

Duas coisas reduzem o risco, e nenhuma delas é cuidado:

1. cada rótulo carrega o número do opcode (`$h20_load`), então a ordem é
   conferível a olho contra o enum;
2. **`br_table` aceita o mesmo rótulo repetido.** Os cinco aritméticos (5..9) e
   as seis comparações (11..16) vão cada grupo para um tratador só, com um
   `br_table` interno. São 11 blocos que não existem — e 11 lugares onde a
   ordem não pode ser errada. Sobraram 24 blocos em vez de 33.

### O que o `wat2wasm` valida, e o que não

Valida tipos de pilha, aridade de cada instrução e alvos de salto — recusou o
arquivo até estar certo. Não valida a ordem do aninhamento: isso é semântica,
não tipagem.

E recusou uma coisa que vale registrar: **identificador em WAT não aceita
acento.** `$põe` é erro de sintaxe (`unexpected char`); comentários com acento
passam. A mensagem aponta a coluna exata, o que a torna uma das boas.

## O décimo caso, e os cinco portes que ele reprovou

Contei os mnemônicos dos nove `.fasm` e comparei com o enum `Op`:

| opcodes no ISA | exercitados pelos 9 casos | nunca exercitados |
|---|---|---|
| 32 | 29 | **`SWAP`, `LE`, `NE`** |

Três instruções que **nenhum dos nove portes** tinha verificadas. O achado não
veio de desconfiar de um porte: veio de notar que *"os portes concordam"* e
*"o conjunto de casos exercita o que diz exercitar"* são duas afirmações
diferentes, e só a primeira estava medida.

[`tests/cases/naocobertos.fasm`](../tests/cases/naocobertos.fasm) fecha o
conjunto. A saída esperada foi escrita **à mão a partir do ISA**, não gerada
pelo C — e só então comparada com o C, que concordou. Gerar o esperado pelo C
teria medido concordância, não correção.

### O resultado: cinco portes falharam

| porte | antes | motivo |
|---|---|---|
| C, C++, Zig, Rust, **WebAssembly** | ✅ | tratam `EQ`/`NE` separado, com identidade |
| **Nim, Odin, D, V, Ada** | ❌ | `EQ`/`NE` passavam pelo coercitor para inteiro |

Os cinco agrupavam `EQ` e `NE` com os aritméticos e chamavam o coercitor
(`inteiro`, `comoInteiro`, `Inteiro`), que **recusa array**. Comparar dois
objetos dava `erro de execucao: esperava inteiro, veio array`, onde o ISA diz
que objetos comparam **por identidade**.

O defeito esteve lá desde o primeiro dia e passou por toda a suite — porque
nenhum dos nove casos comparava dois objetos. Está corrigido nos cinco, e os
nove portes agora dão **10/10**.

### O que cada linguagem cobrou na correção

| | o que a correção exigiu |
|---|---|
| **Nim** | direto: `case object` com `.kind`, e `==` em `ref` já é identidade |
| **Ada** | um `declare ... begin ... end` para dois temporários; o registro variante dá `.Kind`, `.I`, `.H` |
| **V** | `if va is i64 { if vb is i64 { ... } }` — o `is` de V faz *smart cast*, mas **não** através de `&&`, então os dois `if` são aninhados |
| **Odin** | o `switch` interno lista todos os membros do enum de propósito; `.Eq` e `.Ne` passaram para a lista dos não-binários, e a exaustividade ficou intacta |
| **D** | **dois `match` aninhados não compilam.** Duas causas: `const(Value)` não converte para `Value` (o `SumType` guarda referência de classe — indireção mutável), e o `match` de dentro, dentro de um lambda do `match` de fora, falha a instanciação exaustiva. O erro aponta para `sumtype.d`, não para a linha. A saída foi **achatar**: extrair `(etiqueta, carga)` de cada valor com um `match` cada e comparar os pares |

E um erro meu, no D, que o harness pegou: pus o `case` novo **entre**
`case Op.ge:` e o corpo do grupo. Em C e em D, um `case` ali **rouba o corpo
por fall-through** — `ADD` até `GE` passaram a executar o código de
identidade, e o porte caiu de 9/10 para **1/10**, imprimindo `1` em tudo. O
bloco foi para antes do grupo.

## O décimo porte: Forth, e a sonda que o salvou

[`ports/forth/fvm.fs`](forth/fvm.fs) — 358 linhas de gforth. **11/11**.

A Forge VM **é** uma máquina de pilha. Forth **é** uma linguagem de pilha.
Este é o único porte em que a linguagem anfitriã tem a mesma forma que a
hospedada, e a pergunta é se isso ajuda.

### A resposta: menos do que parece

**A pilha do Forth não pode ser a pilha da VM.** Os valores da VM são
*etiquetados* — inteiro ou objeto — e a pilha do Forth guarda células cruas.
Então a pilha da VM é um vetor em memória, exatamente como nos outros nove
portes. A semelhança de forma não vira economia.

O que Forth deu de verdade foi o **despacho**:

```forth
CREATE TABELA
  ' op00-halt ,  ' op01-push ,  ' op02-pop ,  ...
: executar  ...  CELLS TABELA + @ EXECUTE  ... ;
```

`'` pega o **token de execução** da palavra, `,` o grava, `EXECUTE` salta
para ele. Isso é *computed goto* — **no padrão da linguagem**. O C precisa de
`&&label` e `goto *p`, que são extensão do GCC, e é por isso que o p01 mantém
um build com `switch`: a extensão não é portável.

E a armadilha é a **mesma das outras duas formas**: a ordem da tabela tem de
seguir o enum `Op`, errar não é erro de sintaxe, e o opcode executa a palavra
do vizinho. Terceira vez que este projeto paga por essa ordem — o comentário
da tabela de `goto` em C, os 24 blocos aninhados do `.wat`, e esta tabela.

### A sonda, que é o método e não o detalhe

Antes da primeira linha do porte, rodei um arquivo que fazia quatro perguntas
ao gforth. **Três das quatro respostas mudaram o código:**

| pergunta | gforth | o C |
|---|---|---|
| tamanho da célula | 8 bytes | — |
| `TRUE` vale | **-1** (todos os bits) | 1 |
| `-7 2 /` | **-4** | **-3** |
| `-7 2 MOD` | **1** | **-1** |
| locais `{: a b :}` | **não existem** no 0.7.3 | — |

**`TRUE` é -1, não 1.** Empilhar a flag crua de um `<` faria a VM imprimir
`-1` onde o C imprime `1`. Daí o `NEGATE` nas seis comparações: `-1 NEGATE` é
`1`, e `0 NEGATE` é `0`.

**E a terceira é a grave: o `/` do gforth trunca para baixo e o C trunca para
zero.** O porte usa `SM/REM`, a divisão simétrica do padrão. Sem a sonda, o
porte teria usado `/`, dado **11/11 mesmo assim**, e carregado um defeito
silencioso — porque nenhum dos dez casos dividia um número negativo.

**Locais `{: :}` não existem no 0.7.3**, daí as variáveis de rascunho
`TA/VA`, `TB/VB`, `TC/VC`. São seguras porque nenhuma palavra que as usa é
recursiva — e a única que é, `esc-valor`, que imprime array dentro de array,
não toca em nenhuma: vive só na pilha de dados.

### Dois contrastes diretos com o porte em WebAssembly

| | WebAssembly | Forth |
|---|---|---|
| ler um `i64` little-endian | `i64.load` — a memória linear é LE **por especificação** | montado **byte a byte** com `LSHIFT OR`: o padrão não tem leitura dimensionada |
| array novo vem zerado? | **sim**, por especificação — o laço que zera é redundante | **não**: `ALLOCATE` devolve conteúdo indefinido, e o `ERASE` é obrigatório |

Mesma tarefa, respostas opostas, e as duas estão no código com a razão ao
lado.

### E uma palavra que não se pode usar

`BASE` é palavra do sistema em Forth: é a **radix** da leitura e da impressão
de números. Um `VARIABLE BASE` para a base do quadro faria a VM imprimir em
outra base, **em silêncio**. O porte chama `BASEQ`.

## O décimo-primeiro caso: a direção do truncamento

[`tests/cases/sinais.fasm`](../tests/cases/sinais.fasm) — `DIV` e `MOD` nas
quatro combinações de sinal, mais `-1 % 5`, que distingue as duas convenções
sozinho (−1 truncando para zero, 4 truncando para baixo).

Os casos anteriores dividiam `20 / 6` e tiravam `20 % 6`: **ambos positivos**.
A direção do truncamento só aparece quando um operando é negativo, então ela
nunca tinha sido verificada em porte nenhum.

**Este caso não achou defeito — os dez portes dão 11/11.** Ada usa `rem`
(trunca para zero) e não `mod` (que em Ada arredonda para baixo); Nim usa
`mod`, que em Nim tem o sinal do dividendo. Os autores acertaram.

O valor do caso não é ter pego um erro: é que a partir de agora **a suíte**
garante isso, e não a memória de quem escreve o próximo porte. O porte em
Forth é a prova de que a garantia era necessária — ele teria errado, e teria
passado.
