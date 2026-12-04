[![CI](https://github.com/Hzzz300/motor-duplo/actions/workflows/ci.yml/badge.svg)](https://github.com/Hzzz300/motor-duplo/actions/workflows/ci.yml) ![PowerShell 5.1 | 7](https://img.shields.io/badge/PowerShell-5.1%20%7C%207-5C2D91) ![Licença MIT](https://img.shields.io/badge/licen%C3%A7a-MIT-B48CFF)

# Motor Duplo · central de operações + Cérebro da IA

Painel NOC no terminal que junta vários computadores num "motor" só. Vem com o **Cérebro**, um HUD ao vivo que mostra o que um agente de IA (Claude Code) consulta, lê, executa e altera em cada máquina, a partir dos registros reais das sessões.

Criado por **Patryck Hartz**: técnico de suporte de TI, estudante de Análise e Desenvolvimento de Sistemas (UNISUL).

![Cérebro em modo demonstração](docs/cerebro-demo.jpg)

> **Demo ao vivo:** https://hzzz300.github.io/motor-duplo/cerebro.html?demo (ou abra `cerebro.html?demo` por qualquer servidor estático).
> A demonstração usa só dados simulados.

---

## O que ele faz

**Painel no terminal (`motor.ps1`)**
- CPU (com histórico), RAM, discos com saúde SMART, rede, temperatura e bateria de cada máquina, com status online/offline.
- **Bateria validada em 3 fontes do Windows.** Vale a da bandeja. Se as outras divergirem mais de 10 pontos, o valor aparece marcado com "?" e não dispara alerta. Máquina offline mostra o horário da leitura ("62% às 16:40"), nunca um valor velho como se fosse atual.
- Alertas no celular via [ntfy](https://ntfy.sh), com antispam:
  - avisa só na mudança;
  - lembra depois de algumas horas;
  - manda "resolvido";
  - respeita o horário de silêncio.
- **Vigia cruzado:** a máquina mais forte online vigia as outras.
- Funciona em **Windows PowerShell 5.1 e PowerShell 7**. Usa cores de 24 bits no Windows Terminal e tem modo simples para terminais antigos.

**Cérebro (`cerebro.html`)**
- **Mapa em forma de átomo.** O núcleo é a sessão. Três órbitas inclinadas a 60° mostram, de dentro para fora: as fontes (contexto e memória), os arquivos e buscas, e as ações (comandos, web, agentes, conectores).
  - **3D de verdade:** cada órbita é um plano no espaço e a câmera gira em qualquer ângulo. Arraste para girar (com inércia ao soltar), use as setas do teclado ou um dedo no celular. Tem perspectiva, piso holográfico e indicador de eixos X/Y/Z com o ângulo atual.
  - O giro para quando o mouse passa por cima, para facilitar o clique.
  - Sessões paralelas viram núcleos menores nos cantos.
- **Menu com navegação clara:**
  - **⌂ Início** volta tudo ao estado inicial.
  - **← Voltar** desfaz um passo.
  - A trilha **"Você está em"** mostra onde você está, por exemplo Visão geral › Pergunta #3 › Nó.
  - Tem também pausar dados, ligar/desligar órbitas, replay, centralizar, tela cheia e ajuda com atalhos.
- **Paleta:** roxo para fontes, branco para arquivos e leitura, vermelho para ações e alterações.
- **Linha do tempo por pergunta**, com duração, passos, tokens gerados, contexto no fim e quanto veio do cache.
- **Replay passo a passo** de qualquer pergunta.
- **Detalhes de cada nó:** usos, edições, em quais perguntas apareceu e a linha do tempo dele.
- **Alertas calculados dos dados:**
  - possível loop (3 ou mais erros em 12 passos);
  - contexto perto do ponto em que compactou da última vez;
  - dados parados.
- **Navegação:** arrastar gira em 3D, Shift+arrastar (ou botão direito) move, roda ou + − dá zoom, `C` ou duplo clique recentraliza câmera e mapa. Também: filtros por tipo, busca nos eventos e foco por sessão. Esc limpa tudo.
- **Várias máquinas lado a lado**, com o estado de cada uma recebido pelo Google Drive.

## Arquitetura

```mermaid
flowchart LR
  subgraph Cada máquina
    T[Registros das sessões<br/>~/.claude/projects/*.jsonl] -->|leitura incremental| C[Coletor<br/>motor.ps1]
    W[WMI / CIM<br/>CPU, RAM, disco, bateria] --> C
    C -->|resumo ~40 KB| D[dados.js]
    D -->|recarrega a cada 0,5 s| H[cerebro.html]
    C --> P[Painel no terminal]
  end
  C <-->|estado e cérebro em JSON| G[(Google Drive<br/>barramento entre máquinas)]
  C -->|alertas| N[ntfy → celular]
```

- **Sem servidor e sem dependências.** É PowerShell puro, mais uma página HTML com canvas. O Drive faz o papel de barramento entre as máquinas.
- **Coletor incremental.** Guarda um offset por arquivo e lê só o que foi acrescentado. Na primeira leitura de uma sessão grande, pega os últimos 2 MB e varre o começo em blocos de 4 MB, atrás só das fontes de contexto ainda ativas.
- **Orientado a mudança.** A cada 0,3 s, compara tamanho e data dos arquivos, o que é barato. Só relê e regrava quando surge algo novo.

### Desempenho medido (mesmo método antes e depois da otimização)

| | Antes | Depois |
|---|---|---|
| Pico de RAM do coletor | 1,6 GB | ~330 MB |
| Ciclo sem novidade | 24 ms | 2 ms |
| Latência até aparecer na página (modo Cérebro) | até 3 s | < 1 s |

## Privacidade

- O cérebro grava **só rótulos**: nome do arquivo, programa executado, título da sessão e trechos curtos. Nunca grava o conteúdo dos arquivos.
- Os dados ficam na máquina e na pasta do Drive do próprio usuário.
- O tópico do ntfy fica em `motor-alertas.json`, fora do repositório.

## Como rodar

1. Edite a lista `$FROTA` no começo do `motor.ps1`: uma linha por máquina.
2. Abra o painel:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\motor.ps1
   ```
   Teclas: `c` abre o Cérebro, `b` força um batimento, `r` redesenha, `q` sai.
   No Cérebro: `H` início, `Esc` voltar, `Espaço` pausar, `G` órbitas, `R` replay, `F` tela cheia, `/` buscar, `?` ajuda.
3. Só o Cérebro, sem painel:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\motor.ps1 -Cerebro
   ```
4. Teste rápido, desenhando um quadro e saindo:
   ```powershell
   .\motor.ps1 -UmaVez -Largura 190 -Altura 44
   ```

**Requisitos:** Windows 10/11 e PowerShell 5.1 ou 7. Opcionais: Google Drive para computador, para juntar várias máquinas, e Chrome ou Edge, para o Cérebro.

## Licença

MIT. Veja [LICENSE](LICENSE).
