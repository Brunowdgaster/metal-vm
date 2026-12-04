\ fvm.fs — a Forge VM em Forth (gforth).
\
\ Decimo porte do nucleo minimo. O contrato e o dos outros nove
\ (ports/verifica.sh): receber um .fbc montado pela implementacao em C e
\ imprimir exatamente o que o .expected do caso diz.
\
\ ## Por que Forth, e o que isso tem de particular
\
\ A Forge VM E uma maquina de pilha. Forth E uma linguagem de pilha. Este e o
\ unico porte em que a linguagem anfitria tem a mesma forma que a linguagem
\ hospedada -- e a pergunta interessante e se isso ajuda.
\
\ A resposta medida esta no ports/README.md, e e "menos do que parece": a
\ pilha do Forth e a pilha do INTERPRETADOR, nao a da VM. As duas nao podem
\ ser a mesma, porque os valores da VM sao ETIQUETADOS (inteiro ou objeto) e
\ a pilha do Forth guarda celulas cruas. Entao a pilha da VM e um vetor em
\ memoria, igual aos outros nove portes.
\
\ ## As quatro coisas que uma sonda respondeu ANTES de escrever
\
\ Rodei um arquivo de sonda antes da primeira linha deste porte. Tres das
\ quatro respostas mudaram o codigo:
\
\   1. CELULA = 8 bytes. Precisa ser, para um i64 caber inteiro.
\
\   2. TRUE vale -1, nao 1 -- TODOS os bits ligados. Empilhar a flag crua de
\      um `<` faria a VM imprimir -1 onde o C imprime 1. Dai o NEGATE em
\      todas as comparacoes: -1 NEGATE e 1, e 0 NEGATE e 0.
\
\   3. `/` e `MOD` do gforth truncam para BAIXO, e o C trunca para ZERO:
\
\          -7 2 /    =  -4        em C:  -7 / 2  ==  -3
\          -7 2 MOD  =   1        em C:  -7 % 2  ==  -1
\
\      Este e o defeito grave que a sonda evitou. Nenhum dos dez casos da
\      suite divide um negativo, entao a suite NAO teria pegado. O porte usa
\      SM/REM, que e a divisao simetrica do padrao -- a mesma do C.
\
\   4. locais `{: a b :}` nao existem no gforth 0.7.3. Dai as variaveis de
\      rascunho TA/VA, TB/VB, TC/VC em vez de malabarismo de pilha: um ROT
\      SWAP ROT de tres valores etiquetados seria ilegivel, e ilegivel aqui e
\      o mesmo que errado.
\
\      As de rascunho sao seguras porque nenhuma palavra que as usa e
\      recursiva. A unica recursiva -- `esc-valor`, que imprime array dentro
\      de array -- nao toca em nenhuma: ela vive so na pilha de dados.

\ ------------------------------------------------------------------ memoria
65536   CONSTANT MAX-SLOTS
16      CONSTANT TAM-SLOT      \ etiqueta (celula) + valor (celula)
8192    CONSTANT MAX-QUADROS
4194304 CONSTANT TAM-ARENA

VARIABLE PILHA     VARIABLE QUADROS   VARIABLE ARENA
VARIABLE PONTO     \ o `ip`. NAO chamar de IP nem de SP: nomes curtos demais
VARIABLE TOPO      \ o `sp`, em SLOTS                para um dicionario global
VARIABLE NQUADROS  \ o `fp`
VARIABLE BASEQ     \ o `base` do quadro. NAO pode se chamar BASE: BASE e
                   \ palavra do sistema (a RADIX da leitura e da impressao de
                   \ numeros). Um `VARIABLE BASE` aqui faria a VM imprimir em
                   \ outra base, em silencio.
VARIABLE HTOPO     VARIABLE CODIGO    VARIABLE CODLEN
VARIABLE ERRO?     VARIABLE PARAR?

: aloca-memoria ( -- )
    MAX-SLOTS TAM-SLOT *  ALLOCATE THROW PILHA !
    MAX-QUADROS 16 *      ALLOCATE THROW QUADROS !
    TAM-ARENA             ALLOCATE THROW ARENA !
    ARENA @ HTOPO ! ;

