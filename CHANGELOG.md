# Changelog

Todas as mudanças relevantes deste projeto ficam registradas aqui.
O formato segue o [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/) e as versões seguem o [Versionamento Semântico](https://semver.org/lang/pt-BR/).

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

[7.0.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v7.0.0
[6.1.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v6.1.0
[6.0.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v6.0.0
[5.0.0]: https://github.com/Hzzz300/motor-duplo/releases/tag/v5.0.0
