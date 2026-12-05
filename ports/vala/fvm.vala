/* fvm.vala — porte do nucleo minimo da Forge VM para Vala.
 *
 * ## O que este arquivo e, e o que ele nao e
 *
 * E um PORTE, nao uma implementacao de referencia. Ele executa bytecode `.fbc`
 * ja montado e tem de produzir a saida BYTE A BYTE identica a das
 * implementacoes em C e em Rust nos casos de `tests/cases/`.
 *
 * O que ele deliberadamente nao tem: montador, coletor proprio, `--stats`,
 * `--trace`, desmontador. O proposito do porte e responder O QUE A LINGUAGEM
 * DA DE GRACA no mesmo problema que em C custou 1.571 linhas.
 *
 * ## Por que o Vala, num projeto que ja tem oito portes
 *
 * Este diretorio existe para comparar MODELOS DE MEMORIA no mesmo problema:
 *
 *     C         malloc e um mark & sweep de ~200 linhas, escrito a mao
 *     Rust      o verificador de emprestimo, em tempo de compilacao
 *     C++       std::shared_ptr -- contagem de referencia de BIBLIOTECA
 *     Nim       o ORC, que coleta ciclos
 *     Zig/Odin  alocador explicito passado como argumento
 *     D         coletor de lixo tradicional
 *     V         handle mais arena, imposto pelo tipo-soma
 *     Ada       pool nomeado
 *
 * O Vala acrescenta um ponto que faltava: contagem de referencia DA
 * LINGUAGEM. Nao e uma biblioteca que o programador escolheu, como o
 * `shared_ptr` do porte em C++ -- e o que todo `class` do Vala faz, sem nada
 * escrito no lugar do uso.
 *
 * ## O coletor desapareceu, e ESTA VEZ nem o tipo aparece
 *
 * Em C, um array da VM entra numa lista encadeada de objetos vivos e o `OP_GC`
 * percorre a pilha marcando o que alcanca.
 *
 * Aqui, `Arr` e um `class` comum e `Val.o` e uma referencia a ele. O valac
 * emite `g_object_ref` e `g_object_unref` nos lugares onde o C precisava de
 * codigo -- inclusive no que mais importa para uma VM: a COPIA DE STRUCT
 * dentro de um array.
 *
 * Isso nao e suposicao. Medido antes de escrever este arquivo, com um contador
 * no construtor e no destrutor:
 *
 *     objeto criado num escopo, a unica referencia sobrevivente sendo a struct
 *     dentro do array global:
 *
 *       vivos apos sair do escopo:        1     <- a struct contou a referencia
 *       ainda legivel? id=7 itens[0]=99         <- nao e memoria liberada
 *       vivos apos sobrescrever o slot:   0     <- sobrescrever liberou
 *
 *     duas referencias no array, soltas uma a uma:
 *
 *       vivos com duas refs:              1
 *       apos soltar uma das duas:         1
 *       apos soltar a outra:              0
 *
 * E a diferenca com o porte em C++ e REAL, e nao de grau: la, `Value` guarda
 * um `std::shared_ptr<Array>` e a contagem esta ESCRITA no tipo. Aqui nao
 * existe tipo de ponteiro inteligente nenhum no arquivo. O modelo de memoria
 * inteiro desta VM esta na palavra `class` da linha que declara `Arr`.
 *
 * ## E o que ele NAO resolve, dito antes de alguem perguntar
 *
 * Contagem de referencia pura NAO coleta ciclos. A ISA desta VM define closure
 * como array comum, e uma closure que capture a si mesma faz um ciclo:
 *
 *     closure.itens[1] = a propria closure
 *
 * No C, o mark & sweep a coleta sem tratamento nenhum. Aqui ela VAZA -- mesma
 * situacao do porte em C++ com `shared_ptr`, e diferente do ORC do Nim, que
 * coleta ciclos.
 *
 * O `gc_live.fasm` passa porque nao constroi ciclo, e dizer isso e mais
 * honesto que anunciar "o Vala tambem resolveu". O `ports/vala/ciclo.sh` mede
 * o vazamento em vez de o descrever.
 *
 * ## `OP_GC` e um no-op, e isto e uma afirmacao verificavel
 *
 * Nao existe coleta a forcar: a liberacao acontece na ultima solta de
 * referencia, nao num ponto do tempo escolhido pelo programa. Em C, remover a
 * chamada de coleta quebra o `gc.fasm`. Aqui o opcode e lido, validado e
 * descartado.
 *
 * ## A vantagem injusta: este porte compila para C
 *
 * A ISA avisa que errar o sinal de uma divisao falha num caso especifico. Os
 * casos `sinais` e `naocobertos` existem para pegar exatamente isso.
 *
 * O Vala gera C e deixa o `/` e o `%` para o compilador C. Medido:
 *
 *     -7 / 2 = -3      (trunca para zero, como C)
 *     -7 % 2 = -1      (resto com o sinal do dividendo)
 *
 * Entao este porte acerta os casos de sinal POR CONSTRUCAO, e nao por merito
 * meu. Vale registrar: o portfolio tem a medicao de que o Algol 68 da
 * `-7 MOD 2 = 1` e o Modula-2 da `-1`; um porte que compila para C nao pode
 * discordar do C.
 *
 * ## A tag e o proprio ponteiro
 *
 * Em C, `Value` e uma tag mais uma uniao, e nada impede ler `as.o` de um valor
 * cuja tag diz INT. Aqui o valor e objeto quando `o != null`, e inteiro quando
 * `o == null` -- nao existe segundo campo a discordar do primeiro. E menos
 * forte que o `case object` do Nim, que recusa em compilacao, e remove uma
 * classe de erro que o C permite.
 *
 * Compilar:
 *
 *     valac -o ports/vala/fvm_vala ports/vala/fvm.vala
 */