\ ------------------------------------------------------------- pilha de valores
: slot  ( i -- a )  TAM-SLOT * PILHA @ + ;
: etiq@ ( i -- t )  slot @ ;
: val@  ( i -- v )  slot CELL+ @ ;
: slot! ( v t i -- ) slot >R  R@ !  R> CELL+ ! ;

: falha ( c-addr u -- )  TYPE CR  TRUE ERRO? ! ;

: empilha ( v t -- )
    TOPO @ MAX-SLOTS >= IF
        2DROP S" estouro da pilha de valores" falha EXIT THEN
    TOPO @ slot!  1 TOPO +! ;

: empilha-int ( v -- )  0 empilha ;

: precisa? ( n -- f )   \ verdadeiro se FALTAM valores, ja tendo reportado
    TOPO @ > IF  S" pilha vazia" falha TRUE EXIT  THEN  FALSE ;

VARIABLE TA  VARIABLE VA
VARIABLE TB  VARIABLE VB
VARIABLE TC  VARIABLE VC
: pega-a ( i -- ) DUP etiq@ TA ! val@ VA ! ;
: pega-b ( i -- ) DUP etiq@ TB ! val@ VB ! ;
: pega-c ( i -- ) DUP etiq@ TC ! val@ VC ! ;

\ --------------------------------------------------------- leitura do bytecode
\ Forth NAO tem leitura dimensionada little-endian no padrao. Entao os
\ operandos de 4 e 8 bytes sao montados byte a byte, com deslocamento
\ explicito.
\
\ Isso e o oposto exato do porte em WebAssembly, onde a memoria linear e
\ little-endian POR ESPECIFICACAO e ler um i64 e um `i64.load`. Aqui a
\ endianness fica no codigo -- mais verboso, e portavel para um host
\ big-endian pela mesma razao.
\
\ O byte 7 deslocado 56 posicoes cai no bit de sinal da celula, entao o i64
\ sai com o sinal certo sem nenhum tratamento.
: le-u32 ( a -- u )  0  4 0 DO  OVER I + C@  I 8 * LSHIFT OR  LOOP NIP ;
: le-i64 ( a -- n )  0  8 0 DO  OVER I + C@  I 8 * LSHIFT OR  LOOP NIP ;
: cod    ( off -- a ) CODIGO @ + ;

\ ------------------------------------------------------------------- impressao
\ `0 .R` imprime o numero sem preenchimento E SEM espaco atras. O `.` comum
\ poe um espaco depois, e o harness compara byte a byte.
\
\ RECURSIVA, porque um array pode conter arrays. E so com a pilha de dados:
\ nenhuma variavel de rascunho, senao a recursao se atropelaria.
: esc-valor ( v t -- )
    0= IF  0 .R  EXIT  THEN
    [CHAR] [ EMIT
    DUP @ 0 ?DO
        I IF  ." , "  THEN
        DUP 16 + I 16 * +
        DUP CELL+ @ SWAP @
        RECURSE
    LOOP
    DROP
    [CHAR] ] EMIT ;

\ ----------------------------------------------------------------- arena
\ Sem coleta, como nos outros portes: OP_GC nao coleta aqui.
\
\ O ERASE abaixo e OBRIGATORIO, e e outro contraste com o porte em
\ WebAssembly: la a memoria linear comeca zerada por especificacao, e o laco
\ de zerar era redundante. Aqui o ALLOCATE devolve memoria de conteudo
\ INDEFINIDO -- sem o ERASE, um array novo viria com lixo.
: aloca ( n -- p )
    HTOPO @ >R
    DUP 16 * 16 + DUP
    HTOPO @ +  ARENA @ TAM-ARENA +  U> IF
        2DROP R> DROP S" heap esgotado" falha 0 EXIT THEN
    HTOPO +!
    R@ !
    R@ 16 +  R@ @ 16 *  ERASE
    R> ;

: quadro ( i -- a )  16 * QUADROS @ + ;
VARIABLE NARGS  VARIABLE ALVO  VARIABLE NB  VARIABLE CLO

