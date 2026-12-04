# Segurança e privacidade

## O que o Motor Duplo lê e grava

- **Lê** as métricas do Windows (WMI/CIM) e os registros de sessão do Claude Code em `~/.claude/projects`.
- **Grava** só um resumo com rótulos (nome do arquivo, programa executado, título da sessão, trechos curtos) em `dados.js` e na pasta do Google Drive do próprio usuário. **Nunca grava o conteúdo dos arquivos.**
- A página `cerebro.html` não carrega nada de fora: nenhum script, fonte ou rastreador de terceiros.

## Segredos

- O tópico do ntfy funciona como uma senha: quem souber o nome consegue ler os alertas. Ele fica em `motor-alertas.json`, que está no `.gitignore` e nunca vai para o repositório.
- Use um tópico longo e aleatório.

## Como relatar uma vulnerabilidade

Não abra uma *issue* pública. Use o **Report a vulnerability** (aviso de segurança privado) na aba *Security* do repositório. A resposta vem em até 7 dias.
