# Roadmap

O Motor Duplo está em desenvolvimento ativo. Este é o plano, do mais próximo ao mais distante. Ele muda conforme o uso real mostra o que importa mais. Cada item vira uma *issue* quando entra em andamento.

Regra que vale para tudo: **nenhum dado inventado.** Cada número na tela sai de uma fonte real e verificável. Se não der para medir, não aparece.

## Agora · v7.x

- [ ] **Alerta no celular quando a IA trava ou espera.** Usa os alertas calculados que já existem (3 ou mais erros em 12 passos, ou a sessão aguardando resposta há X minutos) pelo mesmo ntfy do painel.
- [ ] **Custo por pergunta em dólar.** Multiplica os tokens que já são medidos pela tabela de preço do modelo e mostra um ranking das perguntas mais caras do dia.
- [ ] **Exportar a linha do tempo como vídeo ou GIF**, gravado direto do canvas, para mostrar uma sessão inteira em 20 segundos.

## Próximo · v8

- [ ] **Histórico persistente.** Hoje a linha do tempo cobre a janela lida (os últimos 400 passos). Gravar um resumo diário permite voltar a qualquer dia.
- [ ] **Mapa de calor de arquivos:** os arquivos que a IA mais lê e altera na semana, que mostram onde o projeto "dói".
- [ ] **Comparar duas sessões lado a lado:** o que cada uma consultou e quanto custou.
- [ ] **Ação a partir do nó:** abrir o arquivo no editor com um clique.

## Depois · v9+

- [ ] **Fase 2 do motor: fila de tarefas.** Distribuir trabalho (renders, builds) entre as máquinas conforme a potência e a carga de cada uma. É o "motor duplo" de verdade.
- [ ] **Hook nativo do Claude Code** no lugar da leitura dos registros, para eventos instantâneos e sem varrer arquivo.
- [ ] **Canal em tempo real** (WebSocket local) no lugar do `dados.js` relido a cada 0,5 s.
- [ ] **Instalador de um comando** e configuração da frota por arquivo, sem editar o script.

## Feito

O que já foi entregue, versão a versão, está no [CHANGELOG](CHANGELOG.md).