\ ============================================================== os 32 opcodes
\ Uma palavra por opcode, com o NUMERO no nome. A tabela de despacho no fim
\ do arquivo tem de seguir o enum Op, e o numero no nome e o que torna isso
\ conferivel a olho.

: op00-halt    ( -- )  PARAR? ON ;

: op01-push    ( -- )  PONTO @ cod le-i64 empilha-int  8 PONTO +! ;

: op02-pop     ( -- )  1 precisa? IF EXIT THEN  -1 TOPO +! ;

: op03-dup     ( -- )  1 precisa? IF EXIT THEN
    TOPO @ 1- DUP val@ SWAP etiq@ empilha ;

: op04-swap    ( -- )  2 precisa? IF EXIT THEN
    TOPO @ 1- pega-a   TOPO @ 2 - pega-b
    VA @ TA @ TOPO @ 2 - slot!
    VB @ TB @ TOPO @ 1- slot! ;

\ Carrega os dois operandos em VA/VB e desempilha. A ETIQUETA tambem vem,
\ porque EQ e NE precisam dela -- e e exatamente onde cinco portes deste
\ projeto erraram.
: bin-carrega  ( -- )
    TOPO @ 2 - pega-a  TOPO @ 1- pega-b  -2 TOPO +! ;

: op05-add     ( -- )  2 precisa? IF EXIT THEN bin-carrega VA @ VB @ + empilha-int ;
: op06-sub     ( -- )  2 precisa? IF EXIT THEN bin-carrega VA @ VB @ - empilha-int ;
: op07-mul     ( -- )  2 precisa? IF EXIT THEN bin-carrega VA @ VB @ * empilha-int ;

\ SM/REM e NAO `/`. O `/` do gforth trunca para BAIXO (-7 2 / = -4) e o C
\ trunca para ZERO (-7/2 == -3). Ver o cabecalho do arquivo.
: op08-div     ( -- )  2 precisa? IF EXIT THEN bin-carrega
    VB @ 0= IF S" divisao por zero" falha EXIT THEN
    VA @ S>D VB @ SM/REM SWAP DROP empilha-int ;

: op09-mod     ( -- )  2 precisa? IF EXIT THEN bin-carrega
    VB @ 0= IF S" modulo por zero" falha EXIT THEN
    VA @ S>D VB @ SM/REM DROP empilha-int ;

: op10-neg     ( -- )  1 precisa? IF EXIT THEN
    TOPO @ 1- DUP val@ NEGATE 0 ROT slot! ;

\ As seis comparacoes. O NEGATE converte a flag do Forth (-1 = todos os bits)
\ para o 1 que o ISA manda. Sem ele, a VM imprimiria -1 onde o C imprime 1.
: op11-lt      ( -- )  2 precisa? IF EXIT THEN bin-carrega
    VA @ VB @ <  NEGATE empilha-int ;
: op12-le      ( -- )  2 precisa? IF EXIT THEN bin-carrega
    VA @ VB @ >  0= NEGATE empilha-int ;
: op13-gt      ( -- )  2 precisa? IF EXIT THEN bin-carrega
    VA @ VB @ >  NEGATE empilha-int ;
: op14-ge      ( -- )  2 precisa? IF EXIT THEN bin-carrega
    VA @ VB @ <  0= NEGATE empilha-int ;

\ EQ e NE comparam objetos por IDENTIDADE: a etiqueta entra na conta. Nao
\ passam por conversao para inteiro -- e foi exatamente isso que reprovou
\ Nim, Odin, D, V e Ada no caso `naocobertos`.
: op15-eq      ( -- )  2 precisa? IF EXIT THEN bin-carrega
    TA @ TB @ =  VA @ VB @ = AND  NEGATE empilha-int ;
: op16-ne      ( -- )  2 precisa? IF EXIT THEN bin-carrega
    TA @ TB @ =  VA @ VB @ = AND  0= NEGATE empilha-int ;

: op17-jmp     ( -- )  PONTO @ cod le-u32 PONTO ! ;

: op18-jz      ( -- )  1 precisa? IF EXIT THEN
    TOPO @ 1- val@  -1 TOPO +!
    PONTO @ cod le-u32  4 PONTO +!
    SWAP 0=  IF PONTO ! ELSE DROP THEN ;

