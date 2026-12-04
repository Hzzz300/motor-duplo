# Como contribuir

Obrigado pelo interesse. O projeto é pessoal, mas ideias, relatos de bug e pull requests são bem-vindos.

## Antes de abrir um pull request

1. Abra uma *issue* descrevendo o problema ou a ideia, pelos modelos de bug ou de sugestão.
2. Crie um branch a partir de `main` com nome curto, como `feat/custo-por-pergunta` ou `fix/bateria-offline`.
3. Valide localmente:
   ```powershell
   # sintaxe e um quadro do painel nos dois PowerShell
   powershell -NoProfile -File .\motor.ps1 -UmaVez -Largura 190 -Altura 44
   pwsh       -NoProfile -File .\motor.ps1 -UmaVez -Largura 190 -Altura 44

   # análise estática com as regras do projeto
   Invoke-ScriptAnalyzer -Path .\motor.ps1 -Settings .\PSScriptAnalyzerSettings.psd1

   # testes (Pester 5+)
   Invoke-Pester .\tests
   ```
4. Mudou a página? Abra `cerebro.html?demo` por um servidor local (`python -m http.server`) e confira desktop, celular e o console do navegador sem erros.

## Padrões

- **Commits:** [Conventional Commits](https://www.conventionalcommits.org/pt-br/) em português, por exemplo `feat(cerebro): ...`, `fix(motor): ...`, `perf: ...` e `docs: ...`. Um assunto por commit.
- **Versões:** [SemVer](https://semver.org/lang/pt-BR/). Toda versão ganha uma entrada no [CHANGELOG](CHANGELOG.md), uma tag `vX.Y.Z` e uma release.
- **`motor.ps1`:**
  - UTF-8 **com BOM**, porque o PowerShell 5.1 precisa dele para ler acentos;
  - compatível com PowerShell 5.1 e 7;
  - sem dependências externas.
- **Dados reais:** nada de número estimado ou de enfeite na tela. Se uma informação não puder ser validada, ela não aparece ou aparece marcada como incerta.
- **Privacidade:** nunca gravar o conteúdo de arquivos, só rótulos. Segredos, como o tópico do ntfy, ficam fora do repositório.