enum Opcode {
    HALT = 0, PUSH, POP, DUP, SWAP,
    ADD, SUB, MUL, DIV, MOD, NEG,
    LT, LE, GT, GE, EQ, NE,
    JMP, JZ, JNZ,
    LOAD, STORE, RESERVE,
    CALL, RET, PRINT,
    NEWARR, AGET, ASET, ALEN, GC,
    CALLI,
    COUNT
}

/* O array da VM. Um `class` comum: e so isto que da o modelo de memoria.
 *
 * `Object` como frame_base e o que faz o valac emitir ref/unref. Uma classe compacta
 * (`[Compact]`) tambem seria contada e ocuparia menos, mas `Object` e o caso
 * ordinario da linguagem, e o ensaio e sobre o ordinario. */
class Arr : Object {
    public Val[] itens;
    public Arr(int64 n) {
        itens = new Val[n];
        for (int64 k = 0; k < n; k++) {
            itens[k] = Val.inteiro(0);
        }
    }
}

/* O valor de 64 bits com tag -- e a tag e o ponteiro. */
struct Val {
    public int64 i;
    public Arr? o;

    public static Val inteiro(int64 v) {
        return Val() { i = v, o = null };
    }
    public static Val objeto(Arr a) {
        return Val() { i = 0, o = a };
    }
    public bool eh_obj() { return o != null; }
}

errordomain Rt { ERRO }

class Maquina : Object {
    const int PILHA_MAX = 1 << 16;
    const int FRAMES_MAX = 1 << 12;

    Val[] pilha = new Val[PILHA_MAX];
    int sp = 0;

    /* Um frame: para onde voltar, e qual era a frame_base anterior. */
    struct Frame { public size_t ret_pc; public int base_ant; }
    Frame[] frames = new Frame[FRAMES_MAX];
    int fp = 0;
    int frame_base = 0;

    uint8[] codigo;
    size_t pc = 0;

    public Maquina(uint8[] c) { codigo = c; }

    /* ------------------------------------------------- pilha de operandos */

    void empurra(Val v) throws Rt {
        if (sp >= PILHA_MAX) throw new Rt.ERRO("estouro da pilha de operandos");
        pilha[sp++] = v;
    }

