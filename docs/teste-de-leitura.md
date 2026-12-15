# Teste de leitura

Antes de usar com fichas reais, meça a precisão na sua letra, língua e formato de ficha.

1. Reúna 10 a 20 fichas (anonimizadas ou sintéticas) e anote para cada uma os valores certos dos campos mapeados.
2. Numa sandbox, crie registos de teste, anexe as fichas e use **Ler ficha** ou o agente.
3. Compare a proposta com os valores certos, campo a campo: certo / errado (valor inventado) / assinalado.
4. Ajuste o mapeamento (uma caixa por opção, secções, dicas e instruções da ficha) e repita.

## Resultado de referência (15 fichas sintéticas de 7 páginas, preenchidas à mão)
| Versão | Modelo | Caixas certas |
|---|---|---|
| Campos agregados | GPT-5 | 81% |
| Uma caixa por opção | GPT-5 | 90% |
| Uma caixa por opção | Claude Sonnet 4.5 | 97% (23 s por ficha) |

As linhas com opções em texto corrido, partidas entre linhas, foram as mais fracas (53–67% por linha), por isso estão marcadas com "verificar".
