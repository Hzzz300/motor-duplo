# Testes do Motor Duplo (Pester 5). Rodar na raiz do repositório:  Invoke-Pester .\tests
BeforeAll {
    $script:Raiz   = Split-Path $PSScriptRoot -Parent
    $script:Motor  = Join-Path $Raiz 'motor.ps1'
    $script:Pagina = Join-Path $Raiz 'cerebro.html'
    $script:Shells = @('pwsh') + $(if (Get-Command powershell -ErrorAction SilentlyContinue) { 'powershell' } else { @() })
}

Describe 'motor.ps1' {
    It 'é salvo em UTF-8 com BOM (o PowerShell 5.1 precisa para ler acentos e blocos)' {
        $b = [IO.File]::ReadAllBytes($Motor)[0..2]
        ($b -join ',') | Should -Be '239,187,191'
    }

    It 'não tem erro de sintaxe' {
        $erros = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($Motor, [ref]$null, [ref]$erros)
        $erros | Should -BeNullOrEmpty
    }

    It 'não define a mesma função duas vezes' {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Motor, [ref]$null, [ref]$null)
        $dup = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
               Group-Object Name | Where-Object Count -gt 1 | ForEach-Object Name
        $dup | Should -BeNullOrEmpty
    }

    It 'não traz máquinas reais nem o tópico do ntfy (repositório público)' {
        $txt = Get-Content $Motor -Raw
        $txt | Should -Match "id = 'ESTACAO-01'"
        $txt | Should -Not -Match 'ntfy\.sh/[A-Za-z0-9_-]{6,}'
    }

    It 'desenha um quadro sem exceção e sem passar da altura pedida (<_>)' -ForEach @('pwsh', 'powershell') {
        if ($_ -notin $Shells) { Set-ItResult -Skipped -Because "$_ não está instalado"; return }
        $saida = & $_ -NoProfile -ExecutionPolicy Bypass -File $Motor -UmaVez -Largura 160 -Altura 40 2>&1 | Out-String
        $saida | Should -Not -Match 'Exception'
        $saida | Should -Match 'MOTOR DUPLO'
        # a altura do conteudo depende das maquinas e sessoes encontradas (no CI nao ha nenhuma); o limite e a janela
        $n = @($saida.TrimEnd() -split "`n").Count
        $n | Should -BeGreaterOrEqual 10
        $n | Should -BeLessOrEqual 40
    }
}

Describe 'cerebro.html' {
    BeforeAll { $script:Html = Get-Content $Pagina -Raw -Encoding UTF8 }

    It 'tem a versão visível na ajuda' {
        $Html | Should -Match 'Motor Duplo v\d+\.\d+\.\d+'
    }

    It 'tem os controles da linha do tempo e da sinapse' {
        foreach ($c in 'tl-play', 'tl-r', 'tl-vivo', 'class="sn"', 'function tlSinapse', 'function tlIr') { $Html | Should -Match ([regex]::Escape($c)) }
    }

    It 'escapa o texto vindo dos dados antes de pôr no HTML' {
        $Html | Should -Match 'const esc = t =>'
        $Html | Should -Match '\$\{esc\(m\.rotulo\)\}'
    }

    It 'não carrega nada de fora (funciona offline e sem rastreio)' {
        $Html | Should -Not -Match '<script[^>]+src="https?://'
        $Html | Should -Not -Match '<link[^>]+href="https?://'
    }
}
