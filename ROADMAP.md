# Roadmap

O Motor Duplo está em desenvolvimento ativo. Este é o plano, do mais próximo ao mais distante. Ele muda conforme o uso real mostra o que importa mais. Cada item vira uma *issue* quando entra em andamento.

Regra que vale para tudo: **nenhum dado inventado.** Cada número na tela sai de uma fonte real e verificável. Se não der para medir, não aparece.

## Foco · Fase 2, o motor duplo de verdade

- [x] **v8.0: fila de tarefas.** Cada tarefa inteira vai para a máquina que rende mais naquele momento, com plano B e receitas seguras.
- [ ] **v8.1: render dividido.** Um vídeo longo é cortado em pedaços proporcionais à potência de cada máquina. Cada uma codifica a sua parte em paralelo, e a última junta tudo sem recomprimir. Duas máquinas, metade do tempo.
- [ ] **v8.2: trabalhador sempre ligado.** Sobe sozinho com o Windows, com um botão no painel para pausar a máquina na fila ("estou jogando, não me use").
- [ ] **v8.3: fila no Cérebro.** Linha do tempo das tarefas por máquina, com tempo de cada uma e o ganho real medido contra rodar numa máquina só.

## Depois

- [ ] **Hook nativo do Claude Code** no lugar de ler os registros.
  - Eventos chegam na hora, sem varrer arquivo.
  - O pedido de permissão vira um sinal exato, em vez de "parada há 5 minutos".
  - Dá para responder pelo celular: o hook espera a resposta do ntfy.
- [ ] **Histórico persistente.** Um resumo por dia, para a linha do tempo voltar a qualquer data, não só aos últimos 400 passos.
- [ ] **Mapa de calor da semana:** os arquivos que a IA mais lê e altera.
- [ ] **Comparar duas sessões lado a lado:** o que cada uma consultou, quantos passos levou e quanto contexto gastou.

## Em avaliação

- [ ] Custo estimado por pergunta, em dólar, a partir dos tokens medidos.
- [ ] Exportar a linha do tempo da sinapse como vídeo ou GIF.

## Feito

O que já foi entregue, versão a versão, está no [CHANGELOG](CHANGELOG.md).