    Val tira() throws Rt {
        if (sp <= frame_base) throw new Rt.ERRO("pilha insuficiente");
        sp--;
        Val v = pilha[sp];
        /* Soltar a referencia do slot liberado: sem isto o objeto ficaria
         * vivo por uma referencia que ninguem mais alcanca -- um vazamento
         * que nenhum teste de SAIDA pegaria. O `ciclo.sh` mede. */
        pilha[sp] = Val.inteiro(0);
        return v;
    }

    int64 tira_int() throws Rt {
        Val v = tira();
        if (v.eh_obj())
            throw new Rt.ERRO("operando nao inteiro em operacao aritmetica");
        return v.i;
    }

    /* --------------------------------------------------- decodificacao LE */

    uint8 le_u8() throws Rt {
        if (pc + 1 > codigo.length) throw new Rt.ERRO("mal gerado");
        return codigo[pc++];
    }

    int64 le_i64() throws Rt {
        if (pc + 8 > codigo.length) throw new Rt.ERRO("mal gerado");
        int64 v = 0;
        for (int k = 0; k < 8; k++) {
            v |= ((int64) codigo[pc + k]) << (k * 8);
        }
        pc += 8;
        return v;
    }

    uint32 le_u32() throws Rt {
        if (pc + 4 > codigo.length) throw new Rt.ERRO("mal gerado");
        uint32 v = 0;
        for (int k = 0; k < 4; k++) {
            v |= ((uint32) codigo[pc + k]) << (k * 8);
        }
        pc += 4;
        return v;
    }

    /* ------------------------------------------------------------ impressao
     *
     * O formato tem de bater com o `value_print` do C: inteiro cru, e array
     * entre colchetes com ", " entre itens. Recursivo, como la. */
    void imprime(Val v, StringBuilder sb) {
        if (!v.eh_obj()) {
            sb.append(v.i.to_string());
            return;
        }
        sb.append_c('[');
        for (int64 k = 0; k < v.o.itens.length; k++) {
            if (k > 0) sb.append(", ");
            imprime(v.o.itens[k], sb);
        }
        sb.append_c(']');
    }

    /* ----------------------------------------------------------- execucao */

