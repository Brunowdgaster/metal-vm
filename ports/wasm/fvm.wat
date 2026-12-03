;; fvm.wat — a Forge VM em WebAssembly, escrita à mão.
;;
;; Nono porte do núcleo mínimo. O contrato é o mesmo dos outros oito
;; (ports/verifica.sh): receber um `.fbc` montado pela implementação em C e
;; imprimir exatamente o que o `.expected` do caso diz.
;;
;; ## O que este arquivo faz, e o que o host faz
;;
;; WebAssembly não tem entrada e saída. Então a divisão é esta, e ela é a
;; parte interessante do porte:
;;
;;   host (roda.mjs):  lê o arquivo, copia os bytes para a memória linear,
;;                     chama `executar`, escreve o buffer de saída no stdout.
;;   este arquivo:     TODO o resto — conferir o magic, decodificar o
;;                     cabeçalho, despachar os 32 opcodes, a pilha de valores,
;;                     os frames, a heap de arrays, E a formatação decimal dos
;;                     inteiros e dos arrays.
;;
;; O host não sabe o que é um opcode nem como se imprime um i64. Se ele
;; soubesse, o porte estaria medindo JavaScript.
;;
;; ## Mapa da memória linear (256 páginas = 16 MiB)
;;
;;   0x000000  o arquivo .fbc como veio       (código a partir de 0x00000C)
;;   0x100000  pilha de valores, 16 bytes por slot
;;   0x200000  frames: ret_ip i32, base i32   (8 bytes cada)
;;   0x300000  buffer de saída
;;   0x3F0000  rascunho dos dígitos decimais
;;   0x3F8000  mensagens de erro, terminadas em NUL
;;   0x400000  arena de arrays
;;
;; Um valor ocupa 16 bytes: etiqueta i32 em +0 (0 = inteiro, 1 = objeto) e a
;; carga i64 em +8. Oito bastariam com NaN-boxing; 16 mantém a etiqueta
;; explícita, que é o que faz `EQ` comparar objetos por identidade sem
;; adivinhar.
(module
  (memory (export "memoria") 256)

  (global $ip    (mut i32) (i32.const 0))
  (global $sp    (mut i32) (i32.const 0))   ;; em SLOTS, não em bytes
  (global $fp    (mut i32) (i32.const 0))
  (global $base  (mut i32) (i32.const 0))
  (global $sn    (mut i32) (i32.const 0))   ;; bytes já na saída
  (global $htopo (mut i32) (i32.const 0))
  (global $clen  (mut i32) (i32.const 0))
  (global $erro  (mut i32) (i32.const 0))

  ;; Mensagens terminadas em NUL, espaçadas de 32 em 32 bytes. Terminador em
  ;; vez de (ponteiro, tamanho) porque contar caracteres à mão é a forma mais
  ;; boba de introduzir um defeito num arquivo deste tamanho.
  (data (i32.const 0x3F8000) "divisao por zero\00")
  (data (i32.const 0x3F8020) "AGET fora dos limites\00")
  (data (i32.const 0x3F8040) "ASET fora dos limites\00")
  (data (i32.const 0x3F8060) "opcode invalido\00")
  (data (i32.const 0x3F8080) "magic .fbc invalido\00")
  (data (i32.const 0x3F80A0) "ip fora do programa\00")
  (data (i32.const 0x3F80C0) "pilha vazia\00")
  (data (i32.const 0x3F80E0) "CALL para endereco invalido\00")
  (data (i32.const 0x3F8100) "CALLI: o valor chamado nao e uma closure\00")
  (data (i32.const 0x3F8140) "CALLI: closure sem endereco de codigo no item 0\00")
  (data (i32.const 0x3F8180) "o valor nao e um array\00")
  (data (i32.const 0x3F81A0) "estouro da pilha de chamadas\00")
  (data (i32.const 0x3F81C0) "estouro da pilha de valores\00")
  (data (i32.const 0x3F81E0) "heap esgotado\00")

  ;; ------------------------------------------------------- pilha de valores
  (func $end (param $i i32) (result i32)
    (i32.add (i32.const 0x100000) (i32.mul (local.get $i) (i32.const 16))))

  (func $tag (param $i i32) (result i32) (i32.load (call $end (local.get $i))))
  (func $val (param $i i32) (result i64) (i64.load offset=8 (call $end (local.get $i))))

  (func $poe (param $i i32) (param $t i32) (param $v i64)
    (i32.store (call $end (local.get $i)) (local.get $t))
    (i64.store offset=8 (call $end (local.get $i)) (local.get $v)))

  (func $empilha (param $t i32) (param $v i64)
    (if (i32.ge_u (global.get $sp) (i32.const 65536))
        (then (call $falha (i32.const 0x3F81C0)) (return)))
    (call $poe (global.get $sp) (local.get $t) (local.get $v))
    (global.set $sp (i32.add (global.get $sp) (i32.const 1))))

  (func $empilha_int (param $v i64) (call $empilha (i32.const 0) (local.get $v)))

  ;; Devolve 1 se há menos de $k valores na pilha, já tendo registrado o erro.
  (func $falta (param $k i32) (result i32)
    (if (i32.lt_s (global.get $sp) (local.get $k))
        (then (call $falha (i32.const 0x3F80C0)) (return (i32.const 1))))
    (i32.const 0))

  ;; ---------------------------------------------------------------- a saída
  (func $byte (param $b i32)
    (i32.store8 (i32.add (i32.const 0x300000) (global.get $sn)) (local.get $b))
    (global.set $sn (i32.add (global.get $sn) (i32.const 1))))

  (func $falha (param $p i32) (local $i i32)
    (block $f (loop $l
      (br_if $f (i32.eqz (i32.load8_u (i32.add (local.get $p) (local.get $i)))))
      (call $byte (i32.load8_u (i32.add (local.get $p) (local.get $i))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (call $byte (i32.const 10))
    (global.set $erro (i32.const 1)))

  ;; i64 em decimal. Duas coisas que o `printf("%" PRId64)` do C resolveu de
  ;; graça e aqui são decisões:
  ;;
  ;;   1. a magnitude de um negativo usa `i64.sub` e depois divisão SEM SINAL.
  ;;      Para o menor i64, `0 - v` transborda e devolve o próprio v — cujos
  ;;      bits, lidos sem sinal, são exatamente 2^63, a magnitude correta.
  ;;      Um `div_s` aqui daria o resultado errado só nesse valor.
  ;;   2. os dígitos saem do menos significativo para o mais, então vão para
  ;;      um rascunho e são copiados ao contrário.
  (func $esc_i64 (param $v i64) (local $m i64) (local $n i32)
    (if (i64.eqz (local.get $v))
        (then (call $byte (i32.const 48)) (return)))
    (if (i64.lt_s (local.get $v) (i64.const 0))
        (then (call $byte (i32.const 45))))
    (local.set $m (select (i64.sub (i64.const 0) (local.get $v))
                          (local.get $v)
                          (i64.lt_s (local.get $v) (i64.const 0))))
    (block $f (loop $l
      (br_if $f (i64.eqz (local.get $m)))
      (i32.store8 (i32.add (i32.const 0x3F0000) (local.get $n))
                  (i32.add (i32.const 48)
                           (i32.wrap_i64 (i64.rem_u (local.get $m) (i64.const 10)))))
      (local.set $n (i32.add (local.get $n) (i32.const 1)))
      (local.set $m (i64.div_u (local.get $m) (i64.const 10)))
      (br $l)))
    (block $f2 (loop $l2
      (br_if $f2 (i32.eqz (local.get $n)))
      (local.set $n (i32.sub (local.get $n) (i32.const 1)))
      (call $byte (i32.load8_u (i32.add (i32.const 0x3F0000) (local.get $n))))
      (br $l2))))

  ;; Um valor, igual ao `value_print` do C: inteiro em decimal, array entre
  ;; colchetes com ", " entre itens. RECURSIVA, porque um array pode conter
  ;; arrays — e recursão em WebAssembly é só uma chamada.
  (func $esc_val (param $t i32) (param $v i64)
                 (local $p i32) (local $n i32) (local $i i32) (local $it i32)
    (if (i32.eqz (local.get $t))
        (then (call $esc_i64 (local.get $v)) (return)))
    (local.set $p (i32.wrap_i64 (local.get $v)))
    (local.set $n (i32.load (local.get $p)))
    (call $byte (i32.const 91))
    (block $f (loop $l
      (br_if $f (i32.ge_u (local.get $i) (local.get $n)))
      (if (local.get $i)
          (then (call $byte (i32.const 44)) (call $byte (i32.const 32))))
      (local.set $it (i32.add (local.get $p)
                              (i32.add (i32.const 16)
                                       (i32.mul (local.get $i) (i32.const 16)))))
      (call $esc_val (i32.load (local.get $it))
                     (i64.load offset=8 (local.get $it)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (call $byte (i32.const 93)))

  ;; ------------------------------------------------------- arena de arrays
  ;; Sem coleta, como nos outros portes: `OP_GC` não coleta aqui, e a razão
  ;; está no ports/README.md. O que esta função garante é o ZERO dos itens.
  ;;
  ;; A especificação do WebAssembly garante memória linear zerada no início,
  ;; então o laço abaixo é redundante HOJE. Ele fica porque a arena nunca
  ;; reusa memória, e é exatamente essa propriedade que um coletor de verdade
  ;; quebraria — a redundância custa um laço e remove a dúvida.
  (func $aloca (param $n i32) (result i32) (local $p i32) (local $i i32)
    (local.set $p (global.get $htopo))
    (if (i32.gt_u (i32.add (local.get $p)
                           (i32.add (i32.const 16)
                                    (i32.mul (local.get $n) (i32.const 16))))
                  (i32.const 0x1000000))
        (then (call $falha (i32.const 0x3F81E0)) (return (i32.const 0))))
    (global.set $htopo (i32.add (local.get $p)
                                (i32.add (i32.const 16)
                                         (i32.mul (local.get $n) (i32.const 16)))))
    (i32.store (local.get $p) (local.get $n))
    (block $f (loop $l
      (br_if $f (i32.ge_u (local.get $i) (local.get $n)))
      (i32.store (i32.add (local.get $p)
                          (i32.add (i32.const 16)
                                   (i32.mul (local.get $i) (i32.const 16))))
                 (i32.const 0))
      (i64.store offset=8 (i32.add (local.get $p)
                                   (i32.add (i32.const 16)
                                            (i32.mul (local.get $i) (i32.const 16))))
                 (i64.const 0))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $l)))
    (local.get $p))

  (func (export "saida_ptr") (result i32) (i32.const 0x300000))
  (func (export "saida_tam") (result i32) (global.get $sn))

  ;; ======================================================================
  ;; executar — o laço de despacho
  ;;
  ;; ## WebAssembly não tem `switch`
  ;;
  ;; A única ramificação de várias vias é `br_table`, e ela salta para o FIM
  ;; de um bloco rotulado. Então um despacho de 32 opcodes exige 24 blocos
  ;; aninhados, e o aninhamento tem de estar na ordem INVERSA dos tratadores:
  ;; o bloco mais interno é o do primeiro tratador no texto.
  ;;
  ;; Isso é a mesma armadilha que o C declara no comentário da tabela de
  ;; `goto`: "A ordem desta tabela TEM de seguir o enum Op." A diferença é
  ;; que em C a tabela é uma lista plana de 32 rótulos, e aqui a ordem está
  ;; codificada no ANINHAMENTO. Errar um nível não é erro de sintaxe: o
  ;; `wat2wasm` aceita, e o opcode executa o tratador do vizinho.
  ;;
  ;; Duas coisas reduzem o risco, e nenhuma delas é cuidado:
  ;;
  ;;   1. cada rótulo carrega o número do opcode (`$h20_load`), então a ordem
  ;;      é conferível a olho contra o enum;
  ;;   2. `br_table` aceita o MESMO rótulo repetido. Os cinco aritméticos
  ;;      (5..9) e as seis comparações (11..16) vão para um tratador só cada,
  ;;      com um `br_table` interno. São 11 blocos que não existem — e 11
  ;;      lugares onde a ordem não pode ser errada.
  (func (export "executar") (param $tam i32) (result i32)
        (local $op i32) (local $a i64) (local $b i64)
        (local $ta i32) (local $tb i32)
        (local $t i32) (local $n i32) (local $i i32) (local $p i32) (local $nb i32)

    ;; "FVM1" lido como u32: a memória linear do WebAssembly é little-endian
    ;; POR ESPECIFICAÇÃO, então 'F'(0x46) é o byte menos significativo.
    (if (i32.lt_u (local.get $tam) (i32.const 12))
        (then (call $falha (i32.const 0x3F8080)) (return (i32.const 1))))
    (if (i32.ne (i32.load (i32.const 0)) (i32.const 0x314D5646))
        (then (call $falha (i32.const 0x3F8080)) (return (i32.const 1))))

    (global.set $ip    (i32.load (i32.const 4)))
    (global.set $clen  (i32.load (i32.const 8)))
    (global.set $sp    (i32.const 0))
    (global.set $base  (i32.const 0))
    (global.set $sn    (i32.const 0))
    (global.set $erro  (i32.const 0))
    (global.set $htopo (i32.const 0x400000))

    ;; Frame raiz, igual ao do C: faz LOAD/STORE/RET funcionarem no nível de
    ;; topo sem nenhum caso especial dentro do laço.
    (i32.store (i32.const 0x200000) (i32.const 0))
    (i32.store (i32.const 0x200004) (i32.const 0))
    (global.set $fp (i32.const 1))

    (block $fim
    (loop $prox
      (br_if $fim (global.get $erro))
      (if (i32.ge_u (global.get $ip) (global.get $clen))
          (then (call $falha (i32.const 0x3F80A0)) (br $fim)))
      (local.set $op (i32.load8_u (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 1)))

      (block $h_inval
      (block $h31_calli
      (block $h30_gc
      (block $h29_alen
      (block $h28_aset
      (block $h27_aget
      (block $h26_newarr
      (block $h25_print
      (block $h24_ret
      (block $h23_call
      (block $h22_reserve
      (block $h21_store
      (block $h20_load
      (block $h19_jnz
      (block $h18_jz
      (block $h17_jmp
      (block $h_cmp
      (block $h10_neg
      (block $h_arit
      (block $h04_swap
      (block $h03_dup
      (block $h02_pop
      (block $h01_push
      (block $h00_halt
        (br_table
          $h00_halt $h01_push $h02_pop $h03_dup $h04_swap
          $h_arit $h_arit $h_arit $h_arit $h_arit
          $h10_neg
          $h_cmp $h_cmp $h_cmp $h_cmp $h_cmp $h_cmp
          $h17_jmp $h18_jz $h19_jnz
          $h20_load $h21_store $h22_reserve
          $h23_call $h24_ret $h25_print
          $h26_newarr $h27_aget $h28_aset $h29_alen $h30_gc
          $h31_calli
          $h_inval
          (local.get $op)))

      ;; ---- 00 HALT
      (br $fim))

      ;; ---- 01 PUSH i64
      (call $empilha_int (i64.load (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 8)))
      (br $prox))

      ;; ---- 02 POP
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 1)))
      (br $prox))

      ;; ---- 03 DUP
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $i (i32.sub (global.get $sp) (i32.const 1)))
      (call $empilha (call $tag (local.get $i)) (call $val (local.get $i)))
      (br $prox))

      ;; ---- 04 SWAP
      (if (call $falta (i32.const 2)) (then (br $fim)))
      (local.set $i (i32.sub (global.get $sp) (i32.const 1)))
      (local.set $n (i32.sub (global.get $sp) (i32.const 2)))
      (local.set $ta (call $tag (local.get $i)))
      (local.set $a  (call $val (local.get $i)))
      (call $poe (local.get $i) (call $tag (local.get $n)) (call $val (local.get $n)))
      (call $poe (local.get $n) (local.get $ta) (local.get $a))
      (br $prox))

      ;; ---- 05..09 ADD SUB MUL DIV MOD
      (if (call $falta (i32.const 2)) (then (br $fim)))
      (local.set $a (call $val (i32.sub (global.get $sp) (i32.const 2))))
      (local.set $b (call $val (i32.sub (global.get $sp) (i32.const 1))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 2)))
      (block $a_mod (block $a_div (block $a_mul (block $a_sub (block $a_add
        (br_table $a_add $a_sub $a_mul $a_div $a_mod $a_mod
                  (i32.sub (local.get $op) (i32.const 5))))
        (call $empilha_int (i64.add (local.get $a) (local.get $b))) (br $prox))
        (call $empilha_int (i64.sub (local.get $a) (local.get $b))) (br $prox))
        (call $empilha_int (i64.mul (local.get $a) (local.get $b))) (br $prox))
        (if (i64.eqz (local.get $b))
            (then (call $falha (i32.const 0x3F8000)) (br $fim)))
        (call $empilha_int (i64.div_s (local.get $a) (local.get $b))) (br $prox))
      (if (i64.eqz (local.get $b))
          (then (call $falha (i32.const 0x3F8000)) (br $fim)))
      (call $empilha_int (i64.rem_s (local.get $a) (local.get $b)))
      (br $prox))

      ;; ---- 10 NEG
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $i (i32.sub (global.get $sp) (i32.const 1)))
      (call $poe (local.get $i) (i32.const 0)
                 (i64.sub (i64.const 0) (call $val (local.get $i))))
      (br $prox))

      ;; ---- 11..16 LT LE GT GE EQ NE
      (if (call $falta (i32.const 2)) (then (br $fim)))
      (local.set $ta (call $tag (i32.sub (global.get $sp) (i32.const 2))))
      (local.set $a  (call $val (i32.sub (global.get $sp) (i32.const 2))))
      (local.set $tb (call $tag (i32.sub (global.get $sp) (i32.const 1))))
      (local.set $b  (call $val (i32.sub (global.get $sp) (i32.const 1))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 2)))
      (block $c_ne (block $c_eq (block $c_ge (block $c_gt (block $c_le (block $c_lt
        (br_table $c_lt $c_le $c_gt $c_ge $c_eq $c_ne $c_ne
                  (i32.sub (local.get $op) (i32.const 11))))
        (call $empilha_int (i64.extend_i32_u (i64.lt_s (local.get $a) (local.get $b)))) (br $prox))
        (call $empilha_int (i64.extend_i32_u (i64.le_s (local.get $a) (local.get $b)))) (br $prox))
        (call $empilha_int (i64.extend_i32_u (i64.gt_s (local.get $a) (local.get $b)))) (br $prox))
        (call $empilha_int (i64.extend_i32_u (i64.ge_s (local.get $a) (local.get $b)))) (br $prox))
        ;; EQ: objetos comparam por IDENTIDADE, então a etiqueta entra na conta.
        (call $empilha_int (i64.extend_i32_u
          (i32.and (i32.eq (local.get $ta) (local.get $tb))
                   (i64.eq (local.get $a) (local.get $b))))) (br $prox))
      (call $empilha_int (i64.extend_i32_u
        (i32.eqz (i32.and (i32.eq (local.get $ta) (local.get $tb))
                          (i64.eq (local.get $a) (local.get $b))))))
      (br $prox))

      ;; ---- 17 JMP
      (global.set $ip (i32.load (i32.add (i32.const 12) (global.get $ip))))
      (br $prox))

      ;; ---- 18 JZ
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $a (call $val (i32.sub (global.get $sp) (i32.const 1))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 1)))
      (local.set $t (i32.load (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 4)))
      (if (i64.eqz (local.get $a)) (then (global.set $ip (local.get $t))))
      (br $prox))

      ;; ---- 19 JNZ
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $a (call $val (i32.sub (global.get $sp) (i32.const 1))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 1)))
      (local.set $t (i32.load (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 4)))
      (if (i64.ne (local.get $a) (i64.const 0)) (then (global.set $ip (local.get $t))))
      (br $prox))

      ;; ---- 20 LOAD slot
      (local.set $t (i32.load (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 4)))
      (local.set $i (i32.add (global.get $base) (local.get $t)))
      (call $empilha (call $tag (local.get $i)) (call $val (local.get $i)))
      (br $prox))

      ;; ---- 21 STORE slot
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $t (i32.load (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 4)))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 1)))
      (call $poe (i32.add (global.get $base) (local.get $t))
                 (call $tag (global.get $sp)) (call $val (global.get $sp)))
      (br $prox))

      ;; ---- 22 RESERVE n
      (local.set $n (i32.load (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 4)))
      (local.set $i (i32.const 0))
      (block $r_f (loop $r_l
        (br_if $r_f (i32.ge_s (local.get $i) (local.get $n)))
        (call $empilha_int (i64.const 0))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $r_l)))
      (br $prox))

      ;; ---- 23 CALL addr nargs
      (local.set $t (i32.load (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 4)))
      (local.set $nb (i32.load8_u (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 1)))
      (if (i32.ge_u (local.get $t) (global.get $clen))
          (then (call $falha (i32.const 0x3F80E0)) (br $fim)))
      (if (call $falta (local.get $nb)) (then (br $fim)))
      (if (i32.ge_u (global.get $fp) (i32.const 8192))
          (then (call $falha (i32.const 0x3F81A0)) (br $fim)))
      (local.set $p (i32.add (i32.const 0x200000) (i32.mul (global.get $fp) (i32.const 8))))
      ;; ret_ip é o ip DEPOIS dos dois operandos, igual ao C.
      (i32.store (local.get $p) (global.get $ip))
      (i32.store offset=4 (local.get $p) (i32.sub (global.get $sp) (local.get $nb)))
      (global.set $fp (i32.add (global.get $fp) (i32.const 1)))
      (global.set $base (i32.sub (global.get $sp) (local.get $nb)))
      (global.set $ip (local.get $t))
      (br $prox))

      ;; ---- 24 RET
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $i (i32.sub (global.get $sp) (i32.const 1)))
      (local.set $ta (call $tag (local.get $i)))
      (local.set $a  (call $val (local.get $i)))
      (global.set $fp (i32.sub (global.get $fp) (i32.const 1)))
      (local.set $p (i32.add (i32.const 0x200000) (i32.mul (global.get $fp) (i32.const 8))))
      ;; sp volta para a base do frame: descarta args e locais de uma vez.
      (global.set $sp (i32.load offset=4 (local.get $p)))
      (call $empilha (local.get $ta) (local.get $a))
      ;; RET no frame raiz encerra o programa.
      (br_if $fim (i32.eqz (global.get $fp)))
      (global.set $base
        (i32.load offset=4 (i32.add (i32.const 0x200000)
                                    (i32.mul (i32.sub (global.get $fp) (i32.const 1))
                                             (i32.const 8)))))
      (global.set $ip (i32.load (local.get $p)))
      (br $prox))

      ;; ---- 25 PRINT
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $i (i32.sub (global.get $sp) (i32.const 1)))
      (global.set $sp (local.get $i))
      (call $esc_val (call $tag (local.get $i)) (call $val (local.get $i)))
      (call $byte (i32.const 10))
      (br $prox))

      ;; ---- 26 NEWARR
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $n (i32.wrap_i64 (call $val (i32.sub (global.get $sp) (i32.const 1)))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 1)))
      (local.set $p (call $aloca (local.get $n)))
      (br_if $fim (global.get $erro))
      (call $empilha (i32.const 1) (i64.extend_i32_u (local.get $p)))
      (br $prox))

      ;; ---- 27 AGET
      (if (call $falta (i32.const 2)) (then (br $fim)))
      (local.set $ta (call $tag (i32.sub (global.get $sp) (i32.const 2))))
      (local.set $p  (i32.wrap_i64 (call $val (i32.sub (global.get $sp) (i32.const 2)))))
      (local.set $a  (call $val (i32.sub (global.get $sp) (i32.const 1))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 2)))
      (if (i32.eqz (local.get $ta))
          (then (call $falha (i32.const 0x3F8180)) (br $fim)))
      (if (i32.or (i64.lt_s (local.get $a) (i64.const 0))
                  (i64.ge_s (local.get $a)
                            (i64.extend_i32_u (i32.load (local.get $p)))))
          (then (call $falha (i32.const 0x3F8020)) (br $fim)))
      (local.set $i (i32.add (local.get $p)
                             (i32.add (i32.const 16)
                                      (i32.mul (i32.wrap_i64 (local.get $a))
                                               (i32.const 16)))))
      (call $empilha (i32.load (local.get $i)) (i64.load offset=8 (local.get $i)))
      (br $prox))

      ;; ---- 28 ASET
      (if (call $falta (i32.const 3)) (then (br $fim)))
      (local.set $ta (call $tag (i32.sub (global.get $sp) (i32.const 3))))
      (local.set $p  (i32.wrap_i64 (call $val (i32.sub (global.get $sp) (i32.const 3)))))
      (local.set $a  (call $val (i32.sub (global.get $sp) (i32.const 2))))
      (local.set $tb (call $tag (i32.sub (global.get $sp) (i32.const 1))))
      (local.set $b  (call $val (i32.sub (global.get $sp) (i32.const 1))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 3)))
      (if (i32.eqz (local.get $ta))
          (then (call $falha (i32.const 0x3F8180)) (br $fim)))
      (if (i32.or (i64.lt_s (local.get $a) (i64.const 0))
                  (i64.ge_s (local.get $a)
                            (i64.extend_i32_u (i32.load (local.get $p)))))
          (then (call $falha (i32.const 0x3F8040)) (br $fim)))
      (local.set $i (i32.add (local.get $p)
                             (i32.add (i32.const 16)
                                      (i32.mul (i32.wrap_i64 (local.get $a))
                                               (i32.const 16)))))
      (i32.store (local.get $i) (local.get $tb))
      (i64.store offset=8 (local.get $i) (local.get $b))
      (br $prox))

      ;; ---- 29 ALEN
      (if (call $falta (i32.const 1)) (then (br $fim)))
      (local.set $ta (call $tag (i32.sub (global.get $sp) (i32.const 1))))
      (local.set $p  (i32.wrap_i64 (call $val (i32.sub (global.get $sp) (i32.const 1)))))
      (global.set $sp (i32.sub (global.get $sp) (i32.const 1)))
      (if (i32.eqz (local.get $ta))
          (then (call $falha (i32.const 0x3F8180)) (br $fim)))
      (call $empilha_int (i64.extend_i32_u (i32.load (local.get $p))))
      (br $prox))

      ;; ---- 30 GC — a arena não coleta; ver ports/README.md.
      (br $prox))

      ;; ---- 31 CALLI nargs  (chamada indireta: o destino vem da closure)
      (local.set $nb (i32.load8_u (i32.add (i32.const 12) (global.get $ip))))
      (global.set $ip (i32.add (global.get $ip) (i32.const 1)))
      (if (call $falta (i32.add (local.get $nb) (i32.const 1))) (then (br $fim)))
      ;; newbase: a closure NÃO é desempilhada, vira o slot 0 do frame.
      (local.set $i (i32.sub (i32.sub (global.get $sp) (local.get $nb)) (i32.const 1)))
      (if (i32.eqz (call $tag (local.get $i)))
          (then (call $falha (i32.const 0x3F8100)) (br $fim)))
      (local.set $p (i32.wrap_i64 (call $val (local.get $i))))
      (if (i32.lt_u (i32.load (local.get $p)) (i32.const 1))
          (then (call $falha (i32.const 0x3F8140)) (br $fim)))
      (if (i32.load (i32.add (local.get $p) (i32.const 16)))
          (then (call $falha (i32.const 0x3F8140)) (br $fim)))
      (local.set $t (i32.wrap_i64 (i64.load offset=24 (local.get $p))))
      (if (i32.ge_u (local.get $t) (global.get $clen))
          (then (call $falha (i32.const 0x3F80E0)) (br $fim)))
      (if (i32.ge_u (global.get $fp) (i32.const 8192))
          (then (call $falha (i32.const 0x3F81A0)) (br $fim)))
      (local.set $n (i32.add (i32.const 0x200000) (i32.mul (global.get $fp) (i32.const 8))))
      (i32.store (local.get $n) (global.get $ip))
      (i32.store offset=4 (local.get $n) (local.get $i))
      (global.set $fp (i32.add (global.get $fp) (i32.const 1)))
      (global.set $base (local.get $i))
      (global.set $ip (local.get $t))
      (br $prox))

      ;; ---- opcode fora do enum
      (call $falha (i32.const 0x3F8060))
      (br $fim)
    ))
    (global.get $erro))
)
