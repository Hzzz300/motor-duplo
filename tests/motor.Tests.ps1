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

Describe 'fila de tarefas (Fase 2)' {
    BeforeAll {
        # copia isolada: motor + receitas de exemplo numa pasta temporaria, e um "Drive" falso
        $script:App = Join-Path $TestDrive 'app'; $script:Drv = Join-Path $TestDrive 'drive'
        New-Item -ItemType Directory -Force $App, (Join-Path $Drv 'videos') | Out-Null
        Copy-Item $Motor $App; Copy-Item (Join-Path $Raiz 'motor-receitas.exemplo.json') (Join-Path $App 'motor-receitas.json')
        Set-Content (Join-Path $Drv 'videos\clip.mp4') 'x'
        $script:M = Join-Path $App 'motor.ps1'; $script:Base = Join-Path $Drv 'Motor Duplo'
        $env:MOTOR_DUPLO_DRIVE = $Drv
    }
    AfterAll { Remove-Item Env:\MOTOR_DUPLO_DRIVE -ErrorAction SilentlyContinue }

    It 'recusa arquivo fora da pasta compartilhada' {
        $fora = Join-Path $TestDrive 'fora.mp4'; Set-Content $fora 'x'
        $saida = pwsh -NoProfile -File $M -Enviar h264 -Entrada $fora 2>&1 | Out-String
        $saida | Should -Match 'precisa estar dentro'
    }

    It 'põe a tarefa na fila com caminho relativo ao Drive' {
        pwsh -NoProfile -File $M -Enviar h264 -Entrada (Join-Path $Drv 'videos\clip.mp4') | Out-Null
        $t = Get-ChildItem (Join-Path $Base 'fila\pendente') -Filter *.json | Select-Object -First 1 | Get-Content -Raw | ConvertFrom-Json
        $t.arquivos.entrada | Should -Be 'drive:videos\clip.mp4'
        $t.tipo | Should -Be 'video'
        Get-ChildItem (Join-Path $Base 'fila\pendente') | Remove-Item
    }

    It 'escolhe a máquina mais forte e ociosa' {
        $est = Join-Path $Base 'estado'; $tr = Join-Path $Base 'fila\trabalhadores'; New-Item -ItemType Directory -Force $est, $tr | Out-Null
        $agora = (Get-Date).ToString('s')
        @{ maquina = 'FRACA'; visto = $agora; na_tomada = $true; potencia = @{ cpu_todas = 1000; video_qsv_fps = 100 } } | ConvertTo-Json | Set-Content (Join-Path $est 'FRACA.json')
        @{ maquina = 'FORTE'; visto = $agora; na_tomada = $true; potencia = @{ cpu_todas = 5000; video_qsv_fps = 400 } } | ConvertTo-Json | Set-Content (Join-Path $est 'FORTE.json')
        @{ maquina = 'FRACA'; visto = $agora; receitas = @('h264'); cpu_pct = 5; rodando = $null } | ConvertTo-Json | Set-Content (Join-Path $tr 'FRACA.json')
        @{ maquina = 'FORTE'; visto = $agora; receitas = @('h264'); cpu_pct = 10; rodando = $null } | ConvertTo-Json | Set-Content (Join-Path $tr 'FORTE.json')
        (pwsh -NoProfile -File $M -Enviar h264 -Entrada (Join-Path $Drv 'videos\clip.mp4') | Out-String) | Should -Match 'Quem pega agora: FORTE'
        # a forte ocupada a 95%: a fraca ociosa rende mais agora
        @{ maquina = 'FORTE'; visto = $agora; receitas = @('h264'); cpu_pct = 95; rodando = 'x' } | ConvertTo-Json | Set-Content (Join-Path $tr 'FORTE.json')
        (pwsh -NoProfile -File $M -Enviar h264 -Entrada (Join-Path $Drv 'videos\clip.mp4') | Out-String) | Should -Match 'Quem pega agora: FRACA'
        Get-ChildItem (Join-Path $Base 'fila\pendente'), $tr, $est | Remove-Item
    }

    It 'o trabalhador recusa tarefa que tenta sair do Drive' {
        $pend = Join-Path $Base 'fila\pendente'; New-Item -ItemType Directory -Force $pend | Out-Null
        @{ id = '20000101-000000-mal'; receita = 'audio-mp3'; tipo = 'cpu'; arquivos = @{ entrada = 'drive:..\..\fora.mp4'; saida = 'drive:..\..\x.mp3' }; maquina = $null; por = 'x'; criado = (Get-Date).AddMinutes(-10).ToString('s') } |
            ConvertTo-Json | Set-Content (Join-Path $pend '20000101-000000-mal.json')
        $p = Start-Process pwsh -ArgumentList '-NoProfile', '-File', "`"$M`"", '-Trabalhador' -WindowStyle Hidden -PassThru
        $arq = Join-Path $Base 'fila\falhou\20000101-000000-mal.json'
        for ($i = 0; $i -lt 40 -and -not (Test-Path $arq); $i++) { Start-Sleep -Milliseconds 500 }
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        (Get-Content $arq -Raw | ConvertFrom-Json).erro | Should -Match 'fora do Drive recusado'
        Test-Path (Join-Path $TestDrive 'x.mp3') | Should -BeFalse
    }
}