    public void roda(uint32 entry) throws Rt {
        if (entry > codigo.length) throw new Rt.ERRO("entry fora do codigo");
        pc = entry;

        /* O frame raiz, empurrado antes da primeira instrucao, para que LOAD,
         * STORE e RET funcionem no topo sem caso especial no laco quente --
         * mesma razao do `vm_run` em C. */
        frame_base = 0;

        var sb = new StringBuilder();

        while (true) {
            if (pc >= codigo.length) throw new Rt.ERRO("fim do codigo sem HALT");
            size_t pc_op = pc;
            uint8 bruto = le_u8();
            if (bruto >= Opcode.COUNT) {
                pc = pc_op;
                throw new Rt.ERRO("opcode invalido");
            }
            Opcode op = (Opcode) bruto;

            switch (op) {
            case Opcode.HALT:
                return;

            case Opcode.PUSH:
                empurra(Val.inteiro(le_i64()));
                break;

            case Opcode.POP:
                tira();
                break;

            case Opcode.DUP: {
                if (sp <= frame_base) throw new Rt.ERRO("pilha insuficiente");
                empurra(pilha[sp - 1]);
                break;
            }

            case Opcode.SWAP: {
                if (sp - 2 < frame_base) throw new Rt.ERRO("pilha insuficiente");
                Val t = pilha[sp - 1];
                pilha[sp - 1] = pilha[sp - 2];
                pilha[sp - 2] = t;
                break;
            }

            case Opcode.ADD: { int64 b = tira_int(), a = tira_int();
                           empurra(Val.inteiro(a + b)); break; }
            case Opcode.SUB: { int64 b = tira_int(), a = tira_int();
                           empurra(Val.inteiro(a - b)); break; }
            case Opcode.MUL: { int64 b = tira_int(), a = tira_int();
                           empurra(Val.inteiro(a * b)); break; }

            case Opcode.DIV: {
                int64 b = tira_int(), a = tira_int();
                if (b == 0) { pc = pc_op; throw new Rt.ERRO("divisao por zero"); }
                empurra(Val.inteiro(a / b));
                break;
            }
            case Opcode.MOD: {
                int64 b = tira_int(), a = tira_int();
                if (b == 0) { pc = pc_op; throw new Rt.ERRO("modulo por zero"); }
                empurra(Val.inteiro(a % b));
                break;
            }
            case Opcode.NEG:
                empurra(Val.inteiro(-tira_int()));
                break;

            case Opcode.LT: { int64 b = tira_int(), a = tira_int();
                          empurra(Val.inteiro(a < b ? 1 : 0)); break; }
            case Opcode.LE: { int64 b = tira_int(), a = tira_int();
                          empurra(Val.inteiro(a <= b ? 1 : 0)); break; }
            case Opcode.GT: { int64 b = tira_int(), a = tira_int();
                          empurra(Val.inteiro(a > b ? 1 : 0)); break; }
            case Opcode.GE: { int64 b = tira_int(), a = tira_int();
                          empurra(Val.inteiro(a >= b ? 1 : 0)); break; }

            /* EQ e NE comparam objeto por IDENTIDADE, como o `value_equal` do
             * C: tags diferentes nunca sao iguais, e dois arrays sao iguais so
             * se forem o mesmo array. */
            case Opcode.EQ: case Opcode.NE: {
                Val b = tira(), a = tira();
                bool igual;
                if (a.eh_obj() != b.eh_obj()) igual = false;
                else if (a.eh_obj()) igual = (a.o == b.o);
                else igual = (a.i == b.i);
                bool r = (op == Opcode.EQ) ? igual : !igual;
                empurra(Val.inteiro(r ? 1 : 0));
                break;
            }

            case Opcode.JMP: { uint32 d = le_u32(); pc = d; break; }
            case Opcode.JZ:  { uint32 d = le_u32();
                           if (tira_int() == 0) pc = d; break; }
            case Opcode.JNZ: { uint32 d = le_u32();
                           if (tira_int() != 0) pc = d; break; }

            case Opcode.LOAD: {
                uint32 slot = le_u32();
                int idx = frame_base + (int) slot;
                if (idx < 0 || idx >= sp) throw new Rt.ERRO("pilha insuficiente");
                empurra(pilha[idx]);
                break;
            }
            case Opcode.STORE: {
                uint32 slot = le_u32();
                Val v = tira();
                int idx = frame_base + (int) slot;
                if (idx < 0 || idx >= sp) throw new Rt.ERRO("pilha insuficiente");
                pilha[idx] = v;
                break;
            }
            case Opcode.RESERVE: {
                uint32 n = le_u32();
                for (uint32 k = 0; k < n; k++) empurra(Val.inteiro(0));
                break;
            }

            case Opcode.CALL: {
                uint32 destino = le_u32();
                uint8 nargs = le_u8();
                if (fp >= FRAMES_MAX)
                    throw new Rt.ERRO("estouro da pilha de chamadas");
                if (sp - nargs < 0) throw new Rt.ERRO("pilha insuficiente");
                frames[fp++] = Frame() { ret_pc = pc, base_ant = frame_base };
                frame_base = sp - nargs;
                pc = destino;
                break;
            }

            case Opcode.CALLI: {
                uint8 nargs = le_u8();
                int idx_clo = sp - nargs - 1;
                if (idx_clo < 0) throw new Rt.ERRO("pilha insuficiente");
                Val clo = pilha[idx_clo];
                if (!clo.eh_obj() || clo.o.itens.length < 1)
                    throw new Rt.ERRO("operando nao inteiro em operacao aritmetica");
                Val alvo = clo.o.itens[0];
                if (alvo.eh_obj())
                    throw new Rt.ERRO("operando nao inteiro em operacao aritmetica");
                if (fp >= FRAMES_MAX)
                    throw new Rt.ERRO("estouro da pilha de chamadas");
                frames[fp++] = Frame() { ret_pc = pc, base_ant = frame_base };
                /* A closure NAO e desempilhada: fica como slot 0, e as
                 * capturas sao lidas com LOAD 0; PUSH i; AGET. */
                frame_base = idx_clo;
                pc = (size_t) alvo.i;
                break;
            }

            case Opcode.RET: {
                Val v = tira();
                if (fp == 0) {
                    /* RET no nivel raiz encerra, como no C. */
                    return;
                }
                /* Truncar ate a frame_base solta closure e argumentos juntos -- e
                 * cada slot limpo aqui e um unref que o valac emitiu. */
                while (sp > frame_base) {
                    sp--;
                    pilha[sp] = Val.inteiro(0);
                }
                fp--;
                pc = frames[fp].ret_pc;
                frame_base = frames[fp].base_ant;
                empurra(v);
                break;
            }

            case Opcode.PRINT: {
                Val v = tira();
                sb.erase();
                imprime(v, sb);
                stdout.printf("%s\n", sb.str);
                break;
            }

            case Opcode.NEWARR: {
                int64 n = tira_int();
                if (n < 0) throw new Rt.ERRO("sem memoria para o array");
                empurra(Val.objeto(new Arr(n)));
                break;
            }
            case Opcode.AGET: {
                int64 idx = tira_int();
                Val a = tira();
                if (!a.eh_obj())
                    throw new Rt.ERRO("operando nao inteiro em operacao aritmetica");
                if (idx < 0 || idx >= a.o.itens.length)
                    throw new Rt.ERRO("indice fora dos limites");
                empurra(a.o.itens[idx]);
                break;
            }
            case Opcode.ASET: {
                Val v = tira();
                int64 idx = tira_int();
                Val a = tira();
                if (!a.eh_obj())
                    throw new Rt.ERRO("operando nao inteiro em operacao aritmetica");
                if (idx < 0 || idx >= a.o.itens.length)
                    throw new Rt.ERRO("indice fora dos limites");
                a.o.itens[idx] = v;
                break;
            }
            case Opcode.ALEN: {
                Val a = tira();
                if (!a.eh_obj())
                    throw new Rt.ERRO("operando nao inteiro em operacao aritmetica");
                empurra(Val.inteiro(a.o.itens.length));
                break;
            }

            case Opcode.GC:
                /* NO-OP, e dito no cabecalho: nao existe coleta a forcar. A
                 * liberacao acontece na ultima solta de referencia. Em C,
                 * remover a chamada quebra o gc.fasm. */
                break;

            default:
                pc = pc_op;
                throw new Rt.ERRO("opcode invalido");
            }
        }
    }

