// roda.mjs — o host mínimo do porte em WebAssembly.
//
//     node roda.mjs caso.fbc
//
// ## O que este arquivo deliberadamente NÃO faz
//
// Não decodifica opcode, não formata número, não sabe o que é um frame. Ele
// faz as três coisas que WebAssembly não pode fazer sozinho:
//
//   1. ler o arquivo do disco;
//   2. copiar os bytes para a memória linear;
//   3. escrever o buffer de saída no stdout.
//
// Até a conferência do magic "FVM1" e a leitura do cabeçalho estão no .wat.
// Se estivessem aqui, o porte estaria medindo JavaScript — e o contrato de
// ports/verifica.sh é sobre a EXECUÇÃO do bytecode.
import { readFileSync } from "node:fs";

const caminho = process.argv[2];
if (!caminho) {
  process.stderr.write("uso: node roda.mjs ARQUIVO.fbc\n");
  process.exit(2);
}

const wasm = readFileSync(new URL("./fvm.wasm", import.meta.url));
const fbc = readFileSync(caminho);

const { instance } = await WebAssembly.instantiate(wasm, {});
const { memoria, executar, saida_ptr, saida_tam } = instance.exports;

// 16 MiB fixos: o .wat declara 256 páginas e nunca cresce a memória, então
// um .fbc maior que o espaço de código é um erro do host, não do módulo.
if (fbc.length > 0x100000) {
  process.stderr.write(`bytecode grande demais: ${fbc.length} bytes\n`);
  process.exit(2);
}
new Uint8Array(memoria.buffer).set(fbc, 0);

const erro = executar(fbc.length);

// A saída sai inteira, de uma vez. Nada de escrever por instrução: isso
// mudaria o entrelaçamento com o stderr e o harness compara byte a byte.
process.stdout.write(Buffer.from(memoria.buffer, saida_ptr(), saida_tam()));
process.exit(erro ? 1 : 0);
