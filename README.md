[![CI](https://github.com/Hzzz300/motor-duplo/actions/workflows/ci.yml/badge.svg)](https://github.com/Hzzz300/motor-duplo/actions/workflows/ci.yml) [![Release](https://img.shields.io/github/v/release/Hzzz300/motor-duplo?color=B48CFF&label=vers%C3%A3o)](https://github.com/Hzzz300/motor-duplo/releases) ![Status](https://img.shields.io/badge/status-em%20desenvolvimento%20ativo-FF4D6D) ![PowerShell 5.1 | 7](https://img.shields.io/badge/PowerShell-5.1%20%7C%207-5C2D91) ![Licença MIT](https://img.shields.io/badge/licen%C3%A7a-MIT-F5F3FF)

# Motor Duplo · central de operações + Cérebro da IA

Painel NOC no terminal que junta vários computadores num "motor" só. Vem com o **Cérebro**, um HUD 3D ao vivo que mostra o que um agente de IA (Claude Code) consulta, lê, executa e altera em cada máquina, a partir dos registros reais das sessões. Uma linha do tempo deixa você voltar a qualquer passo da sessão.

Criado por **Patryck Hartz**: técnico de suporte de TI, estudante de Análise e Desenvolvimento de Sistemas (UNISUL).

![Cérebro em modo demonstração](docs/cerebro-demo.jpg)

> **Demo ao vivo:** https://hzzz300.github.io/motor-duplo/cerebro.html?demo (ou abra `cerebro.html?demo` por qualquer servidor estático).
> A demonstração usa só dados simulados.

> 🚧 **Projeto em desenvolvimento ativo.** A versão publicada é estável e usada todo dia em várias máquinas. O que vem pela frente está no [ROADMAP](ROADMAP.md).

---

## Do início até aqui

O projeto começou como um painel de terminal para ver vários computadores de uma vez. Em quatro dias virou uma ferramenta de observabilidade para agentes de IA. As versões 1 a 4 foram feitas num repositório privado. O histórico público começa na 5.0, e cada versão tem tag e release.

| Versão | Data | Marco |
|---|---|---|
| 1.0 | 01/12/2026 | Painel NOC no terminal: CPU, RAM e discos de várias máquinas. Batimento de cada uma gravado no Google Drive. |
| 2.0 | 02/12/2026 | Rede, temperatura, saúde SMART e histórico de CPU. Alertas no celular (ntfy) com antispam e vigia cruzado. |
| 3.0 | 03/12/2026 | **Nasce o Cérebro da IA:** a trilha do que o agente consulta e faz, num HUD em página própria. |
| 4.0 | 03/12/2026 | Cérebro interativo: perguntas, replay e filtros. Bateria validada em 3 fontes do Windows. |
| [5.0](https://github.com/Hzzz300/motor-duplo/releases/tag/v5.0.0) | 03/12/2026 | Coletor orientado a mudança: RAM de 1,6 GB para 330 MB. Tokens por pergunta, alertas calculados e modo demo. **Primeira versão pública.** |
| [6.0](https://github.com/Hzzz300/motor-duplo/releases/tag/v6.0.0) | 03/12/2026 | Menu de navegação com Início, Voltar e "Você está em". Mapa em forma de átomo e paleta roxo/branco/vermelho. |
| [6.1](https://github.com/Hzzz300/motor-duplo/releases/tag/v6.1.0) | 03/12/2026 | Celular: layout em coluna, toque e zoom por botão. |
| [7.0](https://github.com/Hzzz300/motor-duplo/releases/tag/v7.0.0) | 03/12/2026 | Átomo em 3D de verdade, com câmera que gira em qualquer ângulo. |
| [7.1](https://github.com/Hzzz300/motor-duplo/releases/tag/v7.1.0) | 04/12/2026 | **Linha do tempo da sessão e sinapse de cada criação.** Partida 3× mais rápida, rodada completa de QA, testes e CI mais rígido. |
| [8.0](https://github.com/Hzzz300/motor-duplo/releases/tag/v8.0.0) | 04/12/2026 | **Fase 2: fila de tarefas.** As máquinas dividem o trabalho (renders, conversões) pela potência medida e pela carga do momento. Alertas no celular quando a IA trava ou espera você. |

Detalhes de cada versão: [CHANGELOG](CHANGELOG.md).

## O que ele faz

**Painel no terminal (`motor.ps1`)**
- CPU (com histórico), RAM, discos com saúde SMART, rede, temperatura e bateria de cada máquina, com status online/offline.
- **Bateria validada em 3 fontes do Windows.** Se as fontes divergirem mais de 10 pontos, o valor aparece com "?" e não dispara alerta. Máquina offline mostra o horário da leitura, nunca um valor velho como se fosse atual.
- **Alertas no celular** via [ntfy](https://ntfy.sh). Avisam só na mudança, lembram depois de algumas horas, mandam "resolvido" e respeitam o horário de silêncio.
- **Vigia cruzado:** a máquina mais forte online vigia as outras.
- Funciona em **Windows PowerShell 5.1 e PowerShell 7**, com cores de 24 bits no Windows Terminal e modo simples para terminais antigos.

**Fila de tarefas: o "motor duplo" de verdade (Fase 2)**
- Cada máquina roda um **trabalhador** (`motor.ps1 -Trabalhador`). Você manda uma tarefa de qualquer uma delas:
  ```powershell
  .\motor.ps1 -Enviar h264 -Entrada "G:\Meu Drive\videos\clip.mp4"
  ```
- **Quem pega é a máquina que rende mais naquele momento.** O cálculo usa a potência medida no benchmark (CPU ou vídeo), a fração de CPU livre, se está na tomada e se já está ocupada. Todas chegam à mesma escolha sem servidor central.
- **Plano B:** se a escolhida não pegar em 3 minutos (desligou, Drive atrasado), qualquer máquina com a receita assume.
- **Seguro por padrão:** a tarefa só diz o nome da receita e os arquivos. O comando de verdade vem de `motor-receitas.json`, local de cada máquina e fora do Git, com [exemplos](motor-receitas.exemplo.json): H.264, Quick Sync, vertical 9:16 e MP3. Arquivos fora da pasta compartilhada são recusados, e o programa roda sem shell e com prioridade baixa, para a máquina seguir usável.
- Aviso no celular quando termina ou falha. A fila aparece no painel e em `motor.ps1 -Fila`.

**Cérebro (`cerebro.html`)**
- **Átomo em 3D.** O núcleo é a sessão. Três órbitas, em planos a 60° um do outro, guardam de dentro para fora: as fontes (contexto e memória), os arquivos e buscas, e as ações (comandos, web, agentes, conectores).
  - A câmera gira em qualquer ângulo. Arraste para girar, com inércia ao soltar, ou use as setas e um dedo no celular.
  - Tem perspectiva, piso holográfico e indicador de eixos X/Y/Z.
  - Sessões paralelas viram núcleos menores ao redor.
- **Linha do tempo da sessão.** Uma barra arrastável com todos os passos lidos, com marcas para perguntas, edições e erros.
  - Volte a qualquer momento: o mapa mostra só o que já existia ali.
  - Tem tocar e pausar (`T`), passo a passo (`,` e `.`) e quatro velocidades.
- **Sinapse.** Um traço luminoso liga, em ordem, os passos até o ponto escolhido. No detalhe de um arquivo, **⚡ sinapse** toca como ele nasceu, da pergunta até a primeira edição.
- **Perguntas** com duração, passos, tokens gerados, contexto no fim e quanto veio do cache. O replay de cada pergunta usa a mesma linha do tempo.
- **Alertas calculados dos dados:** possível loop (3 ou mais erros em 12 passos), contexto perto do ponto em que compactou da última vez e dados parados.
- **No celular também:** a IA em possível loop, parada esperando sua permissão ou terminada esperando sua resposta há 5 minutos. Desliga com `"ia": false` no `motor-alertas.json`.
- **Navegação clara:**
  - **⌂ Início** e **← Voltar**, mais a trilha **"Você está em"**;
  - filtros por tipo, busca nos eventos, foco por sessão, tela cheia;
  - ajuda com todos os atalhos.
- **Várias máquinas lado a lado**, com o estado de cada uma recebido pelo Google Drive.

## Arquitetura

```mermaid
flowchart LR
  subgraph Cada máquina
    T[Registros das sessões<br/>~/.claude/projects/*.jsonl] -->|leitura incremental| C[Coletor<br/>motor.ps1]
    W[WMI / CIM<br/>CPU, RAM, disco, bateria] --> C
    C -->|resumo ~50 KB| D[dados.js]
    D -->|recarrega a cada 0,5 s<br/>só com a aba visível| H[cerebro.html<br/>canvas 3D]
    C --> P[Painel no terminal]
  end
  C <-->|estado e cérebro em JSON| G[(Google Drive<br/>barramento entre máquinas)]
  C -->|alertas| N[ntfy → celular]
```

- **Sem servidor e sem dependências.** É PowerShell puro, mais uma página HTML com canvas e projeção 3D própria, sem biblioteca. O Drive faz o papel de barramento entre as máquinas.
- **Coletor incremental.** Guarda um offset por arquivo e lê só o que foi acrescentado. Numa sessão grande, pega os últimos 2 MB e procura, de trás para frente, a última compactação de contexto: o que veio antes dela já não está na memória da IA.
- **Orientado a mudança.** A cada 0,3 s compara tamanho e data dos arquivos, o que é barato. Só relê e regrava quando surge algo novo.

### Desempenho medido (mesmo método antes e depois)

| | Antes | Depois |
|---|---|---|
| Pico de RAM do coletor | 1,6 GB | ~330 MB |
| Ciclo sem novidade | 24 ms | 2 ms |
| Leitura inicial de uma sessão de 293 MB | 8,8 s | 0,66 s |
| Primeiro quadro do painel (partida a frio) | ~15 s | ~5 s |
| Desenho de um quadro do Cérebro 3D (64 nós) | — | 0,9 ms (58 fps) |

## Qualidade

- **CI no GitHub Actions** a cada push e pull request:
  - sintaxe no PowerShell 5.1 e no 7;
  - [PSScriptAnalyzer](PSScriptAnalyzerSettings.psd1) sem nenhum erro ou aviso fora das exceções justificadas;
  - testes [Pester](tests/motor.Tests.ps1), entre eles o render de um quadro sem exceção;
  - checagem do JavaScript da página.
- A demo é republicada no GitHub Pages a cada versão.
- Commits no padrão [Conventional Commits](https://www.conventionalcommits.org/pt-br/), versões em [SemVer](https://semver.org/lang/pt-BR/) e changelog no formato [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/).

## Privacidade

- O cérebro grava **só rótulos**: nome do arquivo, programa executado, título da sessão e trechos curtos. Nunca grava o conteúdo dos arquivos.
- Os dados ficam na máquina e na pasta do Drive do próprio usuário.
- O tópico do ntfy fica em `motor-alertas.json`, fora do repositório. Mais em [SECURITY](SECURITY.md).

## Como rodar

1. Edite a lista `$FROTA` no começo do `motor.ps1`: uma linha por máquina.
2. Abra o painel:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\motor.ps1
   ```
   Teclas: `c` abre o Cérebro, `b` força um batimento, `r` redesenha, `q` sai.
3. Só o Cérebro, sem painel:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\motor.ps1 -Cerebro
   ```
4. Fila de tarefas: copie `motor-receitas.exemplo.json` para `motor-receitas.json` em cada máquina que deve trabalhar e deixe rodando:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\motor.ps1 -Trabalhador
   ```
   A pasta compartilhada padrão é o Google Drive. Para usar outra (rede, outro serviço), defina `MOTOR_DUPLO_DRIVE`.
5. Teste rápido, desenhando um quadro e saindo:
   ```powershell
   .\motor.ps1 -UmaVez -Largura 190 -Altura 44
   ```

**Atalhos do Cérebro:**

| Tecla | Ação |
|---|---|
| `H` | volta ao início |
| `Esc` | volta um passo |
| `T` | toca ou pausa a linha do tempo |
| `,` e `.` | um passo para trás ou para frente |
| arrastar | gira em 3D |
| `Shift` + arrastar | move o mapa |
| setas | giram pelo teclado |
| `Espaço` | pausa os dados |
| `G` | liga ou desliga o giro das órbitas |
| `R` | replay da pergunta |
| `C` | centraliza o mapa e a câmera |
| `F` | tela cheia |
| `/` | busca nos eventos |
| `?` | ajuda |

**Requisitos:** Windows 10/11 e PowerShell 5.1 ou 7. Opcionais: Google Drive para computador, para juntar várias máquinas, e Chrome ou Edge, para o Cérebro.

## Contribuindo

Veja [CONTRIBUTING](CONTRIBUTING.md): como validar localmente, o padrão dos commits e como sugerir ideias.

## Licença

MIT. Veja [LICENSE](LICENSE).