: op19-jnz     ( -- )  1 precisa? IF EXIT THEN
    TOPO @ 1- val@  -1 TOPO +!
    PONTO @ cod le-u32  4 PONTO +!
    SWAP 0<> IF PONTO ! ELSE DROP THEN ;

: op20-load    ( -- )  PONTO @ cod le-u32  4 PONTO +!
    BASEQ @ +  DUP val@ SWAP etiq@ empilha ;

: op21-store   ( -- )  1 precisa? IF EXIT THEN
    PONTO @ cod le-u32  4 PONTO +!
    BASEQ @ +  -1 TOPO +!
    TOPO @ DUP val@ SWAP etiq@ ROT slot! ;

: op22-reserve ( -- )  PONTO @ cod le-u32  4 PONTO +!
    0 ?DO  0 empilha-int  LOOP ;

: op23-call    ( -- )
    PONTO @ cod le-u32 ALVO !  4 PONTO +!
    PONTO @ cod C@ NARGS !     1 PONTO +!
    ALVO @ CODLEN @ U>= IF S" CALL para endereco invalido" falha EXIT THEN
    NARGS @ precisa? IF EXIT THEN
    NQUADROS @ MAX-QUADROS >= IF S" estouro da pilha de chamadas" falha EXIT THEN
    \ ret_ip e o ip DEPOIS dos dois operandos, igual ao C.
    NQUADROS @ quadro  DUP PONTO @ SWAP !
                       CELL+ TOPO @ NARGS @ - SWAP !
    1 NQUADROS +!
    TOPO @ NARGS @ - BASEQ !
    ALVO @ PONTO ! ;

: op24-ret     ( -- )  1 precisa? IF EXIT THEN
    TOPO @ 1- pega-a
    -1 NQUADROS +!
    NQUADROS @ quadro >R
    R@ CELL+ @ TOPO !          \ sp volta para a base: descarta args e locais
    VA @ TA @ empilha
    NQUADROS @ 0= IF  R> DROP PARAR? ON EXIT  THEN
    NQUADROS @ 1- quadro CELL+ @ BASEQ !
    R> @ PONTO ! ;

: op25-print   ( -- )  1 precisa? IF EXIT THEN
    -1 TOPO +!
    TOPO @ DUP val@ SWAP etiq@ esc-valor CR ;

: op26-newarr  ( -- )  1 precisa? IF EXIT THEN
    TOPO @ 1- val@  -1 TOPO +!
    aloca  ERRO? @ IF DROP EXIT THEN
    1 empilha ;

: op27-aget    ( -- )  2 precisa? IF EXIT THEN
    TOPO @ 2 - pega-a  TOPO @ 1- pega-b  -2 TOPO +!
    TA @ 0= IF S" o valor nao e um array" falha EXIT THEN
    VB @ 0<  VB @ VA @ @ >=  OR IF S" AGET fora dos limites" falha EXIT THEN
    VA @ 16 + VB @ 16 * +  DUP CELL+ @ SWAP @ empilha ;

: op28-aset    ( -- )  3 precisa? IF EXIT THEN
    TOPO @ 3 - pega-a  TOPO @ 2 - pega-b  TOPO @ 1- pega-c  -3 TOPO +!
    TA @ 0= IF S" o valor nao e um array" falha EXIT THEN
    VB @ 0<  VB @ VA @ @ >=  OR IF S" ASET fora dos limites" falha EXIT THEN
    VA @ 16 + VB @ 16 * +  >R
    TC @ R@ !  VC @ R> CELL+ ! ;

: op29-alen    ( -- )  1 precisa? IF EXIT THEN
    TOPO @ 1- pega-a  -1 TOPO +!
    TA @ 0= IF S" o valor nao e um array" falha EXIT THEN
    VA @ @ empilha-int ;

: op30-gc      ( -- ) ;   \ a arena nao coleta; ver ports/README.md

