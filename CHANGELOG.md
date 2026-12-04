# Changelog

Todas as mudanças relevantes deste projeto ficam registradas aqui.
O formato segue o [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/) e as versões seguem o [Versionamento Semântico](https://semver.org/lang/pt-BR/).

## [Não lançado]
Veja o [ROADMAP](ROADMAP.md).

## [8.0.0] - 2026-12-04
### Adicionado
- **Fila de tarefas (Fase 2).** As máquinas dividem o trabalho entre si.
  - `motor.ps1 -Trabalhador` entra na fila; `-Enviar <receita> -Entrada <arquivo>` manda uma tarefa; `-Fila` mostra pendentes, rodando, últimas e trabalhadores no ar.
  - Escolha distribuída e determinística: potência do benchmark (CPU ou vídeo) × CPU livre agora, metade na bateria, um quarto se já está ocupada. Sem servidor central.
  - Plano B: depois de 3 minutos, qualquer máquina com a receita pega a tarefa.
  - Receitas locais em `motor-receitas.json` (fora do Git), com exemplos: H.264, H.264 por Quick Sync, vertical 9:16 e MP3.
  - Segurança: a tarefa traz só o nome da receita e caminhos `drive:`; caminho fora da pasta compartilhada é recusado; o programa roda sem shell, com prioridade baixa e tempo máximo.
  - Aviso no celular quando a tarefa termina ou falha; caixa da fila no painel com os trabalhadores, o que está rodando e o último resultado.
- **Alertas da IA no celular:** possível loop, parada esperando permissão (ou num comando longo) e terminada esperando resposta, depois de 5 minutos. Desligável com `"ia": false`.
- `MOTOR_DUPLO_DRIVE`: usa outra pasta compartilhada no lugar do Google Drive (rede, outro serviço, testes).
- Testes da fila: recusa de caminho fora do Drive, caminho relativo, escolha da máquina mais forte e ociosa, e recusa de tarefa maliciosa pelo trabalhador.

## [7.1.0] - 2026-12-04
### Adicionado
- **Linha do tempo da sessão:**
  - barra arrastável embaixo do mapa, com todos os passos lidos;
  - marcas para perguntas, edições e erros;
  - tocar e pausar (`T`), passo a passo (`,` e `.`) e quatro velocidades;
  - o mapa mostra só o que já existia no momento escolhido.
- **Sinapse:** traço luminoso que liga, em ordem, os passos até o ponto escolhido.
  - O botão **⚡ sinapse** no detalhe de um nó toca como ele nasceu, da pergunta até a primeira edição.
- O motor manda 400 passos e até 110 nós da sessão principal (antes eram 180 e 60).
- Versão visível na ajuda da página.
- Testes Pester: sintaxe, BOM, funções duplicadas, ausência de dados reais, render nos dois PowerShell e checagens da página.
- `ROADMAP.md`, `CONTRIBUTING.md`, `SECURITY.md`, modelos de issue e pull request, e Dependabot para as actions.
### Alterado
- O replay de uma pergunta passou a usar a linha do tempo, com velocidade ajustável.
- O CI ficou mais rígido. Agora roda o PSScriptAnalyzer com erros **e** avisos, usando regras do projeto com o motivo de cada exceção, roda os testes Pester e checa a sintaxe do JavaScript da página.
### Desempenho
- Partida a frio:
  - leitura inicial de uma sessão de 293 MB: de 8,8 s para 0,66 s no PowerShell 7 e de 8,4 s para 1,1 s no 5.1, com resultado idêntico;
  - primeiro quadro do painel: de ~15 s para ~5 s.
- Com a aba escondida, a página não busca mais o `dados.js`.
### Corrigido
- `Ctrl+F`, `Ctrl+R` e `Ctrl+C` abriam funções da página. Agora ficam com o navegador.
- Um tempo longo aparecia como "60696 h". Agora aparece em dias.
- A tela ficava vazia, sem aviso, quando os dados não tinham nenhuma máquina.
- Comparações com `$null` no lado direito: com arrays, elas filtram em vez de comparar.
- Funções `Ha` e `Data-Log` estavam definidas duas vezes.

## [7.0.0] - 2026-12-03
### Alterado
- O átomo virou 3D de verdade. Cada órbita é um plano no espaço, e os três ficam a 60° um do outro. A câmera gira em qualquer ângulo, com perspectiva: o que está perto aparece maior e mais forte.
- Arrastar o mapa agora **gira** a câmera, com inércia ao soltar. Para mover o mapa, use Shift+arrastar ou o botão direito. Arrastar um nó deixou de esticar a ligação.
### Adicionado
- Setas do teclado giram e inclinam o átomo.
- Piso holográfico com varredura, abaixo do átomo.
- Indicador de eixos X/Y/Z no canto, com o ângulo de giro e de inclinação.
- Centralizar (`C`, duplo clique ou Início) também volta a câmera ao ângulo inicial.

## [6.1.0] - 2026-12-03
### Adicionado
- Layout para celular e janelas estreitas:
  - tudo em coluna, com rolagem vertical;
  - mapa ocupando 62% da altura da tela;
  - menu só com ícones;
  - perguntas em faixa rolável na horizontal;
  - detalhes e eventos visíveis.
- Toque: tocar num nó ou num núcleo seleciona direto, sem precisar de "passar o mouse por cima". Arrastar move o mapa.
- Botões **+** e **−** de zoom no mapa, úteis onde não há roda do mouse.

## [6.0.0] - 2026-12-03
### Adicionado
- Menu de navegação:
  - **Início** (tecla `H`) e **Voltar** (`Esc` ou `Backspace`);
  - trilha "Você está em" com níveis clicáveis;
  - pausar dados, ligar/desligar órbitas, replay da pergunta atual, centralizar e tela cheia;
  - painel de ajuda com atalhos e legenda das cores.
- Atalho `/` para buscar nos eventos.
### Alterado
- O mapa passou a ser um átomo. Três órbitas inclinadas a 60° com nós distribuídos por igual, giro lento, profundidade 3D e pausa do giro sob o mouse. Os núcleos secundários vão para os cantos.
- Paleta roxo/branco/vermelho em toda a página.
### Corrigido
- O alerta de contexto só aparece entre 85% e 100% do maior ponto em que já compactou. Acima disso, aquele ponto não era o limite e o alerta seria enganoso.

## [5.0.0] - 2026-12-03
### Alterado
- O coletor do Cérebro passou a ser orientado a mudança. A cada 0,3 s compara só tamanho e data dos arquivos, e relê e regrava apenas quando há novidade.
  - Pico de RAM: de 1,6 GB para ~330 MB.
  - Ciclo ocioso: de 24 ms para 2 ms.
- O começo de sessões grandes é varrido em blocos de 4 MB, em vez de carregar o arquivo inteiro. Sessões que saíram da lista são esquecidas.
- `dados.js` só é regravado quando o conteúdo muda, ou a cada 8 s como sinal de vida.
### Adicionado
- Tokens por pergunta: gerados, contexto no fim e porcentagem vinda do cache.
- Pico da última compactação de contexto.
- Alertas calculados: possível loop (3 ou mais erros em 12 passos) e contexto perto de compactar.
- Busca nos eventos.
- Modo demonstração (`cerebro.html?demo`) com dados simulados.

## [4.0.0] - 2026-12-03
### Adicionado
- Cérebro interativo:
  - linha do tempo por pergunta;
  - replay passo a passo;
  - detalhes de nó;
  - foco por sessão;
  - filtros por tipo;
  - zoom e mover.
- Bateria validada em 3 fontes do Windows (`bateria_ok`, `bateria_fontes`).
- Máquina offline mostra o horário da leitura.
### Alterado
- Tema sóbrio no painel do terminal: cor só para o que pede atenção.
### Corrigido
- A página travava quando uma máquina não tinha data de último sinal.
- O painel lateral redesenhava a cada ciclo e perdia cliques.

## [3.0.0] - 2026-12-03
### Adicionado
- Cérebro da IA:
  - trilha do que o agente consulta e faz, abaixo de cada máquina no painel;
  - HUD em página própria (tecla `c`);
  - modo `-Cerebro`.
- Leitura incremental dos registros de sessão com pré-varredura das fontes de contexto.

## [2.0.0] - 2026-12-02
### Adicionado
- Formato de estado v2 (compatível com o v1): rede, temperatura, saúde e tipo de disco, Google Drive e histórico de CPU.
- Alertas no celular via ntfy, com antispam, horário de silêncio, resumo diário e vigia cruzado.
- Modo simples para terminais sem cores VT.

## [1.0.0] - 2026-12-01
### Adicionado
- Painel NOC no terminal com várias máquinas: CPU, RAM, discos e status online/offline.
- Batimento de cada máquina gravado no Google Drive.

[Não lançado]: https://github.com/Hzzz300/motor-duplo/compare/v8.0.0...HEAD
[8.0.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v8.0.0
[7.1.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v7.1.0
[7.0.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v7.0.0
[6.1.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v6.1.0
[6.0.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v6.0.0
[5.0.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v5.0.0