    public size_t onde() { return pc; }
}

int main(string[] args) {
    if (args.length < 2) {
        stderr.printf("uso: %s arquivo.fbc\n", args[0]);
        return 64;
    }

    uint8[] dados;
    try {
        FileUtils.get_data(args[1], out dados);
    } catch (Error e) {
        stderr.printf("fvm: nao consegui ler %s: %s\n", args[1], e.message);
        return 1;
    }

    if (dados.length < 12 || dados[0] != 'F' || dados[1] != 'V'
        || dados[2] != 'M' || dados[3] != '1') {
        stderr.printf("fvm: mal gerado\n");
        return 1;
    }

    uint32 entry = 0, len = 0;
    for (int k = 0; k < 4; k++) {
        entry |= ((uint32) dados[4 + k]) << (k * 8);
        len   |= ((uint32) dados[8 + k]) << (k * 8);
    }
    if (12 + (size_t) len > dados.length) {
        stderr.printf("fvm: mal gerado\n");
        return 1;
    }

    uint8[] codigo = new uint8[len];
    Memory.copy(codigo, (uint8*) dados + 12, len);

    var vm = new Maquina(codigo);
    try {
        vm.roda(entry);
    } catch (Rt e) {
        stdout.flush();
        stderr.printf("fvm: erro em tempo de execucao @%06zu: %s\n",
                      vm.onde(), e.message);
        return 1;
    }
    stdout.flush();
    return 0;
}