: op31-calli   ( -- )
    PONTO @ cod C@ NARGS !  1 PONTO +!
    NARGS @ 1+ precisa? IF EXIT THEN
    \ A closure NAO e desempilhada: vira o slot 0 do quadro novo.
    TOPO @ NARGS @ - 1- NB !
    NB @ etiq@ 0= IF S" CALLI: o valor chamado nao e uma closure" falha EXIT THEN
    NB @ val@ CLO !
    CLO @ @ 1 < IF
        S" CALLI: closure sem endereco de codigo no item 0" falha EXIT THEN
    CLO @ 16 + @ 0<> IF
        S" CALLI: closure sem endereco de codigo no item 0" falha EXIT THEN
    CLO @ 16 + CELL+ @ ALVO !
    ALVO @ CODLEN @ U>= IF
        S" CALLI: endereco de codigo fora do programa" falha EXIT THEN
    NQUADROS @ MAX-QUADROS >= IF S" estouro da pilha de chamadas" falha EXIT THEN
    NQUADROS @ quadro  DUP PONTO @ SWAP !  CELL+ NB @ SWAP !
    1 NQUADROS +!
    NB @ BASEQ !
    ALVO @ PONTO ! ;

\ ========================================================== tabela de despacho
\ `'` pega o TOKEN DE EXECUCAO da palavra e `,` o grava. `EXECUTE` salta para
\ ele. Isso e computed goto -- no PADRAO da linguagem, nao como extensao.
\
\ O C precisa de `&&label` e `goto *p`, que sao extensao do GCC: o build com
\ `switch` existe no p01 justamente porque a extensao nao e portavel. Em
\ Forth o despacho indireto e o modo normal de fazer qualquer coisa.
\
\ E a armadilha e a MESMA das outras duas formas: a ordem desta tabela tem de
\ seguir o enum Op. Errar nao e erro de sintaxe -- o opcode executa a palavra
\ do vizinho. O numero no nome de cada palavra e o que torna a ordem
\ conferivel, e e a terceira vez que este portfolio paga por essa ordem (o
\ comentario da tabela de goto em C, os 24 blocos aninhados do WAT, e esta).
CREATE TABELA
  ' op00-halt ,    ' op01-push ,    ' op02-pop ,     ' op03-dup ,
  ' op04-swap ,    ' op05-add ,     ' op06-sub ,     ' op07-mul ,
  ' op08-div ,     ' op09-mod ,     ' op10-neg ,     ' op11-lt ,
  ' op12-le ,      ' op13-gt ,      ' op14-ge ,      ' op15-eq ,
  ' op16-ne ,      ' op17-jmp ,     ' op18-jz ,      ' op19-jnz ,
  ' op20-load ,    ' op21-store ,   ' op22-reserve , ' op23-call ,
  ' op24-ret ,     ' op25-print ,   ' op26-newarr ,  ' op27-aget ,
  ' op28-aset ,    ' op29-alen ,    ' op30-gc ,      ' op31-calli ,

: executar ( -- )
    BEGIN  PARAR? @ 0=  ERRO? @ 0= AND  WHILE
        PONTO @ CODLEN @ U>= IF S" ip fora do programa" falha EXIT THEN
        PONTO @ cod C@  1 PONTO +!
        DUP 32 U>= IF  DROP S" opcode invalido" falha
                 ELSE  CELLS TABELA + @ EXECUTE  THEN
    REPEAT ;

: principal ( -- )
    NEXT-ARG DUP 0= IF
        2DROP ." uso: gforth fvm.fs ARQUIVO.fbc" CR BYE THEN
    SLURP-FILE                              ( a u )
    DUP 12 U< IF
        2DROP S" magic .fbc invalido" falha BYE THEN
    OVER 4 S" FVM1" COMPARE IF
        2DROP S" magic .fbc invalido" falha BYE THEN
    DROP                                    ( a )
    DUP 4 + le-u32 PONTO !
    DUP 8 + le-u32 CODLEN !
    12 + CODIGO !
    aloca-memoria
    0 TOPO !  0 BASEQ !  FALSE PARAR? !  FALSE ERRO? !
    \ Quadro raiz, igual ao do C: faz LOAD/STORE/RET funcionarem no nivel de
    \ topo sem nenhum caso especial dentro do laco.
    0 0 quadro !   0 0 quadro CELL+ !
    1 NQUADROS !
    executar
    BYE ;

principal
