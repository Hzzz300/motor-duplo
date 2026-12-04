# MOTOR DUPLO - varias maquinas trabalhando como um so motor (painel NOC no terminal + Cerebro da IA).
# Fase 1: batimento + painel NOC + Cerebro da IA. Fase 2: fila de tarefas dividida pela potencia de cada maquina.
#   powershell -ExecutionPolicy Bypass -File ".\motor.ps1"            -> painel ([q] sai)
#   ... -Batimento [-Forcar]  grava o estado desta maquina (sync-fundo, tarefa agendada e o proprio painel)
#   ... -Simples              painel sem cores VT (terminal antigo)
#   ... -UmaVez               desenha um quadro e sai (teste/captura; -Largura/-Altura simulam a janela)
#   ... -Trabalhador          entra na fila de tarefas (Fase 2) e executa o que for escolhido para esta maquina
#   ... -Enviar <receita> -Entrada <arquivo no Drive> [-Saida ...] [-Maquina X]   poe uma tarefa na fila
#   ... -Fila                 mostra a fila (pendentes, rodando, ultimas concluidas e trabalhadores)
# Estado de cada maquina: <Meu Drive>\09*Utilit*\Motor Duplo\estado\<MAQUINA>.json (~1 KB)
# Alertas no celular: ver bloco ALERTAS (ntfy.sh, config em motor-alertas.json).
# Formato do JSON: v2 = v1 + rede, temp_c, saude_disco, tipo_disco, gdrive, cpu_hist (48 pontos). Campos antigos intactos: o painel
# aceita os dois (maquina ainda no v1 mostra "n/d" ate o proximo sync dela).
# Sem servidor, sem dependencia, sem processo parado. Arquivo salvo em UTF-8 COM BOM (caracteres de bloco e acentos).
param([switch]$Batimento, [switch]$Cerebro, [switch]$Forcar, [switch]$Simples, [switch]$UmaVez,
      [int]$Intervalo = 3, [int]$Largura = 0, [int]$Altura = 0, [string]$Avisar = '', [int]$Prioridade = 3, [switch]$Resumo,
      [switch]$Trabalhador, [string]$Enviar = '', [string]$Entrada = '', [string]$Saida = '', [string]$Maquina = '', [switch]$Fila)
$ErrorActionPreference = 'SilentlyContinue'
$Me = $env:COMPUTERNAME
$Sync = $PSScriptRoot

# Frota conhecida. Maquina sem JSON aparece como "sem dados". Nome do Windows desconhecido:
# o slot e reconhecido pelo fabricante/modelo gravado no JSON ('casa').
$FROTA = @(
  # EDITE AQUI: uma linha por maquina. id = nome do computador ($env:COMPUTERNAME); casa = curinga do modelo, para reconhecer a maquina antes do 1o batimento
  @{ id = 'ESTACAO-01';  rotulo = 'ESTACAO-01';  desc = 'Desktop principal'; casa = '*Desktop*';  papel = 'produção' }
  @{ id = 'NOTEBOOK-02'; rotulo = 'NOTEBOOK-02'; desc = 'Notebook';          casa = '*Notebook*'; papel = 'eventual' }
)

# ===================== COLETA (batimento) =====================
function Raiz-Drive {
  if ($env:MOTOR_DUPLO_DRIVE -and (Test-Path -LiteralPath $env:MOTOR_DUPLO_DRIVE)) { return [IO.Path]::GetFullPath($env:MOTOR_DUPLO_DRIVE).TrimEnd('') }   # outra pasta compartilhada (rede, outro servico) ou testes
  Get-PSDrive -PSProvider FileSystem | ForEach-Object {
    foreach ($n in 'Meu Drive', 'My Drive') { $p = Join-Path $_.Root $n; if (Test-Path -LiteralPath $p) { $p } }
  } | Select-Object -First 1
}

function Pasta-Estado {
  $drive = Raiz-Drive
  $base = if ($drive) {
    $u = Get-ChildItem -LiteralPath $drive -Directory | Where-Object Name -like '09*Utilit*' | Select-Object -First 1
    if ($u) { $u.FullName } else { $drive }
  } else { $script:SemDrive = $true; $Sync }   # sem Drive: grava local (Motor Duplo/ esta no .gitignore) e alerta
  $p = Join-Path $base 'Motor Duplo\estado'
  New-Item -ItemType Directory -Force $p | Out-Null
  $p
}

function Ultima-Linha($arquivo) {
  $p = Join-Path $Sync $arquivo
  if (-not (Test-Path $p)) { return $null }
  $t = Get-Content $p -Tail 20 -Encoding UTF8
  $ult = ($t | Select-Object -Last 1)
  $hora = if ($ult -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)') { $Matches[1] } else { $null }
  # erros so da ultima rodada (mesmo minuto da ultima linha)
  $rodada = if ($hora) { $t | Where-Object { $_.StartsWith($hora.Substring(0, 15)) } } else { $t }
  @{ hora = $hora; erros = @($rodada | Where-Object { $_ -match 'ERRO|falhou' }).Count }
}

function Ler-Rede {
  # placa com gateway; prefere cabo, depois Wi-Fi
  $prio = @{ Ethernet = 0; GigabitEthernet = 0; Wireless80211 = 1 }
  $nic = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object {
    $_.OperationalStatus -eq 'Up' -and "$($_.NetworkInterfaceType)" -notin 'Loopback', 'Tunnel' -and
    @($_.GetIPProperties().GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' }).Count
  } | Sort-Object { $p = $prio["$($_.NetworkInterfaceType)"]; if ($null -eq $p) { 9 } else { $p } } | Select-Object -First 1
  $ip = if ($nic) { @($nic.GetIPProperties().UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' })[0].Address.IPAddressToString }
  $tipo = if (-not $nic) { $null } elseif ("$($nic.NetworkInterfaceType)" -eq 'Wireless80211') { 'WIFI' } elseif ("$($nic.NetworkInterfaceType)" -like '*Ethernet*') { 'ETH' } else { 'OUTRO' }
  $ms = $null
  foreach ($alvo in '1.1.1.1', '8.8.8.8') {
    try { $r = (New-Object Net.NetworkInformation.Ping).Send($alvo, 1500); if ($r.Status -eq 'Success') { $ms = [int]$r.RoundtripTime; break } } catch {}
  }
  [ordered]@{ tipo = $tipo; ip = $ip; ping_ms = $ms }
}

function Sondas-Lentas {
  # temperatura e saude do disco levam 2-5 s: cache local de 30 min (*.tmp fica fora do git)
  $arq = Join-Path $Sync 'motor-lento.tmp'
  if ((Test-Path $arq) -and ((Get-Date) - (Get-Item $arq).LastWriteTime).TotalMinutes -lt 30) {
    $c = Get-Content $arq -Raw | ConvertFrom-Json; if ($c) { return $c }
  }
  $temp = $null
  $z = @(Get-CimInstance Win32_PerfFormattedData_Counters_ThermalZoneInformation |
         ForEach-Object { $_.HighPrecisionTemperature / 10 - 273.15 } | Where-Object { $_ -gt 5 -and $_ -lt 120 })
  if ($z.Count) { $temp = [int]($z | Measure-Object -Maximum).Maximum }
  $pd = @(Get-PhysicalDisk)
  $h = @($pd | ForEach-Object { switch ("$($_.HealthStatus)") { { $_ -in '0', 'Healthy' } { 'ok' } { $_ -in '2', 'Unhealthy' } { 'falha' } default { 'atencao' } } })
  $saude = if (-not $h.Count) { $null } elseif ($h -contains 'falha') { 'falha' } elseif ($h -contains 'atencao') { 'atencao' } else { 'ok' }
  $tipo = (@($pd | ForEach-Object { switch ("$($_.MediaType)") { { $_ -in '4', 'SSD' } { 'SSD' } { $_ -in '3', 'HDD' } { 'HDD' } } }) | Sort-Object -Unique) -join '+'
  $c = [pscustomobject]@{ temp_c = $temp; saude_disco = $saude; tipo_disco = $tipo }
  [IO.File]::WriteAllText($arq, ($c | ConvertTo-Json -Compress))
  $c
}

function Historico-Cpu([int]$agora) {
  # ultimos 48 pontos de CPU (1 por batimento) para o grafico do painel; cache local fora do git
  $arq = Join-Path $Sync 'motor-hist.tmp'
  $h = @(); if (Test-Path $arq) { $h = @(((Get-Content $arq -Raw) -split ',') | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ }) }
  $h = @(@($h) + $agora | Select-Object -Last 48)
  [IO.File]::WriteAllText($arq, ($h -join ','))
  , $h
}

# Bateria conferida em 3 fontes: o que o Windows mostra na bandeja (GetSystemPowerStatus), a capacidade real do
# driver (root\wmi: restante / carga total) e o Win32_Battery (este ultimo erra em alguns notebooks).
# Usa a da bandeja; se o driver discordar em mais de 10 pontos, marca bateria_ok = false e o painel avisa.
function Ler-Bateria {
  $r = [ordered]@{ pct = $null; tomada = $true; ok = $true; fontes = '' }
  try { Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop; $ps = [System.Windows.Forms.SystemInformation]::PowerStatus } catch { $ps = $null }
  $b = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1
  $semBat = (-not $b) -and ((-not $ps) -or ($ps.BatteryChargeStatus.ToString() -match 'NoSystemBattery'))
  if ($semBat) { return $r }
  $pW = if ($ps -and $ps.BatteryLifePercent -le 1) { [int][math]::Round($ps.BatteryLifePercent * 100) } else { $null }
  $pD = $null
  try {
    $rc = (Get-CimInstance -Namespace root\wmi -ClassName BatteryStatus -ErrorAction Stop | Select-Object -First 1).RemainingCapacity
    $fc = (Get-CimInstance -Namespace root\wmi -ClassName BatteryFullChargedCapacity -ErrorAction Stop | Select-Object -First 1).FullChargedCapacity
    if ($rc -gt 0 -and $fc -gt 0) { $pD = [int][math]::Min(100, [math]::Round(100 * $rc / $fc)) }
  } catch {}
  $pC = if ($b) { [int]$b.EstimatedChargeRemaining } else { $null }
  $r.pct = if ($null -ne $pW) { $pW } elseif ($null -ne $pD) { $pD } else { $pC }
  $r.tomada = if ($ps -and $ps.PowerLineStatus.ToString() -ne 'Unknown') { $ps.PowerLineStatus.ToString() -eq 'Online' } else { $b.BatteryStatus -ne 1 }
  $r.ok = -not (($null -ne $pD -and [math]::Abs($pD - $r.pct) -gt 10) -or ($null -eq $pD -and $null -ne $pC -and [math]::Abs($pC - $r.pct) -gt 10))
  $r.fontes = "windows $pW · driver $pD · wmi $pC"
  $r
}

function Gravar-Batimento([switch]$Forcar) {
  $dir = Pasta-Estado
  $arq = Join-Path $dir "$Me.json"
  if (-not $Forcar -and (Test-Path $arq) -and ((Get-Date) - (Get-Item $arq).LastWriteTime).TotalSeconds -lt 50) { return }
  $os  = Get-CimInstance Win32_OperatingSystem
  $cpu = Get-CimInstance Win32_Processor
  $bat = Ler-Bateria
  $cs  = Get-CimInstance Win32_ComputerSystem
  $discos = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
    [ordered]@{ letra = $_.DeviceID; livre_gb = [math]::Round($_.FreeSpace / 1GB); total_gb = [math]::Round($_.Size / 1GB) } }
  $pesados = @(Get-Process ffmpeg, python, pythonw, node, robocopy, OBS64, chrome -ErrorAction SilentlyContinue |
    Group-Object Name | ForEach-Object { "$($_.Name)x$($_.Count)" })
  $bench = Join-Path $Sync "maquinas\$Me-benchmark.json"
  $pot = if (Test-Path $bench) { (Get-Content $bench -Raw | ConvertFrom-Json) } else { $null }
  $cpuPct = [int](($cpu | Measure-Object LoadPercentage -Average).Average)
  $lento = Sondas-Lentas
  $gd = Raiz-Drive
  $estado = [ordered]@{
    maquina    = $Me
    modelo     = "$($cs.Manufacturer) $($cs.Model)".Replace('Dell Inc. ', 'Dell ')
    cpu_nome   = ($cpu | Select-Object -First 1).Name.Trim() -replace '\(R\)|\(TM\)|Intel |Core ', ''
    nucleos    = [Environment]::ProcessorCount
    visto      = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
    cpu_pct    = $cpuPct
    ram_usada_gb = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB, 1)
    ram_total_gb = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    na_tomada  = $bat.tomada
    bateria_pct = $bat.pct
    discos     = @($discos)
    claude     = @(Get-Process claude -ErrorAction SilentlyContinue | Where-Object { $_.Path -like '*\claude-code\*' }).Count   # sessoes do Claude Code (nao conta o app)
    pesados    = $pesados
    sync       = Ultima-Linha 'sync.log'
    espelho    = Ultima-Linha 'espelho.log'
    ligado_desde = $os.LastBootUpTime.ToString('yyyy-MM-ddTHH:mm')
    potencia   = if ($pot) { [ordered]@{ cpu_todas = $pot.cpu_todas; cpu_1thread = $pot.cpu_1thread; video_qsv_fps = $pot.video_qsv_fps; medido_na_tomada = $pot.na_tomada } } else { $null }
    # --- v2 ---
    v          = 2
    rede       = Ler-Rede
    temp_c     = $lento.temp_c
    saude_disco = $lento.saude_disco
    tipo_disco = $lento.tipo_disco
    gdrive     = if ($gd) { $gd.Substring(0, 2) } else { $null }
    cpu_hist   = Historico-Cpu $cpuPct
    bateria_ok = $bat.ok
    bateria_fontes = $bat.fontes
  }
  $tmp = "$arq.$PID.tmp"
  [IO.File]::WriteAllText($tmp, ($estado | ConvertTo-Json -Depth 4 -Compress), (New-Object Text.UTF8Encoding $false))
  Move-Item -LiteralPath $tmp -Destination $arq -Force   # troca atomica: o painel nunca le arquivo pela metade
  Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
  $estado
}

function Garantir-Atalho {
  # Perfil proprio no Windows Terminal (fragmento: nao mexe no settings.json do usuario)
  $wt = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\wt.exe'
  if (Test-Path $wt) {
    $fragDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\MotorDuplo'
    $frag = [ordered]@{
      profiles = @([ordered]@{
        name = 'Motor Duplo'; guid = '{6d6f746f-7264-7570-6c6f-000000000920}'
        commandline = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
        font = @{ face = 'Cascadia Mono'; size = 13 }; colorScheme = 'Motor Duplo'
        padding = '10'; cursorShape = 'vintage'; scrollbarState = 'hidden'; tabTitle = 'MOTOR DUPLO'; suppressApplicationTitle = $true
        icon = "$env:SystemRoot\System32\imageres.dll,-143"
      })
      schemes = @([ordered]@{
        name = 'Motor Duplo'; background = '#0D1117'; foreground = '#C9D1D9'; cursorColor = '#58A6FF'; selectionBackground = '#1F3A5F'
        black = '#03060A'; red = '#FF465F'; green = '#39FF88'; yellow = '#FFBE3C'; blue = '#5AA0FF'; purple = '#FF5ADC'; cyan = '#3CF5FF'; white = '#B9CDC3'
        brightBlack = '#5A6E68'; brightRed = '#FF6B83'; brightGreen = '#7DFFB2'; brightYellow = '#FFD27A'; brightBlue = '#7CC4FF'; brightPurple = '#FF8BE6'; brightCyan = '#8AF9FF'; brightWhite = '#FFFFFF'
      })
    }
    $json = $frag | ConvertTo-Json -Depth 5
    $fp = Join-Path $fragDir 'motor-duplo.json'
    if (-not (Test-Path $fp) -or (Get-Content $fp -Raw) -ne $json) {
      New-Item -ItemType Directory -Force $fragDir | Out-Null
      [IO.File]::WriteAllText($fp, $json, (New-Object Text.UTF8Encoding $false))
    }
    $alvo = $wt; $args1 = '--maximized -p "Motor Duplo"'
  } else {
    $alvo = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"; $args1 = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
  }
  $atalho = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Motor Duplo.lnk'
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($atalho)
  if ($s.TargetPath -ne $alvo -or $s.Arguments -ne $args1) {
    $s.TargetPath = $alvo; $s.Arguments = $args1; $s.WorkingDirectory = '%USERPROFILE%'
    $s.IconLocation = "$env:SystemRoot\System32\imageres.dll,143"
    $s.Description = 'Motor Duplo: estado das maquinas em tempo real'
    $s.Save()
  }
  # atalho do CEREBRO: pagina HUD no navegador, alimentada por um motor escondido (conhost --headless)
  $atC = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Cérebro · Motor Duplo.lnk'
  $alvoC = "$env:SystemRoot\System32\conhost.exe"
  $argC = "--headless `"$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Cerebro"
  $c = (New-Object -ComObject WScript.Shell).CreateShortcut($atC)
  if ($c.TargetPath -ne $alvoC -or $c.Arguments -ne $argC) {
    $c.TargetPath = $alvoC; $c.Arguments = $argC; $c.WorkingDirectory = '%USERPROFILE%'
    $c.IconLocation = "$env:SystemRoot\System32\shell32.dll,12"
    $c.Description = 'Motor Duplo: mapa neural da IA em cada maquina'
    $c.Save()
  }
}

# Tarefa agendada: batimento a cada 2 min, mesmo com o Claude fechado (aprovado pelo usuario em 2026-12-02
# para todas as maquinas). Roda escondida via conhost --headless (sem piscar janela), so com o usuario logado.
$Tarefa = 'Motor Duplo - batimento'
function Instalar-Tarefa {
  if (Get-ScheduledTask -TaskName $Tarefa -ErrorAction SilentlyContinue) { return }
  $ps  = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $arg = "--headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Batimento"
  $acao = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" -Argument $arg
  $gat  = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 2)
  $log  = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
  $cfg  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew
  $quem = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
  Register-ScheduledTask -TaskName $Tarefa -Action $acao -Trigger $gat, $log -Settings $cfg -Principal $quem `
    -Description 'Grava o estado desta maquina para o painel Motor Duplo (~2 s a cada 2 min).' | Out-Null
}

# ===================== CEREBRO (trilha do Claude Code) =====================
# Le as transcricoes do Claude Code (~/.claude/projects/*/*.jsonl) e monta a trilha observavel de cada sessao:
# pergunta, contexto e memoria carregados, pensamento (quando o modelo o grava em texto), arquivos lidos/editados,
# buscas, comandos, web, agentes, plano e resposta. Cada coisa consultada vira um NO (com contagem e horario real)
# e cada acao um EVENTO. Leitura incremental: o painel le so as linhas novas desde a ultima vez.
# Resumo curto (so rotulos, nunca conteudo de arquivo) vai para <Motor Duplo>\cerebro\<MAQUINA>.json.
function Pasta-Cerebro { $p = Join-Path (Split-Path (Pasta-Estado)) 'cerebro'; New-Item -ItemType Directory -Force $p | Out-Null; $p }
function Corta($t, [int]$n) { $t = ("$t" -replace '\s+', ' ').Trim(); if ($t.Length -gt $n) { $t.Substring(0, $n - 1) + '…' } else { $t } }
function Nome-Arq($p) { if (-not $p) { return '?' }; Split-Path "$p" -Leaf }
function Pasta-Pai($p) { if (-not $p) { return '' }; $d = Split-Path "$p" -Parent; if ($d) { Split-Path $d -Leaf } else { '' } }
function Eh-Memoria($p) { "$p" -match '[\\/]memory[\\/]' }
function Hora-Local($s) { if ($s -is [datetime]) { return $s.ToLocalTime() }; try { [datetimeoffset]::Parse([string]$s).LocalDateTime } catch { Get-Date } }   # PS 7 ja converte o texto em data UTC
function Sem-Atrib($c) { "$c" -replace '^(\s*\$\w+\s*=\s*(''[^'']*''|"[^"]*")\s*[;\r\n]+)+', '' }
function Cmd-Curto($c) { Corta (Sem-Atrib $c) 70 }
function Programa($c) {   # o programa principal do comando: executavel conhecido > primeiro cmdlet > primeira palavra
  $c = "$c" -replace '^(\s*\$[\w:]+\s*=\s*(''[^'']*''|"[^"]*"|[^;\r\n]*)\s*[;\r\n]+)+', '' -replace '^\s*cd\s+\S+\s*(&&|;)\s*', ''
  if ($c -match '(?i)(?<![\w-])(git|gh|npm|npx|node|python|pip|ffmpeg|ffprobe|yt-dlp|pwsh|powershell|winget|robocopy|curl|wt|schtasks|powercfg|whisper)(\.exe)?(?![\w-])') { return $Matches[1].ToLower() }
  if ($c -match '\b([A-Z][a-z]+-[A-Z][A-Za-z]+)\b') { return $Matches[1] }
  $c = $c -replace '^\s*\$[\w:]+\s*=\s*', '' -replace '^\s*[&.]\s*', ''
  if ($c -match '^\s*["'']?([A-Za-z][\w.\-]*)') { $Matches[1] } else { 'script' }
}
function Rotulo-Contexto($p) {
  if ($p -match '[\\/]\.claude[\\/]CLAUDE\.md$') { return 'CLAUDE.md global' }
  if ($p -match '[\\/]memory[\\/]MEMORY\.md$') { return 'MEMORY.md' }
  $pai = Pasta-Pai $p; if ($pai) { "CLAUDE.md de $pai" } else { Nome-Arq $p }
}

$CER_EST = @{}   # estado incremental por transcricao
$CER_TIT = @{}   # titulo das sessoes paradas (cache por data de gravacao)

function Novo-Estado {
  @{ off = [long]0; cortado = $false; ev = (New-Object System.Collections.ArrayList); nos = @{}; vistos = @{}; hist = (New-Object System.Collections.ArrayList); uso = (New-Object System.Collections.ArrayList); ultMsg = $null
     titulo = $null; ultPrompt = $null; pergunta = $null; modelo = $null; ctx = 0; cwd = $null; ultK = $null; ultT = $null }
}

function Add-No($st, $id, $k, $r, $d, $ts, [bool]$edita) {
  if (-not $id) { return }
  $n = $st.nos[$id]
  if (-not $n) { $n = [pscustomobject]@{ id = $id; k = $k; r = (Corta $r 42); d = (Corta $d 40); n = 0; e = 0; ini = $ts.ToString('s'); ult = $null }; $st.nos[$id] = $n }
  $n.n++; if ($edita) { $n.e++ }; $n.ult = $ts.ToString('s')
}
function Add-Evento($st, $ts, $k, $x, $no = '') {
  $x = Corta $x 140; $ev = $st.ev
  $ant = if ($ev.Count) { $ev[$ev.Count - 1] } else { $null }
  if ($ant -and $ant.k -eq $k -and $ant.base -eq $x -and $ant.no -eq $no) { $ant.n++; $ant.x = "$x  ×$($ant.n)"; $ant.t = $ts.ToString('s'); return }
  [void]$ev.Add([pscustomobject]@{ t = $ts.ToString('s'); k = $k; x = $x; base = $x; n = 1; no = $no })
  while ($ev.Count -gt 400) { $ev.RemoveAt(0) }
}
# fonte de contexto/memoria: o no conta toda carga; o evento aparece uma vez por janela de contexto
function Add-Fonte($st, $ts, [bool]$mem, $acao, $rot) {
  $k = if ($mem) { 'memoria' } else { 'contexto' }; $id = $(if ($mem) { 'mem:' } else { 'ctx:' }) + $rot.ToLower()
  Add-No $st $id $k $rot $(if ($mem) { 'memória' } else { 'contexto' }) $ts $false
  if (-not $st.vistos[$id]) { $st.vistos[$id] = 1; Add-Evento $st $ts $k "$acao $rot" $id }
}

# tool_use -> @(tipo do evento, texto, id do no, tipo do no, rotulo, detalhe, edita)
function Passo-Ferramenta($b) {
  $i = $b.input; $n = [string]$b.name
  switch -regex ($n) {
    '^Read$' {
      $p = [string]$i.file_path; $f = Nome-Arq $p
      if (Eh-Memoria $p) { return @('memoria', "leu $f", "mem:$($f.ToLower())", 'memoria', $f, 'memória', $false) }
      return @('le', $f, "arq:$($p.ToLower())", 'arquivo', $f, (Pasta-Pai $p), $false)
    }
    '^(Write|Edit|NotebookEdit)$' {
      $p = [string]$(if ($i.file_path) { $i.file_path } else { $i.notebook_path }); $f = Nome-Arq $p
      if (Eh-Memoria $p) { return @('memoria', "gravou $f", "mem:$($f.ToLower())", 'memoria', $f, 'memória', $true) }
      return @('edita', $f, "arq:$($p.ToLower())", 'arquivo', $f, (Pasta-Pai $p), $true)
    }
    '^Grep$' { $q = Corta $i.pattern 30; return @('busca', "'$q'$(if ($i.path) { " em $(Nome-Arq $i.path)" })", "busca:$($q.ToLower())", 'busca', "'$q'", (Nome-Arq $i.path), $false) }
    '^Glob$' { return @('busca', "arquivos $($i.pattern)", "busca:$("$($i.pattern)".ToLower())", 'busca', $i.pattern, 'arquivos', $false) }
    '^(Bash|PowerShell)$' {
      $pr = Programa $i.command
      return @('executa', $(if ($i.description) { $i.description } else { Cmd-Curto $i.command }), "cmd:$($pr.ToLower())", 'comando', $pr, $n, $false)
    }
    'WebSearch' { return @('web', "pesquisa: $($i.query)", 'web:pesquisa', 'web', 'pesquisa web', '', $false) }
    'WebFetch|navigate|preview_start' {
      $h = try { ([uri]$i.url).Host } catch { $null }
      if ($h) { return @('web', $h, "web:$h", 'web', $h, 'site', $false) }
    }
    '^Agent$' { $t = if ($i.subagent_type) { $i.subagent_type } else { 'agente' }; return @('agente', $i.description, "agente:$t", 'agente', $t, 'subagente', $false) }
    '^Skill$' { return @('skill', $i.skill, "skill:$($i.skill)", 'skill', $i.skill, 'skill', $false) }
    'update_plan$' {
      $atual = @($i.items | Where-Object { $_.status -eq 'in_progress' })[0]
      return @('plano', $(if ($atual) { $atual.content } elseif ($i.advance) { 'próxima etapa' } else { 'atualizou o plano' }), '', '', '', '', $false)
    }
    'wrap_up$' { return @('conclui', $i.recap, '', '', '', '', $false) }
    '^mcp__([^_]+(?:_[^_]+)*?)__(.+)$' {
      $srv = $Matches[1] -replace '^[0-9a-f]{8}-.*', 'conector'; $fer = $Matches[2]
      return @('ferramenta', "$srv · $fer", "mcp:$($srv.ToLower())", 'mcp', $srv, $fer, $false)
    }
  }
  @('ferramenta', $n, "tool:$($n.ToLower())", 'ferramenta', $n, '', $false)
}

function Processar-Linha($st, $ln) {
  if ($ln.Length -lt 20 -or $ln -match '"isSidechain":\s*true') { return }
  if ($ln -match '"type":\s*"custom-title"') { try { $st.titulo = ($ln | ConvertFrom-Json).customTitle } catch {}; return }
  if ($ln -match '"type":\s*"last-prompt"') { try { $st.ultPrompt = ($ln | ConvertFrom-Json).lastPrompt } catch {}; return }
  if ($ln -match '"attachment":\s*\{\s*"type":\s*"(instructions|file|hook_success|compact_file_reference)"') {
    $tipo = $Matches[1]
    try { $o = $ln | ConvertFrom-Json } catch { return }
    $ts = Hora-Local $o.timestamp; $a = $o.attachment
    switch ($tipo) {
      'instructions' { foreach ($fx in @($a.files)) { Add-Fonte $st $ts (Eh-Memoria $fx.path) 'carregou' (Rotulo-Contexto $fx.path) } }
      'file' { if (Eh-Memoria $a.filename) { Add-Fonte $st $ts $true 'recordou' (Nome-Arq $a.filename) } else { Add-Fonte $st $ts $false 'reabriu' (Nome-Arq $a.filename) } }
      'compact_file_reference' { Add-Fonte $st $ts $false 'lembra de' (Nome-Arq $a.filename) }
      'hook_success' { if ($a.content) { Add-Fonte $st $ts $false 'hook' (($a.hookName -split ':')[0]) } }
    }
    return
  }
  $ehA = $ln -match '"type":\s*"assistant"'
  $ehU = (-not $ehA) -and ($ln -match '"type":\s*"user"')
  if (-not ($ehA -or $ehU)) { return }
  if ($ehU -and $ln -match '"tool_result"') {   # resultado de ferramenta: so interessa se falhou
    $st.ultK = 'resultado'; if ($ln -match '"timestamp":\s*"([^"]+)"') { $st.ultT = Hora-Local $Matches[1] }
    if ($ln -match '"is_error":\s*true' -and $ln -match '"timestamp":\s*"([^"]+)"') { Add-Evento $st (Hora-Local $Matches[1]) 'erro' 'uma ferramenta falhou; vai corrigir e tentar de novo' }
    return
  }
  try { $o = $ln | ConvertFrom-Json } catch { return }
  $ts = Hora-Local $o.timestamp
  if ($o.cwd) { $st.cwd = $o.cwd }
  $cont = $o.message.content
  if ($ehU) {
    $texto = if ($cont -is [string]) { $cont } else { (@($cont | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text })) -join ' ' }
    foreach ($mm in [regex]::Matches($texto, 'Contents of ([A-Za-z]:\\[^\r\n<>"]+?\.md) \(')) { $pp = $mm.Groups[1].Value; Add-Fonte $st $ts (Eh-Memoria $pp) 'carregou' (Rotulo-Contexto $pp) }
    $limpo = ($texto -replace '(?s)<system-reminder>.*?</system-reminder>', '' -replace '(?s)<([a-z_-]+)[^>]*>.*?</\1>', '').Trim()
    if ($limpo -match '^This session is being continued') { $st.vistos = @{}; foreach ($id in @($st.nos.Keys)) { $nx = $st.nos[$id]; if ($nx.k -in 'contexto', 'memoria' -and [datetime]$nx.ult -lt $ts.AddMinutes(-3)) { $st.nos.Remove($id) } }; Add-Evento $st $ts 'contexto' 'contexto cheio: compactou e retomou de um resumo'; return }
    if ($o.isMeta -or $limpo -match '^\[Request interrupted') { return }
    if ($limpo) { $st.pergunta = $limpo; $st.ultK = 'pergunta'; $st.ultT = $ts; Add-Evento $st $ts 'pergunta' $limpo }
    return
  }
  if ($o.message.model) { $st.modelo = $o.message.model }
  $u = $o.message.usage
  if ($u) {
    $c = [int]$u.input_tokens + [int]$u.cache_read_input_tokens + [int]$u.cache_creation_input_tokens
    if ($c -ne $st.ctx) { $st.ctx = $c; [void]$st.hist.Add($c); while ($st.hist.Count -gt 90) { $st.hist.RemoveAt(0) } }
    $mid = [string]$o.message.id   # a mesma mensagem vem em varias linhas (um bloco por linha) com o mesmo uso: conta uma vez
    if ($mid -and $mid -ne $st.ultMsg) { $st.ultMsg = $mid; [void]$st.uso.Add([pscustomobject]@{ t = $ts.ToString('s'); o = [int]$u.output_tokens; c = $c; r = [int]$u.cache_read_input_tokens }); while ($st.uso.Count -gt 600) { $st.uso.RemoveAt(0) } }
  }
  foreach ($b in @($cont)) {
    switch ($b.type) {
      'thinking' { if ($b.thinking) { Add-Evento $st $ts 'pensa' $b.thinking } }
      'text' {
        if ($b.text -match "^You've hit your .*limit") { Add-Evento $st $ts 'erro' 'limite de uso atingido: parou até liberar' }
        elseif ($b.text) { Add-Evento $st $ts 'responde' $b.text }
      }
      'tool_use' { $p = Passo-Ferramenta $b; Add-No $st $p[2] $p[3] $p[4] $p[5] $ts $p[6]; Add-Evento $st $ts $p[0] $p[1] $p[2] }
    }
  }
  $tipos = @($cont | ForEach-Object { $_.type })
  if ('tool_use' -in $tipos) { $st.ultK = 'ferramenta'; $st.ultT = $ts } elseif ('text' -in $tipos) { $st.ultK = 'texto'; $st.ultT = $ts }
}

function Resumo-Sessao($st, $fi, [int]$nEv = 45) {
  $cwd = $st.cwd
  $proj = if (-not $cwd) { '?' } elseif ($cwd -like '*scratch-workspaces*') { 'sem pasta' } else { Split-Path $cwd -Leaf }
  $perg = if ($st.ultPrompt -and $st.ultPrompt -notmatch '^This session is being continued') { $st.ultPrompt } else { $st.pergunta }
  $nos = @($st.nos.Values)
  $fontes = @($nos | Where-Object { $_.k -in 'contexto', 'memoria' } | Sort-Object ult -Descending)
  [pscustomobject]@{
    id = $fi.BaseName.Substring(0, [math]::Min(8, $fi.BaseName.Length))
    titulo = $(if ($st.titulo) { Corta $st.titulo 60 } else { 'sessão sem título' }); projeto = $proj
    ultima = $fi.LastWriteTime.ToString('s'); modelo = $st.modelo; contexto = $st.ctx
    ultk = $st.ultK; ultt = $(if ($st.ultT) { $st.ultT.ToString('s') } else { $null })
    pergunta = (Corta $perg 220)
    nctx = @($fontes | Where-Object { $_.k -eq 'contexto' }).Count; nmem = @($fontes | Where-Object { $_.k -eq 'memoria' }).Count
    refs = @($fontes | Select-Object -First 8 | ForEach-Object { $_.k.Substring(0, 1) + ':' + $_.r })
    passos = @($st.ev | Select-Object -Last 24 | ForEach-Object { [pscustomobject]@{ t = $_.t.Substring(11); k = $_.k; x = $_.x } })
    nos = @(@($fontes | Select-Object -First 14) + @($nos | Where-Object { $_.k -notin 'contexto', 'memoria' } | Sort-Object ult -Descending | Select-Object -First $(if ($nEv -ge 180) { 110 } else { 60 })) | Select-Object id, k, r, d, n, e, ini, ult)   # fontes sempre aparecem
    eventos = @($st.ev | Select-Object -Last $nEv | Select-Object t, k, x, no)
    ctxhist = @($st.hist | Select-Object -Last 60)
    uso = @($st.uso | Select-Object -Last ([math]::Max(40, $nEv * 2)))
  }
}

function Ler-Sessao($arq, [int]$nEv = 45) {
  $fi = Get-Item -LiteralPath $arq; $st = $CER_EST[$arq]
  if (-not $st -or $fi.Length -lt $st.off) {
    $st = Novo-Estado; $st.off = [long][math]::Max(0, $fi.Length - 2MB); $st.cortado = $st.off -gt 0; $CER_EST[$arq] = $st
    if ($st.off -gt 0) {   # sessao grande: as fontes carregadas no inicio (ou na ultima compactacao) seguem no contexto; varre o comeco so atras delas
      # em blocos de 4 MB reaproveitando o mesmo buffer (antes lia o comeco inteiro de uma vez: centenas de MB de RAM)
      $fs = [IO.File]::Open($arq, 'Open', 'Read', 'ReadWrite'); $buf = New-Object byte[] (4MB + 64); $resto = ''
      try {
        # 1) de tras para frente ate a ultima compactacao: o que veio antes dela ja saiu do contexto (sessao de 290 MB: de 14 s para <1 s)
        $ini = 0; $pos = $st.off
        while ($pos -gt 0) {
          $pos = [math]::Max(0, $pos - 4MB); $n = [int][math]::Min(4MB + 64, $st.off - $pos)   # 64 bytes de sobra: marca dividida entre dois blocos
          [void]$fs.Seek($pos, 'Begin'); $lidos = 0; while ($lidos -lt $n) { $r = $fs.Read($buf, $lidos, $n - $lidos); if ($r -le 0) { break }; $lidos += $r }
          if ([Text.Encoding]::UTF8.GetString($buf, 0, $lidos).IndexOf('":"This session is being continued') -ge 0) { $ini = [math]::Max(0, $pos - 4MB); break }   # um bloco antes: fontes carregadas logo antes da compactacao
        }
        # 2) para frente, a partir dali, so as linhas de fontes e de compactacao
        [void]$fs.Seek($ini, 'Begin'); $falta = $st.off - $ini
        while ($falta -gt 0) {
          $lidos = $fs.Read($buf, 0, [int][math]::Min([long]4MB, $falta)); if ($lidos -le 0) { break }; $falta -= $lidos
          $txt = $resto + [Text.Encoding]::UTF8.GetString($buf, 0, $lidos)
          $ult = $txt.LastIndexOf("`n"); if ($ult -lt 0) { $resto = $txt; continue }
          $resto = $txt.Substring($ult + 1); $txt = $txt.Substring(0, $ult)
          if ($txt.IndexOf('"attachment"') -lt 0 -and $txt.IndexOf('This session is being continued') -lt 0) { continue }
          foreach ($ln in ($txt -split "`n")) {
            if ($ln -match '"attachment":\s*\{\s*"type":\s*"(instructions|file|hook_success|compact_file_reference)"' -or ($ln -match '"type":\s*"user"' -and $ln -match 'This session is being continued')) { Processar-Linha $st $ln }
          }
        }
      } finally { $fs.Close(); $buf = $null; $txt = $null; $resto = $null }
    }
  }
  if ($fi.Length -gt $st.off) {
    $fs = [IO.File]::Open($arq, 'Open', 'Read', 'ReadWrite')
    try { [void]$fs.Seek($st.off, 'Begin'); $buf = New-Object byte[] ($fi.Length - $st.off); $lidos = $fs.Read($buf, 0, $buf.Length) } finally { $fs.Close() }
    $fimL = if ($lidos -gt 0) { [Array]::LastIndexOf($buf, [byte]10, $lidos - 1) } else { -1 }
    if ($fimL -ge 0) {
      $ls = [Text.Encoding]::UTF8.GetString($buf, 0, $fimL + 1) -split "`n"; $st.off += $fimL + 1
      $i0 = if ($st.cortado) { 1 } else { 0 }; $st.cortado = $false   # primeira linha veio cortada
      for ($i = $i0; $i -lt $ls.Count; $i++) { Processar-Linha $st $ls[$i] }
    }
  }
  Resumo-Sessao $st $fi $nEv
}

function Titulo-Rapido($a) {
  $ch = "$($a.FullName)|$($a.LastWriteTime.Ticks)"
  if ($CER_TIT.ContainsKey($ch)) { return $CER_TIT[$ch] }
  $t = $null
  $fs = [IO.File]::Open($a.FullName, 'Open', 'Read', 'ReadWrite')
  try { $ini = [math]::Max(0, $fs.Length - 300KB); [void]$fs.Seek($ini, 'Begin'); $buf = New-Object byte[] ($fs.Length - $ini); $n = $fs.Read($buf, 0, $buf.Length) } finally { $fs.Close() }
  foreach ($m in [regex]::Matches([Text.Encoding]::UTF8.GetString($buf, 0, $n), '"customTitle":\s*"((?:[^"\\]|\\.)+)"')) { $t = $m.Groups[1].Value }
  $r = if ($t) { Corta ([regex]::Unescape($t)) 50 } else { 'sessão sem título' }
  $CER_TIT[$ch] = $r; $r
}

# sessao mais recente sempre completa; outras ativas nos ultimos 30 min tambem (ate 3); o resto so o titulo
$CER_LISTA = @(); $CER_LISTA_EM = [datetime]::MinValue; $CER_ASS = ''; $CER_ULT = $null
# assinatura barata das sessoes recentes: so tamanho/data dos arquivos (re-lista a pasta a cada 5 s para achar sessoes novas)
function Assinatura-Cerebro {
  if (((Get-Date) - $script:CER_LISTA_EM).TotalSeconds -ge 5) {
    $raiz = Join-Path $HOME '.claude\projects'
    $script:CER_LISTA = @(Get-ChildItem -LiteralPath $raiz -Filter *.jsonl -Recurse -Depth 1 -File -ErrorAction SilentlyContinue |
                          Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-2) } | Sort-Object LastWriteTime -Descending | Select-Object -First 8 | ForEach-Object FullName)
    $script:CER_LISTA_EM = Get-Date
  }
  ($script:CER_LISTA | ForEach-Object { $f = [IO.FileInfo]$_; if ($f.Exists) { "$($f.Length):$($f.LastWriteTimeUtc.Ticks)" } }) -join '|'
}
function Ler-Cerebro([switch]$SoSeMudou) {
  $ass = Assinatura-Cerebro
  if ($SoSeMudou -and $script:CER_ULT -and $ass -eq $script:CER_ASS) { return $script:CER_ULT }   # nada novo: nao rele nem remonta
  $arqs = @($script:CER_LISTA | ForEach-Object { [IO.FileInfo]$_ } | Where-Object Exists | Sort-Object LastWriteTime -Descending | Select-Object -First 5)
  foreach ($kk in @($CER_EST.Keys)) { if ($kk -notin @($arqs | ForEach-Object FullName)) { $CER_EST.Remove($kk) } }   # esquece sessoes que sairam da lista
  if ($CER_TIT.Count -gt 50) { $CER_TIT.Clear() }
  $sess = @(); $k = 0
  foreach ($a in $arqs) {
    $ativa = ($k -eq 0) -or (((Get-Date) - $a.LastWriteTime).TotalMinutes -lt 30)
    if ($ativa -and $k -lt 3) { $sess += Ler-Sessao $a.FullName $(if ($k -eq 0) { 400 } else { 40 }) }   # principal: historico maior (linha do tempo da sessao na pagina)
    else { $sess += [pscustomobject]@{ titulo = (Titulo-Rapido $a); ultima = $a.LastWriteTime.ToString('s') } }
    $k++
  }
  $r = [pscustomobject]@{ maquina = $Me; v = 3; gerado = (Get-Date).ToString('s'); sessoes = $sess }
  $script:CER_ASS = $ass; $script:CER_ULT = $r; $r
}

function Gravar-Cerebro($dados = $null) {
  if (-not $dados) { $dados = Ler-Cerebro }
  $arq = Join-Path (Pasta-Cerebro) "$Me.json"; $tmp = "$arq.$PID.tmp"
  [IO.File]::WriteAllText($tmp, ($dados | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding $false))
  Move-Item -LiteralPath $tmp -Destination $arq -Force
  Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue
}

# ===================== ALERTAS NO CELULAR (ntfy.sh) =====================
# Cada batimento avalia os alertas DESTA maquina; a maquina mais forte online tambem vigia as outras (vigia cruzado).
# Antispam: avisa so na mudanca, lembra depois de 2 h (critico) ou 8 h (atencao), avisa "Resolvido",
# e no horario de silencio (23h-7h) so passa critico. Estado e historico em <Motor Duplo>\alertas\.
# Config (vai pelo git privado, igual nas 4 maquinas): motor-alertas.json { ligado, servidor, topico, silencio_inicio, silencio_fim }
# Resumo do dia: 1x por dia a partir das 8h (resumo_hora no json), pela maquina lider; na hora: motor.ps1 -Resumo
# Aviso manual (ex.: fim de render):  motor.ps1 -Avisar "render do short terminou" [-Prioridade 4]
$CfgAlertas = Join-Path $Sync 'motor-alertas.json'

function Config-Alertas {
  if (-not (Test-Path $CfgAlertas)) { return $null }
  $c = Get-Content $CfgAlertas -Raw -Encoding UTF8 | ConvertFrom-Json
  if (-not $c.ligado -or -not $c.topico) { return $null }
  $c
}
function Pasta-Alertas { $p = Join-Path (Split-Path (Pasta-Estado)) 'alertas'; New-Item -ItemType Directory -Force $p | Out-Null; $p }
function Em-Silencio($cfg) {
  $h = (Get-Date).Hour; $i = [int]$cfg.silencio_inicio; $f = [int]$cfg.silencio_fim
  if ($i -gt $f) { ($h -ge $i) -or ($h -lt $f) } else { ($h -ge $i) -and ($h -lt $f) }
}

function Enviar-Celular($cfg, $titulo, $texto, [int]$prio = 3, $tags = @()) {
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch {}   # TLS 1.2 no PS 5.1
  $corpo = [ordered]@{ topic = $cfg.topico; title = $titulo; message = $texto; priority = $prio; tags = @($tags) } | ConvertTo-Json -Compress
  try {
    Invoke-RestMethod -Method Post -Uri $cfg.servidor -Body ([Text.Encoding]::UTF8.GetBytes($corpo)) `
      -ContentType 'application/json; charset=utf-8' -TimeoutSec 8 -UseBasicParsing -ErrorAction Stop | Out-Null
    $log = Join-Path (Pasta-Alertas) "enviados-$Me.log"
    [IO.File]::AppendAllText($log, ('{0}|{1}|{2}|{3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Me, $prio, $titulo) + "`r`n", (New-Object Text.UTF8Encoding $false))
    $true
  } catch { $false }
}

# alerta = @(prioridade 1-5, titulo, texto, tags ntfy, info)   info = sem lembrete e sem "Resolvido"
function Alertas-Locais($e) {
  $a = [ordered]@{}
  if ($null -ne $e.bateria_pct -and $e.bateria_ok -ne $false) {
    if (-not $e.na_tomada -and $e.bateria_pct -le 20) { $a['bat'] = @(5, "${Me}: bateria $($e.bateria_pct)%", 'Ligue na tomada agora.', @('battery', 'rotating_light'), $false) }
    elseif (-not $e.na_tomada -and $e.bateria_pct -le 35) { $a['bat'] = @(3, "${Me}: bateria $($e.bateria_pct)%", 'Está ficando baixa.', @('battery'), $false) }
    elseif ($e.na_tomada -and $e.bateria_pct -ge 100) { $a['cheia'] = @(2, "${Me}: bateria carregada (100%)", 'Pode tirar da tomada.', @('electric_plug'), $true) }
  }
  foreach ($d in $e.discos) {
    if ($d.letra -eq $e.gdrive) {
      if ($d.total_gb -and $d.livre_gb / $d.total_gb -lt 0.10) { $a['drive'] = @(3, "Google Drive com $($d.livre_gb) GB livres", "Visto pelo $Me.", @('cloud'), $false) }
      continue
    }
    $uso = [int](100 * (1 - $d.livre_gb / [math]::Max($d.total_gb, 1)))
    if ($uso -ge 95) { $a["disco$($d.letra)"] = @(5, "${Me}: disco $($d.letra) $uso% cheio", "Só $($d.livre_gb) GB livres.", @('floppy_disk', 'rotating_light'), $false) }
    elseif ($uso -ge 90) { $a["disco$($d.letra)"] = @(3, "${Me}: disco $($d.letra) $uso% cheio", "Restam $($d.livre_gb) GB.", @('floppy_disk'), $false) }
  }
  if ($script:SemDrive) { $a['gdrive'] = @(4, "${Me}: Google Drive parado", 'O Drive para computador não está rodando: o espelho falha e as outras máquinas param de ver esta. Abra o Google Drive.', @('cloud', 'warning'), $false) }
  if ($e.saude_disco -eq 'falha') { $a['smart'] = @(5, "${Me}: disco com FALHA (SMART)", 'Faça backup já.', @('rotating_light'), $false) }
  elseif ($e.saude_disco -eq 'atencao') { $a['smart'] = @(3, "${Me}: disco pede atenção (SMART)", 'Confira o disco e o backup.', @('warning'), $false) }
  if ($e.temp_c -ge 85) { $a['temp'] = @(5, "${Me}: $($e.temp_c)°C", 'Temperatura alta.', @('fire'), $false) }
  # sync/espelho: so e problema com erro ou se o Claude esta aberto e eles nao rodam (gatilho quebrado)
  $ds = Data-Log $e.sync.hora; $de = Data-Log $e.espelho.hora
  if ($e.sync.erros) { $a['sync'] = @(4, "${Me}: sync com erro", 'Veja ~/.claude-sync/sync.log', @('arrows_counterclockwise'), $false) }
  elseif ($e.claude -gt 0 -and (-not $ds -or ((Get-Date) - $ds).TotalHours -ge 2)) { $a['sync'] = @(3, "${Me}: sync parado", 'O Claude está aberto e o sync não roda há mais de 2 h.', @('arrows_counterclockwise'), $false) }
  if ($e.espelho.erros) { $a['espelho'] = @(4, "${Me}: espelho com $($e.espelho.erros) falha(s)", 'Veja ~/.claude-sync/espelho.log', @('file_folder'), $false) }
  elseif ($e.claude -gt 0 -and (-not $de -or ((Get-Date) - $de).TotalHours -ge 6)) { $a['espelho'] = @(3, "${Me}: espelho parado", 'O espelho de projetos não roda há mais de 6 h.', @('file_folder'), $false) }
  # CPU travada: 5 batimentos seguidos (~10 min) acima de 95%
  $h = @($e.cpu_hist)
  if ($h.Count -ge 5 -and @($h | Select-Object -Last 5 | Where-Object { [int]$_ -lt 95 }).Count -eq 0) {
    $top = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process | Where-Object { $_.Name -notin '_Total', 'Idle' } |
           Sort-Object PercentProcessorTime -Descending | Select-Object -First 1
    $a['cpu'] = @(3, "${Me}: CPU travada em 95%+", "Há ~10 min. Maior consumo: $($top.Name -replace '#\d+$', '').", @('fire'), $false)
  }
  if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
    $a['reboot'] = @(2, "${Me}: Windows pede reinício", 'Tem atualização esperando reiniciar.', @('arrows_counterclockwise'), $true)
  }
  $a
}

function Lider-Online($todos) {
  # a maquina mais forte (benchmark) entre as online; empate pelo nome
  $vivos = @($todos | Where-Object { ((Get-Date) - [datetime]$_.visto).TotalMinutes -lt 5 })
  ($vivos | Sort-Object @{ e = { -[double]$_.potencia.cpu_todas } }, maquina | Select-Object -First 1).maquina
}
function Ler-Estados { @(Get-ChildItem -LiteralPath (Pasta-Estado) -Filter *.json | ForEach-Object { Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } | Where-Object maquina) }

function Montar-Resumo {
  $todos = Ler-Estados; $pa = Pasta-Alertas
  $usados = @{}; $linhas = @(); $on = 0
  $slots = @()
  foreach ($f in $FROTA) {
    $m = $todos | Where-Object { -not $usados[$_.maquina] -and ($_.maquina -eq $f.id -or (-not $f.id -and $_.modelo -like $f.casa)) } | Select-Object -First 1
    if ($m) { $usados[$m.maquina] = $true }
    $slots += , @($f.rotulo, $m)
  }
  foreach ($m in $todos) { if (-not $usados[$m.maquina]) { $slots += , @($m.maquina, $m) } }
  foreach ($s in $slots) {
    $n = $s[0]; $m = $s[1]
    if (-not $m) { $linhas += "· $n — sem dados"; continue }
    $visto = [datetime]$m.visto
    if (((Get-Date) - $visto).TotalMinutes -lt 5) {
      $on++
      $ram = [int](100 * $m.ram_usada_gb / [math]::Max([double]$m.ram_total_gb, 1))
      $pior = @($m.discos | Where-Object { $_.letra -ne $m.gdrive } | ForEach-Object { [pscustomobject]@{ l = $_.letra; u = [int](100 * (1 - $_.livre_gb / [math]::Max($_.total_gb, 1))) } } | Sort-Object u -Descending)[0]
      $up = if ($m.ligado_desde) { $d = (Get-Date) - [datetime]$m.ligado_desde; if ($d.TotalDays -ge 1) { '{0}d{1:00}h' -f [int][math]::Floor($d.TotalDays), $d.Hours } else { '{0}h{1:00}' -f $d.Hours, $d.Minutes } } else { '?' }
      $bat = if (-not $m.na_tomada -and $null -ne $m.bateria_pct) { " · bateria $($m.bateria_pct)%" } else { '' }
      $linhas += "● $n — CPU $($m.cpu_pct)% · RAM $ram% · $($pior.l) $($pior.u)% · ligado $up$bat"
    } else {
      $bat = if (-not $m.na_tomada -and $null -ne $m.bateria_pct) { " · última bateria $($m.bateria_pct)%" } else { '' }
      $linhas += "○ $n — offline há $(Ha $visto)$bat"
    }
  }
  # sincronia das maquinas online
  $sinc = @()
  foreach ($m in @($todos | Where-Object { ((Get-Date) - [datetime]$_.visto).TotalMinutes -lt 5 })) {
    $ds = Data-Log $m.sync.hora; $de = Data-Log $m.espelho.hora
    if ($m.sync.erros) { $sinc += "$($m.maquina): sync com erro" } elseif ($ds -and ((Get-Date) - $ds).TotalHours -ge 24) { $sinc += "$($m.maquina): sync parado há $(Ha $ds)" }
    if ($m.espelho.erros) { $sinc += "$($m.maquina): espelho com $($m.espelho.erros) falha(s)" } elseif ($de -and ((Get-Date) - $de).TotalHours -ge 48) { $sinc += "$($m.maquina): espelho parado há $(Ha $de)" }
  }
  $txtSinc = if ($sinc.Count) { 'Sincronia: ' + ($sinc -join '; ') } else { 'Sincronia: sync e espelho em dia' }
  # internet nas ultimas 24 h
  $csv = Join-Path $pa 'quedas-internet.csv'; $q = @()
  if (Test-Path $csv) { $q = @(Import-Csv $csv -Delimiter ';' | Where-Object { $_.fim -and ((Get-Date) - [datetime]$_.fim).TotalHours -le 24 }) }
  $txtNet = if ($q.Count) { "Internet: $($q.Count) queda(s) em 24 h, $(($q | Measure-Object minutos -Sum).Sum) min fora" } else { 'Internet: sem quedas em 24 h' }
  # Google Drive
  $gd = $todos | ForEach-Object { $m = $_; $m.discos | Where-Object { $_.letra -eq $m.gdrive } } | Select-Object -First 1
  $txtDrive = if ($gd) { "Google Drive: $($gd.livre_gb) GB livres de $($gd.total_gb)" } else { $null }
  # alertas ainda ativos (estado salvo pelo antispam)
  $ativos = @()
  foreach ($f in @(Get-ChildItem -LiteralPath $pa -Filter 'estado-*.json')) {
    $j = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($j) { foreach ($p in $j.PSObject.Properties) { if (-not $p.Value.info) { $ativos += $p.Value.titulo } } }
  }
  $ativos = @($ativos | Sort-Object -Unique)
  $tit = "Bom dia · $on/$($slots.Count) online · " + $(if ($ativos.Count) { "$($ativos.Count) alerta(s) ativo(s)" } else { 'tudo ok' })
  $corpo = @($linhas) + '' + $txtSinc + $txtNet
  if ($txtDrive) { $corpo += $txtDrive }
  if ($ativos.Count) { $corpo += ''; $corpo += 'Alertas ativos:'; $corpo += ($ativos | ForEach-Object { "▲ $_" }) }
  @{ titulo = $tit; texto = ($corpo -join "`n"); alerta = [bool]$ativos.Count }
}

function Resumo-Diario($cfg, [switch]$Agora) {
  $pa = Pasta-Alertas; $arq = Join-Path $pa 'resumo.json'; $hoje = Get-Date -Format 'yyyy-MM-dd'
  if (-not $Agora) {
    $hora = if ($null -ne $cfg.resumo_hora) { [int]$cfg.resumo_hora } else { 8 }
    if ((Get-Date).Hour -lt $hora -or (Get-Date).Hour -ge 22) { return }
    if ((Lider-Online (Ler-Estados)) -ne $Me) { return }
    if ((Test-Path $arq) -and (Get-Content $arq -Raw -Encoding UTF8 | ConvertFrom-Json).data -eq $hoje) { return }
  }
  $r = Montar-Resumo
  if (Enviar-Celular $cfg $r.titulo $r.texto 3 @($(if ($r.alerta) { 'partly_sunny' } else { 'sunny' }))) {
    if (-not $Agora) { [IO.File]::WriteAllText($arq, (@{ data = $hoje; por = $Me; hora = (Get-Date -Format 'HH:mm') } | ConvertTo-Json -Compress)) }
    $true
  } else { $false }
}

function Alertas-Vigia {
  # so a maquina mais forte online vigia as outras (nao duplica aviso)
  $todos = Ler-Estados
  if ((Lider-Online $todos) -ne $Me) { return $null }
  $a = [ordered]@{}
  foreach ($m in $todos) {
    if ($m.maquina -eq $Me) { continue }
    $min = ((Get-Date) - [datetime]$m.visto).TotalMinutes
    if ($min -lt 15 -or $min -gt 1440) { continue }
    # fechar a tampa nao e problema: so avisa se descarregou ou caiu com tarefa pesada rodando
    $pesados = @($m.pesados | Where-Object { $_ -notlike 'chrome*' })
    $txt = $null; $p = 3
    if ($null -ne $m.bateria_pct -and $m.bateria_ok -ne $false -and -not $m.na_tomada -and $m.bateria_pct -le 12) { $txt = "Último sinal com bateria em $($m.bateria_pct)%: provavelmente descarregou."; $p = 4 }
    elseif ($pesados.Count) { $txt = "Caiu com tarefa rodando ($($pesados -join ', '))." }
    if ($txt) { $a["off-$($m.maquina)"] = @($p, "$($m.maquina) sem sinal", "Há $(Ha ([datetime]$m.visto)). $txt", @('warning'), $false) }
  }
  $a
}

function Ja-Enviado($titulo, [int]$horas = 6) {
  # outra maquina ja mandou o mesmo aviso? (o estado no Drive demora a sincronizar entre as maquinas)
  $lim = (Get-Date).AddHours(-$horas)
  foreach ($f in @(Get-ChildItem -LiteralPath (Pasta-Alertas) -Filter 'enviados-*.log')) {
    foreach ($ln in @(Get-Content $f.FullName -Tail 50 -Encoding UTF8)) {
      $c = $ln.Split('|'); if ($c.Count -ge 4 -and $c[3] -eq $titulo -and (Data-Log $c[0]) -gt $lim) { return $true }
    }
  }
  $false
}

function Tratar-Alertas($arq, $atuais, $cfg, [bool]$online, [switch]$Compartilhado) {
  $st = [ordered]@{}
  if (Test-Path $arq) { $j = Get-Content $arq -Raw -Encoding UTF8 | ConvertFrom-Json; if ($j) { foreach ($p in $j.PSObject.Properties) { $st[$p.Name] = $p.Value } } }
  $agora = Get-Date; $quieto = Em-Silencio $cfg
  foreach ($k in @($atuais.Keys)) {
    $al = $atuais[$k]; $s = $st[$k]
    if (-not $s) { $s = [pscustomobject]@{ desde = $agora.ToString('s'); enviado = $null; ausente = 0; info = [bool]$al[4]; prio = $al[0]; titulo = $al[1] } }
    $s.ausente = 0; $s.titulo = $al[1]; $s.prio = $al[0]
    $lembrete = if ($al[0] -ge 5) { 2 } else { 8 }
    $deve = (-not $s.enviado) -or ((-not $s.info) -and ($agora - [datetime]$s.enviado).TotalHours -ge $lembrete)
    if ($deve -and $online -and ((-not $quieto) -or $al[0] -ge 5)) {
      $tit = if ($s.enviado) { "Lembrete · $($al[1])" } else { $al[1] }
      if ($Compartilhado -and (Ja-Enviado $tit)) { $s.enviado = $agora.ToString('s') }
      elseif (Enviar-Celular $cfg $tit $al[2] $al[0] $al[3]) { $s.enviado = $agora.ToString('s') }
    }
    $st[$k] = $s
  }
  foreach ($k in @($st.Keys)) {
    if ($atuais.Contains($k)) { continue }
    $s = $st[$k]; $s.ausente = [int]$s.ausente + 1
    if ($s.ausente -lt 2) { continue }   # 2 batimentos sem o problema: evita pisca-pisca
    if ($s.enviado -and -not $s.info -and -not $quieto) {
      if (-not $online) { continue }   # espera a internet para avisar
      if (-not ($Compartilhado -and (Ja-Enviado "Resolvido · $($s.titulo)"))) { [void](Enviar-Celular $cfg "Resolvido · $($s.titulo)" "Normalizou às $($agora.ToString('HH:mm')) (desde $(([datetime]$s.desde).ToString('dd/MM HH:mm')))." 2 @('white_check_mark')) }
    }
    $st.Remove($k)
  }
  [IO.File]::WriteAllText($arq, ($st | ConvertTo-Json -Depth 4 -Compress), (New-Object Text.UTF8Encoding $false))
}

function Vigiar-Internet($e, $cfg, [bool]$online) {
  # sem internet nao da para avisar: anota o inicio e avisa quando volta, com a duracao (bom para cobrar a operadora)
  $pa = Pasta-Alertas; $arq = Join-Path $pa "internet-$Me.json"
  $caiu = [bool]$e.rede.ip -and ($null -eq $e.rede.ping_ms)   # conectado na rede, mas sem internet (sem rede = fora de casa, nao conta)
  if ($caiu) { if (-not (Test-Path $arq)) { [IO.File]::WriteAllText($arq, (@{ desde = $e.visto } | ConvertTo-Json -Compress)) }; return }
  if (-not (Test-Path $arq)) { return }
  if (-not $online) { return }
  $ini = [datetime](Get-Content $arq -Raw -Encoding UTF8 | ConvertFrom-Json).desde; $fim = Get-Date
  if ($ini -lt [datetime]$e.ligado_desde) { Remove-Item -LiteralPath $arq; return }   # comecou antes do boot: foi desligamento/reboot
  $min = [math]::Max(1, [int]($fim - $ini).TotalMinutes)
  $csv = Join-Path $pa 'quedas-internet.csv'
  if (-not (Test-Path $csv)) { [IO.File]::WriteAllText($csv, "maquina;inicio;fim;minutos`r`n") }
  [IO.File]::AppendAllText($csv, "$Me;$($ini.ToString('yyyy-MM-dd HH:mm'));$($fim.ToString('yyyy-MM-dd HH:mm'));$min`r`n")
  if (-not (Em-Silencio $cfg)) { [void](Enviar-Celular $cfg "${Me}: internet voltou" "Ficou fora ~$min min (de $($ini.ToString('HH:mm')) a $($fim.ToString('HH:mm'))). Registrado em quedas-internet.csv." 3 @('globe_with_meridians')) }
  Remove-Item -LiteralPath $arq
}

function Processar-Alertas($e) {
  $cfg = Config-Alertas; if (-not $cfg) { return }
  $mtx = New-Object Threading.Mutex($false, 'Local\MotorDuploAlertas')
  try { if (-not $mtx.WaitOne(0)) { return } } catch [Threading.AbandonedMutexException] {}
  try {
    $online = [bool]($e.rede.ip) -and ($null -ne $e.rede.ping_ms)
    $pa = Pasta-Alertas
    Vigiar-Internet $e $cfg $online
    $loc = Alertas-Locais $e; try { foreach ($kv in (Alertas-IA).GetEnumerator()) { $loc[$kv.Key] = $kv.Value } } catch {}
    Tratar-Alertas (Join-Path $pa "estado-$Me.json") $loc $cfg $online
    $v = Alertas-Vigia
    if ($null -ne $v) { Tratar-Alertas (Join-Path $pa 'estado-vigia.json') $v $cfg $online -Compartilhado }
    if ($online) { [void](Resumo-Diario $cfg) }   # bom-dia: 1x por dia, depois das 8h, pela maquina lider
  } finally { $mtx.ReleaseMutex() }
}

function Data-Log($h) { if ($h) { try { [datetime]::ParseExact($h, 'yyyy-MM-dd HH:mm:ss', $null) } catch { $null } } }
function Ha($t) {   # usado pelos alertas e pelo painel
  $s = [math]::Max(0, ((Get-Date) - $t).TotalSeconds)   # relogios podem diferir alguns segundos
  if ($s -lt 5) { return 'agora' }
  if ($s -lt 90) { "$([int]$s) s" } elseif ($s -lt 5400) { "$([int]($s / 60)) min" } elseif ($s -lt 172800) { "$([int]($s / 3600)) h" } else { "$([int]($s / 86400)) d" }
}

# ===================== FILA DE TAREFAS (Fase 2: o motor duplo de verdade) =====================
# Cada maquina roda "motor.ps1 -Trabalhador" (escondido). Tarefas entram em <Motor Duplo>\fila\pendente como JSON
# ("motor.ps1 -Enviar <receita> -Entrada <arquivo>"). Todos os trabalhadores calculam a MESMA escolha a partir dos
# dados no Drive (potencia do benchmark x CPU livre agora, na tomada ou nao, ja ocupada ou nao) e so a escolhida pega.
# Se a escolhida nao pegar em 3 min (desligou, Drive atrasado), qualquer maquina que tenha a receita pega.
# SEGURANCA: a tarefa so diz o NOME da receita e os arquivos. O comando de verdade vem do motor-receitas.json LOCAL
# de cada maquina (fora do git): uma tarefa plantada no Drive nao executa nada que voce nao definiu. Os arquivos
# precisam estar dentro do Google Drive ("drive:<caminho>", recusa ".."), e o programa roda sem shell.
$CfgReceitas = Join-Path $Sync 'motor-receitas.json'
function Pasta-Fila([string]$sub) { $p = Join-Path (Split-Path (Pasta-Estado)) "fila\$sub"; New-Item -ItemType Directory -Force $p | Out-Null; $p }
function Ler-Receitas {
  $r = @{}; if (-not (Test-Path $CfgReceitas)) { return $r }
  foreach ($x in @((Get-Content $CfgReceitas -Raw -Encoding UTF8 | ConvertFrom-Json).receitas)) { if ($x.nome -and $x.programa) { $r[$x.nome] = $x } }
  $r
}
function Para-Drive($p) {   # caminho local -> "drive:<relativo>": o mesmo arquivo em qualquer maquina com o Drive
  $raiz = Raiz-Drive; if (-not $raiz) { throw 'Google Drive para computador não encontrado nesta máquina.' }
  $full = [IO.Path]::GetFullPath($p)
  if (-not $full.StartsWith($raiz + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "O arquivo precisa estar dentro do Google Drive ($raiz): $full" }
  'drive:' + $full.Substring($raiz.Length + 1)
}
function De-Drive($d) {   # "drive:<relativo>" -> caminho desta maquina; recusa o que sair do Drive
  if ("$d" -notlike 'drive:*') { throw "Caminho inválido na tarefa: $d" }
  $raiz = Raiz-Drive; if (-not $raiz) { throw 'Sem Google Drive nesta máquina.' }
  $full = [IO.Path]::GetFullPath((Join-Path $raiz "$d".Substring(6)))
  if (-not $full.StartsWith($raiz + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "Caminho fora do Drive recusado: $d" }
  $full
}
function Pontuar-Maquina($est, $trab, [string]$tipo) {   # quanto trabalho a maquina rende AGORA
  $pot = if ($est) { $est.potencia } else { $null }
  $base = if ($tipo -eq 'video' -and $pot -and $pot.video_qsv_fps) { 1000 * [double]$pot.video_qsv_fps } elseif ($pot -and $pot.cpu_todas) { [double]$pot.cpu_todas } else { 1 }   # sem benchmark: ultima opcao
  $livre = [math]::Max(0.05, 1 - [double]$trab.cpu_pct / 100)
  if ($est -and $est.na_tomada -eq $false) { $base *= 0.5 }   # na bateria rende menos e gasta a bateria
  if ($trab.rodando) { $livre *= 0.25 }                         # ja esta com uma tarefa
  [math]::Round($base * $livre, 1)
}
function Ler-Trabalhadores {   # trabalhadores vivos: batimento proprio a cada 10 s
  @(Get-ChildItem -LiteralPath (Pasta-Fila 'trabalhadores') -Filter *.json | ForEach-Object { try { Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} } |
    Where-Object { $_ -and ((Get-Date) - [datetime]$_.visto).TotalSeconds -lt 90 })
}
function Escolher-Maquina($tarefa, $trabs, $estados) {
  $aptos = @($trabs | Where-Object { $tarefa.receita -in @($_.receitas) -and (-not $tarefa.maquina -or $_.maquina -eq $tarefa.maquina) })
  if (-not $aptos) { return $null }
  ($aptos | Sort-Object @{ e = { $t = $_; -(Pontuar-Maquina ($estados | Where-Object maquina -eq $t.maquina | Select-Object -First 1) $t $tarefa.tipo) } }, maquina | Select-Object -First 1).maquina
}
function Gravar-Json($obj, $arq) { $tmp = "$arq.$PID.tmp"; [IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 5 -Compress), (New-Object Text.UTF8Encoding $false)); Move-Item -LiteralPath $tmp -Destination $arq -Force }
function Cpu-Agora { [int]((Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average) }
function Sinal-Trabalhador($receitas, $rodando = $null) {
  Gravar-Json ([ordered]@{ maquina = $Me; visto = (Get-Date).ToString('s'); receitas = @($receitas.Keys | Sort-Object); cpu_pct = (Cpu-Agora); rodando = $rodando }) (Join-Path (Pasta-Fila 'trabalhadores') "$Me.json")
}
function Enviar-Tarefa([string]$receita, [string]$entrada, [string]$saida, [string]$maquina) {
  if (-not (Test-Path -LiteralPath $entrada)) { throw "Arquivo de entrada não existe: $entrada" }
  $r = (Ler-Receitas)[$receita]
  if (-not $saida) {   # padrao: ao lado da entrada, com o nome da receita
    $ext = if ($r -and $r.extensao) { $r.extensao } else { [IO.Path]::GetExtension($entrada) }
    $saida = Join-Path (Split-Path $entrada) ([IO.Path]::GetFileNameWithoutExtension($entrada) + ".$receita$ext")
  }
  $id = (Get-Date).ToString('yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
  $t = [ordered]@{ id = $id; receita = $receita; tipo = $(if ($r -and $r.tipo) { $r.tipo } else { 'cpu' }); arquivos = [ordered]@{ entrada = (Para-Drive $entrada); saida = (Para-Drive $saida) }
                   maquina = $(if ($maquina) { $maquina } else { $null }); por = $Me; criado = (Get-Date).ToString('s') }
  Gravar-Json $t (Join-Path (Pasta-Fila 'pendente') "$id.json")
  $quem = Escolher-Maquina ([pscustomobject]$t) (Ler-Trabalhadores) (Ler-Estados)
  [pscustomobject]@{ id = $id; quem = $quem; saida = $saida }
}
function Executar-Tarefa($t, $arqRod, $receitas) {
  $r = $receitas[$t.receita]; $ini = Get-Date; $codigo = -1; $erro = $null
  $t | Add-Member -Force -NotePropertyName maquina_exec -NotePropertyValue $Me
  $t | Add-Member -Force -NotePropertyName inicio -NotePropertyValue $ini.ToString('s')
  Gravar-Json $t $arqRod; Sinal-Trabalhador $receitas $t.id
  $log = [IO.Path]::ChangeExtension($arqRod, '.log')
  try {
    $vals = @{}; foreach ($p in $t.arquivos.PSObject.Properties) { $vals[$p.Name] = De-Drive $p.Value }
    if (-not (Test-Path -LiteralPath $vals.entrada)) { throw "a entrada ainda não chegou nesta máquina pelo Drive: $($vals.entrada)" }
    if ($vals.saida) { New-Item -ItemType Directory -Force (Split-Path $vals.saida) | Out-Null }
    $argv = @(foreach ($a in @($r.argumentos)) { $x = "$a"; foreach ($k in $vals.Keys) { $x = $x.Replace("{$k}", $vals[$k]) }; if ($x -match '\{\w+\}') { throw "a receita usa $($Matches[0]), que a tarefa não tem" }; $x })
    $prog = (Get-Command $r.programa -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $linha = ($argv | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '   # cada argumento entre aspas: nada vira comando
    $p = Start-Process -FilePath $prog -ArgumentList $linha -WindowStyle Hidden -PassThru -RedirectStandardError $log -RedirectStandardOutput "$log.out"
    $null = $p.Handle; try { $p.PriorityClass = 'BelowNormal' } catch {}   # a maquina segue usavel enquanto trabalha
    $limite = $ini.AddMinutes($(if ($r.tempo_max_min) { [int]$r.tempo_max_min } else { 180 }))
    while (-not $p.HasExited) {
      if ((Get-Date) -gt $limite) { try { $p.Kill() } catch {}; throw "passou do tempo máximo da receita ($([int]($limite - $ini).TotalMinutes) min)" }
      Start-Sleep -Seconds 5; Sinal-Trabalhador $receitas $t.id
    }
    $p.WaitForExit(); $codigo = $p.ExitCode
    if ($codigo -ne 0) { $erro = "o programa saiu com código $codigo (veja o .log)" }
    elseif ($vals.saida -and -not (Test-Path -LiteralPath $vals.saida)) { $erro = 'o programa terminou mas não gerou a saída' }
  } catch { $erro = $_.Exception.Message }
  $fim = Get-Date; $dur = [int]($fim - $ini).TotalSeconds
  foreach ($kv in @(@('fim', $fim.ToString('s')), @('duracao_s', $dur), @('codigo', $codigo), @('erro', $erro))) { $t | Add-Member -Force -NotePropertyName $kv[0] -NotePropertyValue $kv[1] }
  $destino = Pasta-Fila $(if ($erro) { 'falhou' } else { 'feito' })
  Gravar-Json $t (Join-Path $destino "$($t.id).json"); Remove-Item -LiteralPath $arqRod -ErrorAction SilentlyContinue
  foreach ($l in @($log, "$log.out")) { if (Test-Path -LiteralPath $l) { Move-Item -LiteralPath $l -Destination $destino -Force -ErrorAction SilentlyContinue } }
  $cfg = Config-Alertas
  if ($cfg) {
    $nome = Split-Path ("$($t.arquivos.entrada)".Substring(6)) -Leaf; $tempo = if ($dur -ge 60) { "$([int]($dur / 60))min$('{0:00}' -f ($dur % 60))s" } else { "${dur}s" }
    if ($erro) { [void](Enviar-Celular $cfg "Fila: $($t.receita) falhou em $Me" "$nome · $erro" 4 @('x')) }
    else { [void](Enviar-Celular $cfg "Fila: $($t.receita) pronto em $Me ($tempo)" "$nome → $(Split-Path ("$($t.arquivos.saida)".Substring(6)) -Leaf)" 3 @('white_check_mark')) }
  }
  Sinal-Trabalhador $receitas
  -not $erro
}
function Trabalhador {
  $mtx = New-Object Threading.Mutex($false, 'Local\MotorDuploTrabalhador'); $dono = $false
  try { $dono = $mtx.WaitOne(0) } catch [Threading.AbandonedMutexException] { $dono = $true }
  if (-not $dono) { Write-Host 'Já existe um trabalhador rodando nesta máquina.'; return }
  $receitas = Ler-Receitas
  if (-not $receitas.Count) { Write-Host "Nenhuma receita em $CfgReceitas. Copie motor-receitas.exemplo.json para motor-receitas.json e ajuste."; return }
  Write-Host "Trabalhador $Me no ar · receitas: $(@($receitas.Keys) -join ', ') · Ctrl+C para parar"
  while ($true) {
    try {
      $receitas = Ler-Receitas; Sinal-Trabalhador $receitas
      $trabs = Ler-Trabalhadores; $estados = Ler-Estados
      foreach ($a in @(Get-ChildItem -LiteralPath (Pasta-Fila 'pendente') -Filter *.json | Sort-Object Name)) {
        $t = try { Get-Content $a.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
        if (-not $t -or -not $receitas.ContainsKey($t.receita)) { continue }
        if ($t.maquina -and $t.maquina -ne $Me) { continue }
        $dono = Escolher-Maquina $t $trabs $estados
        $velha = ((Get-Date) - [datetime]$t.criado).TotalSeconds -gt 180   # a escolhida nao pegou: quem puder pega
        if ($dono -ne $Me -and -not $velha) { continue }
        $rod = Join-Path (Pasta-Fila 'rodando') $a.Name
        try { Move-Item -LiteralPath $a.FullName -Destination $rod -ErrorAction Stop } catch { continue }   # outra maquina pegou antes
        Write-Host "$(Get-Date -Format HH:mm:ss) pegou $($t.id) ($($t.receita))"
        $ok = Executar-Tarefa $t $rod $receitas
        Write-Host "$(Get-Date -Format HH:mm:ss) $(if ($ok) { 'concluiu' } else { 'FALHOU' }) $($t.id)"
        break   # uma por vez; rele a fila e os estados
      }
    } catch { Write-Host "erro no ciclo: $($_.Exception.Message)" }
    Start-Sleep -Seconds 10
  }
}
function Ler-Fila {   # resumo para o painel (cache de 5 s: e uma listagem de pasta no Drive)
  if ($script:FILA_CACHE -and ((Get-Date) - $script:FILA_EM).TotalSeconds -lt 5) { return $script:FILA_CACHE }
  $ler = { param($s) @(Get-ChildItem -LiteralPath (Pasta-Fila $s) -Filter *.json | Sort-Object Name | ForEach-Object { try { Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }) }
  $script:FILA_CACHE = [pscustomobject]@{ pend = (& $ler 'pendente'); rod = (& $ler 'rodando'); fim = @(@(& $ler 'feito') + @(& $ler 'falhou') | Sort-Object fim | Select-Object -Last 3); trabs = (Ler-Trabalhadores) }
  $script:FILA_EM = Get-Date; $script:FILA_CACHE
}

# ===================== ALERTAS DA IA (a IA travada ou esperando voce) =====================
# Lidos da sessao mais recente do Claude Code. Desligavel com "ia": false no motor-alertas.json.
function Alertas-IA {
  $a = [ordered]@{}
  $cfg = Config-Alertas; if (-not $cfg -or $cfg.ia -eq $false) { return $a }
  try { $c = Ler-Cerebro } catch { return $a }
  $s = @($c.sessoes | Where-Object { $_.nos })[0]; if (-not $s -or -not $s.ultt) { return $a }
  $parado = ((Get-Date) - [datetime]$s.ultt).TotalMinutes; $tit = Corta $s.titulo 50
  $ev = @($s.eventos | Select-Object -Last 12); $nErr = @($ev | Where-Object k -eq 'erro').Count
  if ($nErr -ge 3 -and $parado -lt 15) { $a['ia-loop'] = @(4, "${Me}: a IA pode estar em loop", "$nErr erros nos últimos $($ev.Count) passos · $tit", @('robot', 'warning'), $false) }
  if ($parado -ge 240) { return $a }
  if ($s.ultk -eq 'ferramenta' -and $parado -ge 5) {   # pediu uma ferramenta e nao veio resultado: permissao pendente ou comando longo
    $a['ia-parada'] = @(4, "${Me}: a IA está parada há $([int]$parado) min", "Pediu uma ferramenta e não seguiu: deve estar esperando sua permissão (ou rodando um comando longo) · $tit", @('robot', 'raised_hand'), $true)
  } elseif ($s.ultk -eq 'texto' -and $parado -ge 5) {
    $a['ia-resposta'] = @(3, "${Me}: a IA terminou e espera você", "Parada há $([int]$parado) min · $tit", @('robot', 'speech_balloon'), $true)
  }
  $a
}

if ($Resumo) {
  $cfg = Config-Alertas
  if (-not $cfg) { Write-Host 'Alertas desligados: falta motor-alertas.json.'; exit 1 }
  if (Resumo-Diario $cfg -Agora) { Write-Host 'Resumo enviado.'; exit 0 } else { Write-Host 'Falhou o envio.'; exit 1 }
}
if ($Avisar) {
  $cfg = Config-Alertas
  if (-not $cfg) { Write-Host 'Alertas desligados: falta motor-alertas.json.'; exit 1 }
  if (Enviar-Celular $cfg "${Me}: $Avisar" "Aviso manual · $(Get-Date -Format 'dd/MM HH:mm')" $Prioridade @('bell')) { Write-Host 'Aviso enviado.'; exit 0 } else { Write-Host 'Falhou o envio (sem internet?).'; exit 1 }
}

if ($Trabalhador) { Trabalhador; exit 0 }
if ($Enviar) {
  try { $r = Enviar-Tarefa $Enviar $Entrada $Saida $Maquina } catch { Write-Host "Não entrou na fila: $($_.Exception.Message)"; exit 1 }
  Write-Host "Tarefa $($r.id) na fila · saída: $($r.saida)"
  Write-Host $(if ($r.quem) { "Quem pega agora: $($r.quem)" } else { 'Nenhum trabalhador com essa receita está no ar agora: a tarefa espera na fila.' })
  exit 0
}
if ($Fila) {
  $f = Ler-Fila
  Write-Host "TRABALHADORES: $(if ($f.trabs) { ($f.trabs | ForEach-Object { "$($_.maquina) (CPU $($_.cpu_pct)%$(if ($_.rodando) { ', ocupado' }))" }) -join ' · ' } else { 'nenhum no ar' })"
  Write-Host "PENDENTES ($(@($f.pend).Count)):"; $f.pend | ForEach-Object { Write-Host "  $($_.id)  $($_.receita)  $("$($_.arquivos.entrada)".Substring(6))" }
  Write-Host "RODANDO ($(@($f.rod).Count)):";   $f.rod  | ForEach-Object { Write-Host "  $($_.id)  $($_.receita)  em $($_.maquina_exec) desde $($_.inicio)" }
  Write-Host 'ÚLTIMAS:';                        $f.fim  | ForEach-Object { Write-Host "  $($_.id)  $($_.receita)  $(if ($_.erro) { 'FALHOU: ' + $_.erro } else { 'ok' })  $($_.maquina_exec)  $($_.duracao_s)s" }
  exit 0
}
if ($Batimento) {
  $novo = Gravar-Batimento -Forcar:$Forcar
  if ($novo) { Processar-Alertas $novo }
  try { Gravar-Cerebro } catch {}
  Garantir-Atalho; Instalar-Tarefa; exit 0
}

# ===================== PAINEL =====================
# Cuidado: variaveis do PowerShell ignoram maiusculas ($vt e $VT sao a mesma). Funcoes leem variaveis do
# chamador, entao nunca reaproveitar nomes do script (VT, TH, BG, Me, ESC, FROTA, ACENTO) como locais.
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$ESC = [char]27

# --- suporte a VT: Windows Terminal sempre; conhost liga o modo VT; senao modo simples ---
$VT = $false
if (-not $Simples) {
  if ($env:WT_SESSION -or $UmaVez) { $VT = $true }
  else {
    try {
      Add-Type -Namespace MotorDuplo -Name Con -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr h, uint m);
'@
      $hc = [MotorDuplo.Con]::GetStdHandle(-11); [uint32]$modo = 0
      if ([MotorDuplo.Con]::GetConsoleMode($hc, [ref]$modo)) { $VT = [MotorDuplo.Con]::SetConsoleMode($hc, ($modo -bor 4)) }
    } catch { $VT = $false }
  }
}

# ===================== TEMA =====================
# cor = '#rrggbb' (texto), '#rrggbb/#rrggbb' (texto/fundo), sufixo '!' = negrito
$BG = '#0D1117'
$TH = @{
  label = '#7D8590'; texto = '#C9D1D9'; valor = '#F0F6FC'; apagado = '#6E7681'; fraco = '#30363D'; trilho = '#21262D'
  verde = '#3FB950'; lima = '#A5D6A7'; ciano = '#58A6FF'; azul = '#79C0FF'; mag = '#D2A8FF'; ambar = '#D29922'; verm = '#F85149'; barra = '#4C8ED9'
}
$ACENTO = @('#58A6FF', '#3FB950', '#D2A8FF', '#E3B341', '#79C0FF')   # uma cor por maquina, na ordem da frota
$CH = if ($VT) { @{ cheio = '━'; vazio = '━'; parc = '▁▂▃▄▅▆▇'; base = '▁'; sinal = '▂▄▆█' } }
      else     { @{ cheio = '█'; vazio = '░'; parc = '  ▄▄▄██'; base = '_'; sinal = '■■■■' } }   # fonte do conhost nao tem os blocos finos

function RGB($h) { @([Convert]::ToInt32($h.Substring(1, 2), 16), [Convert]::ToInt32($h.Substring(3, 2), 16), [Convert]::ToInt32($h.Substring(5, 2), 16)) }
function Mistura($a, $b, $t) { $x = RGB $a; $y = RGB $b; '#' + ((0..2 | ForEach-Object { '{0:X2}' -f [int]($x[$_] + ($y[$_] - $x[$_]) * $t) }) -join '') }
# degrade fixo de 11 degraus (verde -> lima -> ambar -> vermelho)
$ESCALA = @('#39FF88', '#55FD7A', '#71FA6C', '#8DF75E', '#ABF34D', '#C8F03C', '#DEDB3C', '#F2C63C', '#FFB43C', '#FF7D4E', '#FF4660')
function Calor($f) { $ESCALA[[int][math]::Round([math]::Max(0.0, [math]::Min(1.0, [double]$f)) * 10)] }
function CorPct($p, $a = 75, $v = 90) { if ($p -ge $v) { $TH.verm } elseif ($p -ge $a) { $TH.ambar } else { $TH.valor } }   # normal = branco; cor so quando pede atencao

$SGRC = @{}
function Sgr($k) {
  $s = $SGRC[$k]; if ($s) { return $s }
  $neg = $k.EndsWith('!'); $p = $k.TrimEnd('!').Split('/')
  $s = "$ESC[0m"; if ($neg) { $s += "$ESC[1m" }
  if ($p[0]) { $c = RGB $p[0]; $s += "$ESC[38;2;$($c[0]);$($c[1]);$($c[2])m" }
  if ($p.Count -gt 1 -and $p[1]) { $c = RGB $p[1]; $s += "$ESC[48;2;$($c[0]);$($c[1]);$($c[2])m" }
  $SGRC[$k] = $s; $s
}
# modo simples: cor mais proxima das 16 do console
$CC16 = [ordered]@{ DarkBlue = '#000080'; DarkGreen = '#008000'; DarkCyan = '#008080'; DarkRed = '#800000'; DarkMagenta = '#800080'; DarkYellow = '#808000'
  Gray = '#C0C0C0'; DarkGray = '#808080'; Blue = '#0000FF'; Green = '#00FF00'; Cyan = '#00FFFF'; Red = '#FF0000'; Magenta = '#FF00FF'; Yellow = '#FFFF00'; White = '#FFFFFF'; Black = '#000000' }
$CCC = @{}
function Cor16($hex, [switch]$Fundo) {
  if (-not $hex) { return 'Black' }
  $k = "$hex$Fundo"; if ($CCC[$k]) { return $CCC[$k] }
  $x = RGB $hex; $melhor = 'Gray'; $dmin = [double]::MaxValue
  foreach ($n in $CC16.Keys) { $y = RGB $CC16[$n]; $d = 0; for ($i = 0; $i -lt 3; $i++) { $d += ($x[$i] - $y[$i]) * ($x[$i] - $y[$i]) }; if ($d -lt $dmin) { $dmin = $d; $melhor = $n } }
  if ($melhor -eq 'Black' -and -not $Fundo) { $melhor = 'DarkGray' }
  $CCC[$k] = $melhor; $melhor
}

# ===================== PRIMITIVAS =====================
function NovaLinha { , (New-Object System.Collections.ArrayList) }
function Seg($l, $t, $c = $null) { if (-not $c) { $c = $TH.texto }; [void]$l.Add(@([string]$t, $c)) }
function Larg($l) { $n = 0; foreach ($s in $l) { $n += $s[0].Length }; $n }
function Ajustar($l, $w) {
  $out = New-Object System.Collections.ArrayList; $n = 0
  foreach ($s in $l) {
    if ($n -ge $w) { break }
    $t = $s[0]; if ($n + $t.Length -gt $w) { $t = $t.Substring(0, $w - $n) }
    [void]$out.Add(@($t, $s[1])); $n += $t.Length
  }
  if ($n -lt $w) { [void]$out.Add(@((' ' * ($w - $n)), $TH.texto)) }
  , $out
}
function Centro($l, $w) { $p = [math]::Max(0, [int](($w - (Larg $l)) / 2)); $n = NovaLinha; Seg $n (' ' * $p); $n.AddRange($l); , $n }
function Duas($esq, $dir, $w) { $n = NovaLinha; $n.AddRange($esq); Seg $n (' ' * [math]::Max(1, $w - (Larg $esq) - (Larg $dir))); $n.AddRange($dir); , $n }
function Txt($t, $c = $null) { $l = NovaLinha; Seg $l $t $c; , $l }

# --- formatadores ---
function Segundos($t) { [math]::Max(0, ((Get-Date) - $t).TotalSeconds) }   # relogios podem diferir alguns segundos
function Tempo-Ligado($desde) {
  if (-not $desde) { return 'n/d' }
  $d = (Get-Date) - [datetime]$desde
  if ($d.TotalDays -ge 1) { '{0}d {1:00}h' -f [int][math]::Floor($d.TotalDays), $d.Hours } else { '{0}h{1:00}' -f $d.Hours, $d.Minutes }
}
function Hora-Curta($t) { if ($t.Date -eq (Get-Date).Date) { $t.ToString('HH:mm') } else { $t.ToString('dd/MM') } }

# ===================== ELEMENTOS GRAFICOS =====================
function Medidor($l, $pct, $n, [switch]$Apagado, $cor = $null) {
  # medidor tipo VU: cada celula ganha a cor da zona (verde -> vermelho) em que esta
  $pct = [math]::Max(0.0, [math]::Min(100.0, [double]$pct))
  $c = [int][math]::Round($pct * $n / 100); if ($pct -gt 0 -and $c -eq 0) { $c = 1 }
  Seg $l ' ' $TH.fraco
  if ($Apagado) { Seg $l ($CH.cheio * $c) $TH.apagado }
  elseif ($cor) { Seg $l ($CH.cheio * $c) $cor }
  else {
    Seg $l ($CH.cheio * $c) $(if ($pct -ge 90) { $TH.verm } elseif ($pct -ge 75) { $TH.ambar } else { $TH.barra })
  }
  Seg $l ($CH.vazio * ($n - $c)) $TH.trilho
  Seg $l ' ' $TH.fraco
}
function Grafico($vals, $gw, $gh, [switch]$Apagado) {
  # grafico de area: colunas = amostras (mais recente a direita), linhas pintadas por altura (frio -> quente)
  $v = @($vals | Select-Object -Last $gw); $pad = $gw - $v.Count
  $linhas = New-Object System.Collections.ArrayList
  for ($r = 0; $r -lt $gh; $r++) {
    $lo = 100 * ($gh - 1 - $r) / $gh; $hi = 100 * ($gh - $r) / $gh
    $cor = if ($Apagado) { $TH.apagado } elseif ($lo -ge 80) { $TH.ambar } else { Mistura $BG $TH.barra (0.45 + 0.55 * (($lo + $hi) / 200)) }
    $base = ($r -eq $gh - 1)
    $l = NovaLinha
    if ($pad -gt 0) { Seg $l $(if ($base) { $CH.base * $pad } else { ' ' * $pad }) $TH.fraco }
    $run = ''; $rc = $null
    foreach ($x in $v) {
      $x = [double]$x
      if ($x -ge $hi) { $car = '█'; $cc = $cor }
      elseif ($x -gt $lo) { $car = $CH.parc[[int][math]::Min(6, [math]::Floor(($x - $lo) / ($hi - $lo) * 7))]; $cc = $cor }
      elseif ($base) { $car = $CH.base; $cc = $TH.fraco }
      else { $car = ' '; $cc = $TH.fraco }
      if ($run -and $cc -ne $rc) { Seg $l $run $rc; $run = '' }
      $run += $car; $rc = $cc
    }
    if ($run) { Seg $l $run $rc }
    [void]$linhas.Add($l)
  }
  , $linhas
}
function Sinal($l, $ms, [switch]$Apagado) {
  # barras de sinal pela latencia
  $k = if ($null -eq $ms) { 0 } elseif ($ms -lt 30) { 4 } elseif ($ms -lt 60) { 3 } elseif ($ms -lt 150) { 2 } else { 1 }
  $cor = if ($Apagado) { $TH.apagado } elseif ($k -ge 3) { $TH.verde } elseif ($k -eq 2) { $TH.ambar } else { $TH.verm }
  if ($k) { Seg $l $CH.sinal.Substring(0, $k) $cor }
  if ($k -lt 4) { Seg $l $CH.sinal.Substring($k) $TH.fraco }
}
function Bateria($l, $pct, [switch]$Apagado) {
  $c = [int][math]::Round([double]$pct / 20)
  $cor = if ($Apagado) { $TH.apagado } elseif ($pct -le 20) { $TH.verm } elseif ($pct -le 40) { $TH.ambar } else { $TH.verde }
  Seg $l '[' $TH.fraco; Seg $l ('█' * $c) $cor; Seg $l ('░' * (5 - $c)) $TH.fraco; Seg $l ']' $TH.fraco
}
function Pontos($l, $n, $max, $cor) { $n = [math]::Min([int]$n, $max); Seg $l ('◆' * $n) $cor; Seg $l ('◇' * ($max - $n)) $TH.fraco }

# --- caixa com bordas arredondadas ---
# itens: lista de linhas; @{ sep='NOME' } separador; @{ sep='ESQ'; dir='DIR'; k=col } separador que abre 2 colunas;
#        @{ esq=linha; dir=linha; k=col } linha de 2 colunas; @{ sep='NOME'; juntar=col } fecha as 2 colunas
function Caixa($tit, $w, $itens, $cb, $badge = '', $badgeCor = '', $rodape = '', [int]$altura = 0) {
  $in = $w - 4
  $out = New-Object System.Collections.ArrayList
  $t = NovaLinha; Seg $t '╭─' $cb; $t.AddRange($tit)
  $bl = if ($badge) { $badge.Length + 2 } else { 0 }
  Seg $t ('─' * [math]::Max(1, $w - 4 - (Larg $tit) - $bl)) $cb
  if ($badge) { Seg $t " $badge " $badgeCor }
  Seg $t '─╮' $cb
  [void]$out.Add($t)
  foreach ($it in $itens) {
    $l = NovaLinha
    if ($it -is [hashtable] -and $it.ContainsKey('sep')) {
      $nome = [string]$it.sep
      if ($it.dir) {
        $k = $it.k; $d = [string]$it.dir
        Seg $l '├─ ' $cb; Seg $l $nome $TH.label; Seg $l (' ' + '─' * [math]::Max(0, $k - 4 - $nome.Length)) $cb; Seg $l '┬' $cb
        Seg $l '─ ' $cb; Seg $l $d $TH.label; Seg $l (' ' + '─' * [math]::Max(0, $w - $k - 5 - $d.Length)) $cb; Seg $l '┤' $cb
      } else {
        $resto = (' ' + '─' * [math]::Max(0, $w - 5 - $nome.Length)) + '┤'
        if ($it.juntar) { $p = $it.juntar - 3 - $nome.Length; if ($p -gt 0 -and $p -lt $resto.Length - 1) { $resto = $resto.Substring(0, $p) + '┴' + $resto.Substring($p + 1) } }
        Seg $l '├─ ' $cb; Seg $l $nome $TH.label; Seg $l $resto $cb
      }
    }
    elseif ($it -is [hashtable] -and $it.ContainsKey('esq')) {
      $k = $it.k
      Seg $l '│ ' $cb; $l.AddRange((Ajustar $it.esq ($k - 3))); Seg $l ' │ ' $cb; $l.AddRange((Ajustar $it.dir ($w - $k - 4))); Seg $l ' │' $cb
    }
    else { Seg $l '│ ' $cb; $l.AddRange((Ajustar $it $in)); Seg $l ' │' $cb }
    [void]$out.Add($l)
  }
  while ($altura -and $out.Count -lt $altura - 1) { $l = NovaLinha; Seg $l '│' $cb; Seg $l (' ' * ($w - 2)); Seg $l '│' $cb; [void]$out.Add($l) }
  $b = NovaLinha; $rl = if ($rodape) { $rodape.Length + 2 } else { 0 }
  Seg $b '╰' $cb; Seg $b ('─' * [math]::Max(1, $w - 3 - $rl)) $cb; if ($rodape) { Seg $b " $rodape " $TH.apagado }; Seg $b '─╯' $cb
  [void]$out.Add($b)
  , $out
}

# ===================== DADOS =====================
$hist = @{}; $ultVisto = @{}
$EVT = New-Object System.Collections.ArrayList   # eventos detectados com o painel aberto
$estadoAnt = @{}; $alertasAnt = @{}
$ultimoBat = [datetime]::MinValue
$ultimaLeitura = [datetime]::MinValue
$tamAnt = ''
$quadro = 0
$GIRO = '⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'

function Batimento-Fundo([switch]$F) {
  $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Batimento')
  if ($F) { $a += '-Forcar' }
  Start-Process powershell.exe -WindowStyle Hidden -ArgumentList $a
}

function Ler-Frota {
  $dir = Pasta-Estado
  $jsons = @(Get-ChildItem -LiteralPath $dir -Filter *.json | ForEach-Object { Get-Content $_.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } | Where-Object maquina)
  $usados = @{}; $slots = New-Object System.Collections.ArrayList; $i = 0
  foreach ($f in $FROTA) {
    $m = $jsons | Where-Object { -not $usados[$_.maquina] -and ($_.maquina -eq $f.id -or (-not $f.id -and $_.modelo -like $f.casa)) } | Select-Object -First 1
    if ($m) { $usados[$m.maquina] = $true }
    [void]$slots.Add([pscustomobject]@{ slot = $f; m = $m; cor = $ACENTO[$i % $ACENTO.Count] }); $i++
  }
  foreach ($m in $jsons) {   # maquina nova fora da frota: aparece tambem
    if (-not $usados[$m.maquina]) { [void]$slots.Add([pscustomobject]@{ slot = @{ id = $m.maquina; rotulo = $m.maquina; desc = $m.modelo; papel = 'nova' }; m = $m; cor = $ACENTO[$i % $ACENTO.Count] }); $i++ }
  }
  # CPU e RAM desta maquina ao vivo (o JSON tem ate 1 min)
  $os = Get-CimInstance Win32_OperatingSystem
  $vivo = [int]((Get-CimInstance Win32_Processor | Measure-Object LoadPercentage -Average).Average)
  foreach ($s in $slots) {
    $m = $s.m; if (-not $m) { continue }
    if ($m.maquina -eq $Me) {
      $m.cpu_pct = $vivo
      if ($os) { $m.ram_usada_gb = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / 1MB, 1) }
    }
    if (-not $hist[$m.maquina]) { $hist[$m.maquina] = New-Object System.Collections.ArrayList }
    if ($ultVisto[$m.maquina] -ne $m.visto) { [void]$hist[$m.maquina].Add([int]$m.cpu_pct); $ultVisto[$m.maquina] = $m.visto }
    while ($hist[$m.maquina].Count -gt 120) { $hist[$m.maquina].RemoveAt(0) }
  }
  , $slots
}
function Esta-Online($m) { $m -and ((Get-Date) - [datetime]$m.visto).TotalMinutes -lt 5 }
function Hist-Cpu($m) {
  # v2: historico gravado no JSON (1 ponto por batimento); v1: o que o painel juntou desde que abriu
  $h = if ($m.cpu_hist) { @($m.cpu_hist | ForEach-Object { $_ } | ForEach-Object { [int]$_ }) } else { @($hist[$m.maquina]) }   # 2 ForEach: achata lista aninhada
  if ($m.maquina -eq $Me -and $h.Count) { $h[-1] = [int]$m.cpu_pct }   # ultimo ponto ao vivo
  , $h
}
function Eh-Drive($m, $d) { ($d.letra -eq $m.gdrive) -or (-not $m.gdrive -and $d.letra -eq 'G:') }

# --- alertas ---
function Alertas($slots) {
  $al = New-Object System.Collections.ArrayList
  foreach ($s in $slots) {
    $m = $s.m; if (-not $m) { continue }
    $n = $s.slot.rotulo
    if (-not (Esta-Online $m)) {
      if (((Get-Date) - [datetime]$m.visto).TotalHours -ge 24) { [void]$al.Add(@($TH.ambar, "$n offline há $(Ha ([datetime]$m.visto))")) }
      continue
    }
    foreach ($d in $m.discos) {
      if (Eh-Drive $m $d) { if ($d.total_gb -and $d.livre_gb / $d.total_gb -lt 0.10) { [void]$al.Add(@($TH.ambar, "$n Google Drive com $($d.livre_gb) GB livres")) }; continue }
      $uso = 100 * (1 - $d.livre_gb / [math]::Max($d.total_gb, 1))
      if ($uso -ge 90) { [void]$al.Add(@($TH.verm, "$n disco $($d.letra) $([int]$uso)% cheio")) }
    }
    if ($m.bateria_ok -eq $false) { [void]$al.Add(@($TH.ambar, "$n bateria: leituras divergem ($($m.bateria_fontes))")) }
    if (-not $m.na_tomada -and $null -ne $m.bateria_pct -and $m.bateria_ok -ne $false) {
      if ($m.bateria_pct -le 20) { [void]$al.Add(@($TH.verm, "$n bateria $($m.bateria_pct)%")) }
      elseif ($m.bateria_pct -le 35) { [void]$al.Add(@($TH.ambar, "$n bateria $($m.bateria_pct)%")) }
    }
    if ($m.cpu_pct -ge 90) { [void]$al.Add(@($TH.ambar, "$n CPU $($m.cpu_pct)%")) }
    if ($m.ram_total_gb -and 100 * $m.ram_usada_gb / $m.ram_total_gb -ge 90) { [void]$al.Add(@($TH.ambar, "$n RAM $([int](100 * $m.ram_usada_gb / $m.ram_total_gb))%")) }
    if ($m.temp_c -ge 85) { [void]$al.Add(@($TH.verm, "$n $($m.temp_c)°C")) }
    if ($m.saude_disco -eq 'falha') { [void]$al.Add(@($TH.verm, "$n disco com FALHA (SMART)")) }
    elseif ($m.saude_disco -eq 'atencao') { [void]$al.Add(@($TH.ambar, "$n disco pede atenção")) }
    if ($m.rede -and $m.rede.ip -and $null -eq $m.rede.ping_ms) { [void]$al.Add(@($TH.verm, "$n sem internet")) }
    if ($m.sync.erros) { [void]$al.Add(@($TH.verm, "$n sync com erro")) }
    $ds = Data-Log $m.sync.hora
    if (-not $ds -or ((Get-Date) - $ds).TotalHours -ge 12) { [void]$al.Add(@($TH.ambar, "$n sync parado$(if ($ds) { ' há ' + (Ha $ds) })")) }
    if ($m.espelho.erros) { [void]$al.Add(@($TH.verm, "$n espelho $($m.espelho.erros) erro(s)")) }
    $de = Data-Log $m.espelho.hora
    if (-not $de -or ((Get-Date) - $de).TotalHours -ge 24) { [void]$al.Add(@($TH.ambar, "$n espelho parado$(if ($de) { ' há ' + (Ha $de) })")) }
  }
  $ord = New-Object System.Collections.ArrayList
  foreach ($a in $al) { if ($a[0] -eq $TH.verm) { [void]$ord.Add($a) } }
  foreach ($a in $al) { if ($a[0] -ne $TH.verm) { [void]$ord.Add($a) } }
  , $ord
}

# --- eventos: logs desta maquina + horarios gravados por todas + mudancas vistas com o painel aberto ---
function Detectar-Eventos($slots, $al) {
  foreach ($s in $slots) {
    if (-not $s.m) { continue }
    $on = [bool](Esta-Online $s.m); $n = $s.slot.rotulo
    if ($estadoAnt.ContainsKey($n) -and $estadoAnt[$n] -ne $on) {
      [void]$EVT.Add(@{ t = Get-Date; maq = $n; cor = $s.cor; txt = $(if ($on) { 'voltou ONLINE' } else { 'ficou OFFLINE' }); nivel = $(if ($on) { $TH.verde } else { $TH.verm }) })
    }
    $estadoAnt[$n] = $on
  }
  $agora = @{}
  foreach ($a in $al) {
    $agora[$a[1]] = $true
    if ($script:quadro -gt 0 -and -not $alertasAnt[$a[1]]) { [void]$EVT.Add(@{ t = Get-Date; maq = '▲'; cor = $a[0]; txt = $a[1]; nivel = $a[0] }) }
  }
  $script:alertasAnt = $agora
  while ($EVT.Count -gt 40) { $EVT.RemoveAt(0) }
}
function Eventos($slots) {
  $ev = New-Object System.Collections.ArrayList
  $corEu = ($slots | Where-Object { $_.m.maquina -eq $Me } | Select-Object -First 1).cor
  $rotEu = ($slots | Where-Object { $_.m.maquina -eq $Me } | Select-Object -First 1).slot.rotulo
  if (-not $rotEu) { $rotEu = $Me; $corEu = $TH.ciano }
  # sync.log local: so rodadas que mexeram em algo (ou a ultima)
  $p = Join-Path $Sync 'sync.log'
  if (Test-Path $p) {
    $ls = @(Get-Content $p -Tail 40 -Encoding UTF8)
    for ($i = 0; $i -lt $ls.Count; $i++) {
      if ($ls[$i] -match '^(\S+ \S+) \[[^\]]+\] enviados=(\d+) recebidos=(\d+)\s*(.*)$') {
        $t = Data-Log $Matches[1]; $env1 = [int]$Matches[2]; $rec = [int]$Matches[3]; $st = $Matches[4]
        if ($env1 -or $rec -or $st -notmatch '^ok' -or $i -eq $ls.Count - 1) {
          $ok = $st -match '^ok'
          [void]$ev.Add(@{ t = $t; maq = $rotEu; cor = $corEu; txt = "sync ↑$env1 ↓$rec $(if ($ok) { 'ok' } else { $st })"; nivel = $(if ($ok) { $TH.texto } else { $TH.verm }) })
        }
      }
    }
  }
  $p = Join-Path $Sync 'espelho.log'
  if (Test-Path $p) {
    foreach ($ln in @(Get-Content $p -Tail 40 -Encoding UTF8)) {
      if ($ln -match '^(\S+ \S+) \[[^\]]+\] (.+?) : (\S+) -> (\S+) copiados=(\d+) falhas=(\d+)(?: volume=(.*))?$' -and ([int]$Matches[5] -or [int]$Matches[6])) {
        $seta = if ($Matches[3] -eq 'Drive') { '↓' } else { '↑' }
        $vol = if ($Matches[7] -and $Matches[7] -ne '0') { " $($Matches[7].Trim())" } else { '' }
        [void]$ev.Add(@{ t = (Data-Log $Matches[1]); maq = $rotEu; cor = $corEu; txt = "espelho $($Matches[2]) $seta$($Matches[5])$vol$(if ([int]$Matches[6]) { " · $($Matches[6]) FALHA" })"; nivel = $(if ([int]$Matches[6]) { $TH.verm } else { $TH.texto }) })
      }
    }
  }
  foreach ($s in $slots) {
    $m = $s.m; if (-not $m) { continue }
    $n = $s.slot.rotulo
    if ($m.maquina -ne $Me) {
      $t = Data-Log $m.sync.hora; if ($t) { [void]$ev.Add(@{ t = $t; maq = $n; cor = $s.cor; txt = "sync $(if ($m.sync.erros) { 'ERRO' } else { 'ok' })"; nivel = $(if ($m.sync.erros) { $TH.verm } else { $TH.texto }) }) }
      $t = Data-Log $m.espelho.hora; if ($t) { [void]$ev.Add(@{ t = $t; maq = $n; cor = $s.cor; txt = "espelho $(if ($m.espelho.erros) { "$($m.espelho.erros) ERRO" } else { 'ok' })"; nivel = $(if ($m.espelho.erros) { $TH.verm } else { $TH.texto }) }) }
    }
    if ($m.ligado_desde) { [void]$ev.Add(@{ t = [datetime]$m.ligado_desde; maq = $n; cor = $s.cor; txt = 'ligou'; nivel = $TH.label }) }
    if (-not (Esta-Online $m)) { [void]$ev.Add(@{ t = [datetime]$m.visto; maq = $n; cor = $s.cor; txt = 'último batimento'; nivel = $TH.verm }) }
  }
  # notificacoes mandadas ao celular (todas as maquinas)
  $pa = Join-Path (Split-Path (Pasta-Estado)) 'alertas'
  foreach ($f in @(Get-ChildItem -LiteralPath $pa -Filter 'enviados-*.log')) {
    foreach ($ln in @(Get-Content $f.FullName -Tail 10 -Encoding UTF8)) {
      $c = $ln.Split('|'); if ($c.Count -lt 4) { continue }
      $rot = ($slots | Where-Object { $_.m.maquina -eq $c[1] } | Select-Object -First 1)
      [void]$ev.Add(@{ t = (Data-Log $c[0]); maq = $(if ($rot) { $rot.slot.rotulo } else { $c[1] }); cor = $(if ($rot) { $rot.cor } else { $TH.texto }); txt = "▸ cel " + ($c[3] -replace "^$([regex]::Escape($c[1])): ", ''); nivel = $(if ([int]$c[2] -ge 5) { $TH.verm } elseif ([int]$c[2] -ge 3) { $TH.ambar } else { $TH.mag }) })
    }
  }
  $ev.AddRange($EVT)
  $ev | Where-Object { $_.t } | Sort-Object { $_.t } -Descending   # sem virgula: sai item a item no pipeline
}

# ===================== CEREBRO NO PAINEL =====================
# Esta maquina: lido ao vivo das transcricoes a cada leitura de dados e gravado no Drive a cada 15 s.
# Outras maquinas: arquivo <Motor Duplo>\cerebro\<MAQ>.json (batimento a cada 2 min, ou 15 s se o painel estiver aberto la).
$CEREBROS = @{}; $ultCerebroDrive = [datetime]::MinValue
$PASSO = @{   # tipo -> icone VT, icone simples, rotulo, cor
  pergunta = @('❯', '>', 'PERGUNTA', $TH.mag);      contexto = @('◈', '#', 'CONTEXTO', $TH.azul)
  memoria  = @('✦', '*', 'MEMÓRIA', $TH.lima);       pensa    = @('◌', '~', 'PENSA', $TH.ciano)
  le       = @('◧', 'r', 'LEU', $TH.texto);          busca    = @('⌕', '?', 'BUSCOU', $TH.texto)
  executa  = @('▶', '$', 'EXECUTA', $TH.ambar);      edita    = @('✎', 'w', 'EDITOU', $TH.ambar)
  web      = @('⊕', '@', 'WEB', $TH.azul);           agente   = @('⑂', 'a', 'AGENTE', $TH.mag)
  skill    = @('★', 's', 'SKILL', $TH.lima);         plano    = @('☰', '=', 'PLANO', $TH.label)
  responde = @('◀', '<', 'RESPOSTA', $TH.verde);     conclui  = @('✔', 'v', 'CONCLUIU', $TH.verde)
  erro     = @('✖', 'x', 'ERRO', $TH.verm);          ferramenta = @('⚙', 'f', 'FERRAMENTA', $TH.label)
}

function Atualizar-Cerebros {
  try { $eu = Ler-Cerebro -SoSeMudou; $CEREBROS[$Me] = $eu } catch { $eu = $null }
  if (((Get-Date) - $script:ultCerebroDrive).TotalSeconds -lt 15) { return }
  $script:ultCerebroDrive = Get-Date
  if ($eu) { try { Gravar-Cerebro $eu } catch {} }
  try {
    foreach ($a in @(Get-ChildItem -LiteralPath (Pasta-Cerebro) -Filter *.json -ErrorAction Stop)) {
      if ($a.BaseName -eq $Me) { continue }
      try { $c = Get-Content $a.FullName -Raw -Encoding UTF8 | ConvertFrom-Json; if ($c.maquina) { $CEREBROS[$c.maquina] = $c } } catch {}
    }
  } catch {}
}

function Fmt-Tok($n) { if ($n -ge 1000000) { '{0:0.0}M' -f ($n / 1e6) } elseif ($n -ge 1000) { '{0:0}k' -f ($n / 1e3) } else { "$n" } }

function Caixa-Cerebro($s, $w, [int]$altura) {
  $cb = Mistura $BG $s.cor 0.45
  $c = if ($s.m) { $CEREBROS[$s.m.maquina] } else { $null }
  $tit = NovaLinha; Seg $tit ' ◉ ' "$($s.cor)!"; Seg $tit 'CÉREBRO ' "$($TH.valor)!"; Seg $tit 'da IA ' $TH.label
  $ses = if ($c) { @($c.sessoes)[0] } else { $null }
  if (-not $ses -or -not $ses.passos) {
    $msg = if (-not $s.m) { 'máquina sem batimento' } elseif (-not $c) { 'sem trilha: o motor desta máquina ainda não gravou o cérebro' } else { 'Claude Code sem atividade nas últimas 48 h' }
    return (Caixa $tit $w @(, (Txt $msg $TH.apagado)) $cb '○ sem dados' $TH.apagado '' $altura)
  }
  $ult = [datetime]$ses.ultima; $seg = Segundos $ult
  if ($seg -lt 90) { $badge = "$($GIRO[$script:quadro % $GIRO.Length]) PENSANDO"; $bc = "$BG/$($s.cor)!" }
  elseif ($seg -lt 1800) { $badge = "◌ aguardando há $(Ha $ult)"; $bc = $TH.ambar }
  else { $badge = "○ ocioso há $(Ha $ult)"; $bc = $TH.apagado }
  $in = $w - 4; $it = New-Object System.Collections.ArrayList

  # sessao e pergunta
  $l = NovaLinha; Seg $l '▣ ' $s.cor; Seg $l $ses.titulo "$($TH.valor)!"; Seg $l "  · $($ses.projeto)" $TH.apagado; [void]$it.Add($l)
  $l = NovaLinha; Seg $l '❯ ' "$($TH.mag)!"; Seg $l $(if ($ses.pergunta) { $ses.pergunta } else { '—' }) $TH.texto; [void]$it.Add($l)
  # contexto: tokens na janela, modelo, quantos arquivos de contexto/memoria entraram
  $nCtx = [int]$ses.nctx; $nMem = [int]$ses.nmem
  $l = NovaLinha; Seg $l 'contexto ' $TH.label
  $fr = [math]::Min(1.0, [double]$ses.contexto / 1000000); $nb = [math]::Max(6, [math]::Min(20, $in - 52))
  Medidor $l ([int](100 * $fr)) $nb; Seg $l " $(Fmt-Tok $ses.contexto) tok" "$($TH.valor)!"
  Seg $l '  · ' $TH.fraco; Seg $l (($ses.modelo -replace '^claude-', '') -replace '-(\d)-(\d)$', ' $1.$2') $TH.ciano
  Seg $l '  · ' $TH.fraco; Seg $l "◈ $nCtx contexto " $TH.azul; Seg $l "✦ $nMem memória" $TH.lima
  [void]$it.Add($l)
  $l = NovaLinha; Seg $l 'fontes   ' $TH.label
  if (-not $ses.refs) { Seg $l 'nenhuma nesta janela de contexto' $TH.apagado }
  foreach ($rf in @($ses.refs)) { $mem = $rf.StartsWith('m:'); Seg $l $(if ($mem) { '✦ ' } else { '◈ ' }) $(if ($mem) { $TH.lima } else { $TH.azul }); Seg $l ($rf.Substring(2) -replace ' \(.*\)$', '') $TH.texto; Seg $l '  ' }
  [void]$it.Add($l)
  [void]$it.Add(@{ sep = $(if ($w -ge 72) { 'TRILHA  pergunta → contexto → memória → ação → resposta' } else { 'TRILHA DO RACIOCÍNIO' }) })

  # trilha: os passos mais recentes que cabem, o ultimo embaixo
  $cabe = $(if ($altura) { $altura - 2 - $it.Count } else { 8 })
  $vis = @($ses.passos | Select-Object -Last ([math]::Max(1, $cabe)))
  for ($i = 0; $i -lt $vis.Count; $i++) {
    $p = $vis[$i]; $d = $PASSO[[string]$p.k]; if (-not $d) { $d = $PASSO.ferramenta }
    $ehUlt = $i -eq $vis.Count - 1
    $l = NovaLinha
    Seg $l "$($p.t.Substring(0, 5)) " $TH.apagado
    Seg $l $(if ($ehUlt) { '┗' } else { '┣' }) (Mistura $BG $s.cor 0.6)
    Seg $l " $(if ($VT) { $d[0] } else { $d[1] }) " "$($d[3])!"
    Seg $l $d[2].PadRight(9) $d[3]
    Seg $l $p.x $(if ($ehUlt) { $TH.valor } else { $TH.texto })
    if ($ehUlt -and $seg -lt 90) { Seg $l ' ▌' "$($s.cor)!" }
    [void]$it.Add($l)
  }
  $outras = @(@($c.sessoes) | Select-Object -Skip 1 | ForEach-Object { $_.titulo })
  $rod = if ($outras.Count) { 'outras: ' + ($outras -join ' · ') } else { '' }
  if ($rod.Length -gt $w - 12) { $rod = $rod.Substring(0, $w - 13) + '…' }
  Caixa $tit $w $it $cb $badge $bc $rod $altura
}

# ===================== PAGINA DO CEREBRO (HUD no navegador) =====================
# cerebro.html (ao lado deste script) + dados.js regravado a cada ~1,5 s numa pasta local (D:\Motor Duplo\cerebro,
# ou ~\projetos\Motor Duplo\cerebro sem D:). Nada disso vai para o git.
$PAGINA = $false; $PAG_CORPO = $null; $PAG_EM = [datetime]::MinValue
function Pasta-Pagina { $p = if (Test-Path 'D:\') { 'D:\Motor Duplo\cerebro' } else { Join-Path $HOME 'projetos\Motor Duplo\cerebro' }; New-Item -ItemType Directory -Force $p | Out-Null; $p }
function Escrever-Pagina($slots) {
  $dir = Pasta-Pagina; $mod = Join-Path $PSScriptRoot 'cerebro.html'; $dest = Join-Path $dir 'cerebro.html'
  if ((Test-Path $mod) -and (-not (Test-Path $dest) -or (Get-Item $mod).LastWriteTime -ne (Get-Item $dest).LastWriteTime)) { Copy-Item $mod $dest -Force }
  $maqs = foreach ($s in $slots) {
    $m = $s.m
    [pscustomobject]@{
      maquina = $(if ($m) { $m.maquina } elseif ($s.slot.id) { $s.slot.id } else { $s.slot.rotulo }); rotulo = $s.slot.rotulo
      desc = $(if ($m) { "$($m.modelo) · $($m.cpu_nome)" } else { $s.slot.desc }); papel = $s.slot.papel; cor = $s.cor
      online = [bool](Esta-Online $m); cpu = $(if ($m) { [int]$m.cpu_pct } else { $null })
      visto = $(if ($m -and $m.visto) { if ($m.visto -is [datetime]) { $(if ($m.visto.Kind -eq 'Utc') { $m.visto.ToLocalTime() } else { $m.visto }).ToString('s') } else { "$($m.visto)" } } else { $null })
      ram_usada = $(if ($m) { $m.ram_usada_gb } else { $null }); ram_total = $(if ($m) { $m.ram_total_gb } else { $null })
      cerebro = $(if ($m -and $CEREBROS[$m.maquina]) { $CEREBROS[$m.maquina] } else { $null })
    }
  }
  $arq = Join-Path $dir 'dados.js'
  $corpo = ConvertTo-Json -InputObject @($maqs) -Depth 8 -Compress
  # so regrava se algo mudou (ou a cada 8 s, para a pagina saber que o motor segue vivo)
  if ($corpo -eq $script:PAG_CORPO -and ((Get-Date) - $script:PAG_EM).TotalSeconds -lt 8 -and (Test-Path $arq)) { return $dest }
  $script:PAG_CORPO = $corpo; $script:PAG_EM = Get-Date
  $js = 'window.MOTOR = {"gerado":"' + (Get-Date).ToString('s') + '","eu":"' + $Me + '","maquinas":' + $corpo + '};'
  $tmp = "$arq.$PID.tmp"
  [IO.File]::WriteAllText($tmp, $js, (New-Object Text.UTF8Encoding $false)); Move-Item -LiteralPath $tmp -Destination $arq -Force
  $dest
}
function Abrir-Pagina($slots) {
  $html = Escrever-Pagina $slots; $script:PAGINA = $true
  $url = ([uri]$html).AbsoluteUri
  $nav = @('HKCU:', 'HKLM:') | ForEach-Object { (Get-ItemProperty "$_\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\chrome.exe" -ErrorAction SilentlyContinue).'(default)' } | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
  if (-not $nav) { $nav = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1 }
  if ($nav) { Start-Process $nav -ArgumentList @("--app=$url", '--start-maximized') } else { Start-Process $html }
}
# ===================== CARTAO DA MAQUINA =====================
function Base-Cartao($m) { 15 + @($m.discos).Count + $(if (Esta-Online $m) { 0 } else { 1 }) }

function Cartao($s, $w, $gh, $share, [int]$altura) {
  $m = $s.m; $on = Esta-Online $m; $eu = ($m.maquina -eq $Me); $ac = $s.cor
  $cb = if ($on) { Mistura $BG $ac 0.5 } else { $TH.fraco }
  $ct = if ($on) { $TH.texto } else { $TH.apagado }
  $cv = if ($on) { $TH.valor } else { $TH.apagado }
  $cl = $TH.label
  $in = $w - 4
  $tit = NovaLinha; Seg $tit ' '; Seg $tit '● ' $(if ($on) { $TH.verde } else { $TH.verm }); Seg $tit $s.slot.rotulo "$(if ($on) { $ac } else { $TH.texto })!"; Seg $tit ' '
  $badge = if ($eu) { 'ESTA MÁQUINA' } elseif ($on) { 'ONLINE' } else { 'OFFLINE' }
  $bc = if ($eu) { "$BG/$($TH.ciano)!" } elseif ($on) { "$BG/$($TH.verde)!" } else { '#F0F6FC/#6E2228!' }
  $it = New-Object System.Collections.ArrayList

  $ramT = [math]::Round([double]$m.ram_total_gb)
  $a = NovaLinha; Seg $a $m.modelo $ct; Seg $a ' · ' $TH.fraco; Seg $a ($m.cpu_nome -replace '^Intel |Core ', '') $cl; Seg $a ' · ' $TH.fraco; Seg $a "$($m.nucleos) thr · $ramT GB" $cl
  [void]$it.Add($a)
  if (-not $on) {
    $a = NovaLinha; Seg $a '▲ SEM SINAL há ' "$($TH.verm)!"; Seg $a (Ha ([datetime]$m.visto)) "$($TH.verm)!"
    Seg $a "  ·  último batimento $(([datetime]$m.visto).ToString('dd/MM HH:mm'))" $TH.apagado; [void]$it.Add($a)
  }

  # --- CPU: numero grande + grafico de area ---
  $hv = Hist-Cpu $m
  $gw = $in - 11
  $g = Grafico $hv $gw $gh -Apagado:(-not $on)
  $vals = @($hv | ForEach-Object { [double]$_ })
  $pico = if ($vals.Count) { [int]($vals | Measure-Object -Maximum).Maximum } else { 0 }
  $med = if ($vals.Count) { [int]($vals | Measure-Object -Average).Average } else { 0 }
  $cpu = [int]$m.cpu_pct
  $rot = if ($gh -ge 4) { @(@('CPU', $cl), @(('{0,3}%' -f $cpu), "$(if ($on) { CorPct $cpu } else { $TH.apagado })!"), @("pico $pico", $TH.apagado), @("méd  $med", $TH.apagado)) }
         else { @(@(('CPU {0,3}%' -f $cpu), "$(if ($on) { CorPct $cpu } else { $TH.apagado })!"), @("▲$pico ~$med", $TH.apagado)) }
  for ($r = 0; $r -lt $gh; $r++) {
    $a = NovaLinha
    if ($r -lt $rot.Count) { Seg $a ($rot[$r][0].PadRight(9)) $rot[$r][1] } else { Seg $a (' ' * 9) }
    Seg $a ' ┤' $TH.fraco; $a.AddRange($g[$r]); [void]$it.Add($a)
  }
  $a = NovaLinha; Seg $a (' ' * 10) ; Seg $a '└' $TH.fraco
  $esqEixo = if ($vals.Count -ge 2) { "─ $($vals.Count) batimentos" } else { '─ coletando histórico…' }
  Seg $a $esqEixo $TH.fraco; Seg $a ('─' * [math]::Max(1, $gw - $esqEixo.Length - 7)) $TH.fraco; Seg $a ' agora' $TH.apagado
  [void]$it.Add($a)

  # --- RAM e discos ---
  $nb = [math]::Max(8, $in - 5 - 2 - 20)
  $ram = 100 * $m.ram_usada_gb / [math]::Max([double]$m.ram_total_gb, 1)
  $a = NovaLinha; Seg $a 'RAM  ' "$cv!"; Medidor $a $ram $nb -Apagado:(-not $on)
  Seg $a (' {0,3}%' -f [int]$ram) $(if ($on) { CorPct $ram } else { $TH.apagado }); Seg $a (' {0:0.0}/{1:0.0} GB' -f [double]$m.ram_usada_gb, [double]$m.ram_total_gb) $ct
  [void]$it.Add($a)
  foreach ($d in $m.discos) {
    $drv = Eh-Drive $m $d
    $uso = 100 * (1 - $d.livre_gb / [math]::Max($d.total_gb, 1))
    $a = NovaLinha; Seg $a $(if ($drv) { 'DRIVE' } else { '{0,-5}' -f $d.letra }) "$(if (-not $on) { $TH.apagado } elseif ($drv) { $TH.ciano } else { $cv })!"
    Medidor $a $uso $nb -Apagado:(-not $on)
    Seg $a (' {0,3}%' -f [int]$uso) $(if ($on) { CorPct $uso 80 90 } else { $TH.apagado }); Seg $a (' {0} GB livres' -f $d.livre_gb) $ct
    [void]$it.Add($a)
  }

  # --- SISTEMA | SINCRONIA (duas colunas) ---
  $k = [int][math]::Floor($w / 2)
  [void]$it.Add(@{ sep = 'SISTEMA'; dir = 'SINCRONIA'; k = $k })
  $esq = @(); $dir = @()
  $a = NovaLinha
  # bateria: valor de maquina offline vem com o horario (nao e o estado atual); leituras divergentes ganham '?'
  if ($m.na_tomada) { Seg $a 'PWR   ' $cl; Seg $a 'TOMADA' $(if ($on) { $TH.verde } else { $TH.apagado }); if ($null -ne $m.bateria_pct) { Seg $a ' '; Seg $a "$($m.bateria_pct)%" $(if ($on) { $ct } else { $TH.apagado }) } }
  elseif ($null -ne $m.bateria_pct) { Seg $a 'BAT   ' $cl; Bateria $a $m.bateria_pct -Apagado:(-not $on); Seg $a " $($m.bateria_pct)%" $(if ($on) { CorPct (100 - $m.bateria_pct) 60 80 } else { $TH.apagado }) }
  else { Seg $a 'BAT   ' $cl; Seg $a 'n/d' $TH.apagado }
  if ($m.bateria_ok -eq $false) { Seg $a ' ?' "$($TH.ambar)!" }
  if (-not $on -and $null -ne $m.bateria_pct) { Seg $a " às $(([datetime]$m.visto).ToString('HH:mm'))" $TH.apagado }
  $esq += , $a
  $a = NovaLinha; Seg $a 'UP    ' $cl; Seg $a (Tempo-Ligado $m.ligado_desde) $cv; if ($m.ligado_desde) { Seg $a "  boot $(Hora-Curta ([datetime]$m.ligado_desde))" $TH.apagado }; $esq += , $a
  $a = NovaLinha; Seg $a 'NET   ' $cl
  if ($m.rede) { Seg $a "$($m.rede.tipo) " $cv; Sinal $a $m.rede.ping_ms -Apagado:(-not $on); Seg $a $(if ($null -ne $m.rede.ping_ms) { " $($m.rede.ping_ms) ms" } else { ' SEM INTERNET' }) $(if (-not $on) { $TH.apagado } elseif ($null -eq $m.rede.ping_ms) { $TH.verm } else { $ct }) }
  else { Seg $a 'n/d · aguardando v2' $TH.apagado }
  $esq += , $a
  $a = NovaLinha; Seg $a 'IP    ' $cl; Seg $a $(if ($m.rede.ip) { $m.rede.ip } else { 'n/d' }) $(if ($m.rede.ip) { $ct } else { $TH.apagado }); $esq += , $a
  $a = NovaLinha; Seg $a 'DISCO ' $cl
  $tpd = if ($m.tipo_disco) { "$($m.tipo_disco) " } else { '' }
  switch ($m.saude_disco) {
    'ok'      { Seg $a $tpd $cv; Seg $a '● saudável' $(if ($on) { $TH.verde } else { $TH.apagado }) }
    'atencao' { Seg $a $tpd $cv; Seg $a '● ATENÇÃO' "$($TH.ambar)!" }
    'falha'   { Seg $a $tpd $cv; Seg $a '● FALHA' "$($TH.verm)!" }
    default   { Seg $a 'n/d' $TH.apagado }
  }
  $esq += , $a
  $a = NovaLinha; Seg $a 'TEMP  ' $cl
  if ($null -ne $m.temp_c) { Medidor $a $m.temp_c 8 -Apagado:(-not $on); Seg $a " $($m.temp_c)°C" $(if ($on) { CorPct $m.temp_c 70 85 } else { $TH.apagado }) } else { Seg $a 'n/d · sem sensor' $TH.apagado }
  $esq += , $a

  $wd = $w - $k - 4
  foreach ($par in @(@('SYNC', $m.sync, 2, 12), @('ESPELHO', $m.espelho, 6, 24))) {
    $x = $par[1]; $dt = Data-Log $x.hora
    $e = NovaLinha; Seg $e $par[0] "$cv!"; $d2 = NovaLinha
    $l2 = NovaLinha; $l3 = NovaLinha
    if ($dt) {
      $hrs = ((Get-Date) - $dt).TotalHours
      $cor = if (-not $on) { $TH.apagado } elseif ($x.erros) { $TH.verm } elseif ($hrs -ge $par[3]) { $TH.verm } elseif ($hrs -ge $par[2]) { $TH.ambar } else { $TH.verde }
      $st = if ($x.erros) { "● $($x.erros) ERRO" } elseif ($hrs -ge $par[3]) { '● PARADO' } elseif ($hrs -ge $par[2]) { '● atrasado' } else { '● ok' }
      Seg $d2 $st "$cor!"
      Seg $l2 $dt.ToString('dd/MM HH:mm') $ct; Seg $l2 "  há $(Ha $dt)" $TH.apagado
      Seg $l3 'frescor ' $TH.apagado; Medidor $l3 (100 * [math]::Max(0, 1 - $hrs / $par[3])) ([math]::Max(6, $wd - 10)) -cor $cor
    } else { Seg $d2 '● nunca' "$($TH.ambar)!"; Seg $l2 'sem registro' $TH.apagado }
    $dir += , (Duas $e $d2 $wd); $dir += , $l2; $dir += , $l3
  }
  for ($i = 0; $i -lt 6; $i++) { [void]$it.Add(@{ esq = $esq[$i]; dir = $dir[$i]; k = $k }) }

  # --- ATIVIDADE ---
  [void]$it.Add(@{ sep = 'ATIVIDADE'; juntar = $k })
  $e = NovaLinha; Seg $e 'CLAUDE ' $cl; Seg $e "$($m.claude) " "$(if ($on -and $m.claude) { $TH.ciano } else { $cv })!"; Seg $e $(if ($m.claude -eq 1) { 'sessão' } else { 'sessões' }) $cl
  $d2 = NovaLinha; Seg $d2 'PROC ' $cl
  if (@($m.pesados).Count) { Seg $d2 ((@($m.pesados) | ForEach-Object { $_ -replace 'x(\d+)$', '×$1' }) -join ' ') $(if ($on) { $TH.azul } else { $TH.apagado }) } else { Seg $d2 'nenhum pesado' $ct }
  [void]$it.Add((Duas $e $d2 $in))
  $e = NovaLinha; Seg $e 'POTÊNCIA ' $cl
  if ($m.potencia) {
    Seg $e "$($m.potencia.cpu_todas)" "$cv!"; Seg $e ' pts' $cl; Seg $e "  1 thread $($m.potencia.cpu_1thread)" $TH.apagado
    if (-not $m.potencia.medido_na_tomada) { Seg $e '  (bateria)' $TH.ambar }
  } else { Seg $e 'sem benchmark · rode benchmark.ps1' $TH.ambar }
  $d2 = NovaLinha; if ($null -ne $share) { Seg $d2 '▸ ' $ac; Seg $d2 "$share%" "$ac!"; Seg $d2 ' da carga' $ct }
  [void]$it.Add((Duas $e $d2 $in))

  Caixa $tit $w $it $cb $badge $bc "batimento há $(Ha ([datetime]$m.visto))" $altura
}

# ===================== COLUNA LATERAL =====================
function Painel-Frota($slots, $w) {
  $on = @($slots | Where-Object { Esta-Online $_.m }).Count
  $it = New-Object System.Collections.ArrayList
  foreach ($s in $slots) {
    $m = $s.m; $l = NovaLinha
    if (-not $m) {
      Seg $l '○ ' $TH.fraco; Seg $l ($s.slot.rotulo.PadRight(15)) $TH.apagado; Seg $l 'sem dados' $TH.apagado
      [void]$it.Add((Duas $l (Txt 'instalar-casa.bat' $TH.fraco) ($w - 4))); continue
    }
    $vivo = Esta-Online $m
    Seg $l '● ' $(if ($vivo) { $TH.verde } else { $TH.verm }); Seg $l ($s.slot.rotulo.PadRight(15).Substring(0, 15)) "$(if ($vivo) { $s.cor } else { $TH.texto })!"
    if ($vivo) { Medidor $l $m.cpu_pct 10; Seg $l (' {0,3}%' -f [int]$m.cpu_pct) (CorPct $m.cpu_pct) } else { Seg $l 'OFFLINE' "$($TH.verm)!" }
    [void]$it.Add((Duas $l (Txt $(if ($vivo) { Ha ([datetime]$m.visto) } else { "há $(Ha ([datetime]$m.visto))" }) $TH.apagado) ($w - 4)))
  }
  Caixa (Txt ' FROTA ' "$($TH.valor)!") $w $it $TH.fraco "$on/$($slots.Count) ONLINE" "$BG/$(if ($on -eq $slots.Count) { $TH.verde } elseif ($on) { $TH.ambar } else { $TH.verm })!"
}
function Painel-Cluster($slots, $w, $tot) {
  $it = New-Object System.Collections.ArrayList
  $nb = $w - 4 - 9 - 2 - 14
  $a = NovaLinha; Seg $a 'CARGA    ' $TH.label; Medidor $a $tot.carga $nb; Seg $a (' {0,3}%' -f [int]$tot.carga) "$(CorPct $tot.carga)!"; Seg $a ' pela potência' $TH.apagado; [void]$it.Add($a)
  $rp = if ($tot.rt) { 100 * $tot.ru / $tot.rt } else { 0 }
  $a = NovaLinha; Seg $a 'RAM      ' $TH.label; Medidor $a $rp $nb; Seg $a (' {0,3}%' -f [int]$rp) "$(CorPct $rp)!"; Seg $a (' {0:0}/{1:0} GB' -f $tot.ru, $tot.rt) $TH.apagado; [void]$it.Add($a)
  $a = NovaLinha; Seg $a 'THREADS  ' $TH.label; Seg $a "$($tot.thr)" "$($TH.valor)!"; Seg $a '    POTÊNCIA ' $TH.label; Seg $a "$([int]$tot.pot)" "$($TH.valor)!"; Seg $a ' pts' $TH.label; [void]$it.Add($a)
  # divisao de carga
  $bw = $w - 4 - 9
  $a = NovaLinha; Seg $a 'DIVISÃO  ' $TH.label
  $leg = NovaLinha; Seg $leg (' ' * 9)
  $vivos = @($slots | Where-Object { (Esta-Online $_.m) -and $_.m.potencia })
  if ($tot.pot -and $vivos.Count) {
    $usado = 0
    foreach ($s in $vivos) {
      $nn = [int][math]::Round($bw * $s.m.potencia.cpu_todas / $tot.pot); if ($s -eq $vivos[-1] -or $usado + $nn -gt $bw) { $nn = $bw - $usado }
      Seg $a ('█' * $nn) $s.cor; $usado += $nn
      Seg $leg '■ ' $s.cor; Seg $leg $s.slot.rotulo $TH.texto; Seg $leg " $([int](100 * $s.m.potencia.cpu_todas / $tot.pot))%  " "$($s.cor)!"
    }
  } else { Seg $a 'sem benchmark dos motores online' $TH.apagado }
  [void]$it.Add($a); [void]$it.Add($leg)
  Caixa (Txt ' MOTOR TOTAL ' "$($TH.valor)!") $w $it $TH.fraco 'CLUSTER' "$BG/$($TH.azul)!"
}
function Painel-Eventos($slots, $w, [int]$altura) {
  $n = [math]::Max(1, $altura - 2)
  $ev = @(Eventos $slots | Select-Object -First $n)
  $it = New-Object System.Collections.ArrayList
  foreach ($e in $ev) {
    $l = NovaLinha; Seg $l (Hora-Curta $e.t) $TH.apagado; Seg $l '  '
    $mq = [string]$e.maq; Seg $l ($mq.PadRight(15).Substring(0, 15)) $e.cor; Seg $l $e.txt $e.nivel
    [void]$it.Add($l)
  }
  if (-not $ev.Count) { [void]$it.Add((Txt 'nenhum evento ainda' $TH.apagado)) }
  Caixa (Txt ' EVENTOS ' "$($TH.valor)!") $w $it $TH.fraco 'LINHA DO TEMPO' "$BG/$($TH.mag)!" '' $altura
}
function Painel-Fila($w) {
  $it = New-Object System.Collections.ArrayList; $f = $null; try { $f = Ler-Fila } catch {}
  $a = NovaLinha
  if (-not $f -or -not $f.trabs) { Seg $a '▸ ' $TH.ambar; Seg $a 'nenhum trabalhador no ar · motor.ps1 -Trabalhador' $TH.apagado }
  else { Seg $a '▸ ' $TH.verde; Seg $a ((@($f.trabs | ForEach-Object { $_.maquina + $(if ($_.rodando) { '●' } else { '' }) }) -join ' · ')) $TH.texto; Seg $a "   $(@($f.pend).Count) na fila" $TH.label }
  [void]$it.Add($a)
  foreach ($t in @(@($f.rod) | Select-Object -First 1)) { if (-not $t) { continue }; $b = NovaLinha; Seg $b '▶ ' $TH.ciano; Seg $b (Corta "$($t.receita) $(Split-Path ("$($t.arquivos.entrada)".Substring(6)) -Leaf)" ($w - 22)) $TH.valor; Seg $b "  $($t.maquina_exec)" $TH.label; [void]$it.Add($b) }
  foreach ($t in @(@($f.fim) | Select-Object -Last 1)) { if (-not $t) { continue }; $b = NovaLinha; Seg $b $(if ($t.erro) { '✖ ' } else { '✔ ' }) $(if ($t.erro) { $TH.verm } else { $TH.verde }); Seg $b (Corta "$($t.receita) $(Split-Path ("$($t.arquivos.entrada)".Substring(6)) -Leaf)" ($w - 24)) $TH.texto; Seg $b "  $($t.maquina_exec) $($t.duracao_s)s" $TH.label; [void]$it.Add($b) }
  Caixa (Txt ' FILA DE TAREFAS ' "$($TH.valor)!") $w $it $TH.fraco 'FASE 2' "$BG/$($TH.ciano)!"
}

# ===================== CABECALHO =====================
$LETRAS = @{
  'M' = @('███╗   ███╗', '████╗ ████║', '██╔████╔██║', '██║╚██╔╝██║', '██║ ╚═╝ ██║', '╚═╝     ╚═╝')
  'O' = @(' ██████╗ ', '██╔═══██╗', '██║   ██║', '██║   ██║', '╚██████╔╝', ' ╚═════╝ ')
  'T' = @('████████╗', '╚══██╔══╝', '   ██║   ', '   ██║   ', '   ██║   ', '   ╚═╝   ')
  'R' = @('██████╗ ', '██╔══██╗', '██████╔╝', '██╔══██╗', '██║  ██║', '╚═╝  ╚═╝')
  'D' = @('██████╗ ', '██╔══██╗', '██║  ██║', '██║  ██║', '██████╔╝', '╚═════╝ ')
  'U' = @('██╗   ██╗', '██║   ██║', '██║   ██║', '██║   ██║', '╚██████╔╝', ' ╚═════╝ ')
  'P' = @('██████╗ ', '██╔══██╗', '██████╔╝', '██╔═══╝ ', '██║     ', '╚═╝     ')
  'L' = @('██╗     ', '██║     ', '██║     ', '██║     ', '███████╗', '╚══════╝')
  ' ' = @('  ', '  ', '  ', '  ', '  ', '  ')
}
$BANNER = 0..5 | ForEach-Object { $i = $_; ('MOTOR DUPLO'.ToCharArray() | ForEach-Object { $LETRAS[[string]$_][$i] }) -join ' ' }
$GRADE = 0..11 | ForEach-Object { $f = $_ / 11; if ($f -lt 0.5) { Mistura $TH.verde $TH.ciano ($f * 2) } else { Mistura $TH.ciano $TH.azul (($f - 0.5) * 2) } }
function Linha-Banner($i) {
  $txt = $BANNER[$i]; $l = NovaLinha; $n = $txt.Length; $passo = [math]::Ceiling($n / 12)
  for ($p = 0; $p -lt $n; $p += $passo) {
    $pedaco = $txt.Substring($p, [math]::Min($passo, $n - $p)); $c = $GRADE[[math]::Min(11, [int]($p / $passo))]
    # parte "sombra" (╗║╚═╝) mais escura: da profundidade as letras
    foreach ($m2 in [regex]::Matches($pedaco, '█+|[^█]+')) { Seg $l $m2.Value $(if ($m2.Value[0] -eq '█') { $c } else { Mistura $BG $c 0.45 }) }
  }
  , $l
}

function Caixa-Status($w, $slots, $tot, $al) {
  $it = New-Object System.Collections.ArrayList
  $in = $w - 4
  $e = NovaLinha; Seg $e "$($GIRO[$script:quadro % $GIRO.Length]) " $TH.verde; Seg $e 'AO VIVO' "$($TH.verde)!"; Seg $e '  ·  ' $TH.fraco; Seg $e "operador@$Me" $TH.ciano
  $d = NovaLinha; Seg $d (Get-Date -Format 'dd/MM/yyyy') $TH.label; Seg $d '  '; Seg $d (Get-Date -Format 'HH:mm:ss') "$($TH.valor)!"
  [void]$it.Add((Duas $e $d $in))
  $a = NovaLinha; Seg $a 'MOTORES  ' $TH.label
  foreach ($s in $slots) { if (Esta-Online $s.m) { Seg $a '● ' $s.cor } elseif ($s.m) { Seg $a '● ' $TH.verm } else { Seg $a '○ ' $TH.fraco } }
  Seg $a " $($tot.on)/$($slots.Count)" "$($TH.valor)!"; Seg $a '    THREADS ' $TH.label; Seg $a "$($tot.thr)" "$($TH.valor)!"
  Seg $a '    RAM ' $TH.label; Seg $a ('{0:0}/{1:0} GB' -f $tot.ru, $tot.rt) "$($TH.valor)!"
  [void]$it.Add($a)
  $a = NovaLinha; Seg $a 'CARGA    ' $TH.label; Medidor $a $tot.carga ([math]::Max(10, $in - 9 - 2 - 22)); Seg $a (' {0,3}%' -f [int]$tot.carga) "$(CorPct $tot.carga)!"; Seg $a "  $([int]$tot.pot) pts" $TH.apagado
  [void]$it.Add($a)
  $a = NovaLinha; Seg $a 'STATUS   ' $TH.label
  $crit = @($al | Where-Object { $_[0] -eq $TH.verm }).Count
  if ($al.Count) { Seg $a " ▲ $($al.Count) ALERTA(S) " "$BG/$(if ($crit) { $TH.verm } else { $TH.ambar })!"; if ($crit) { Seg $a "  $crit crítico(s)" "$($TH.verm)!" } }
  else { Seg $a ' ✓ SISTEMAS NOMINAIS ' "$BG/$($TH.verde)!"; Seg $a "  $($tot.dados) de $($slots.Count) máquinas reportando" $TH.apagado }
  [void]$it.Add($a)
  Caixa (Txt ' CENTRAL DE OPERAÇÕES ' "$($TH.valor)!") $w $it (Mistura $BG $TH.verde 0.4) 'NOC' "$BG/$($TH.verde)!"
}

# ===================== QUADRO =====================
function Totais($slots) {
  $online = @($slots | Where-Object { Esta-Online $_.m } | ForEach-Object { $_.m })
  $pot = ($online | Where-Object { $_.potencia } | ForEach-Object { [double]$_.potencia.cpu_todas } | Measure-Object -Sum).Sum
  $pond = ($online | Where-Object { $_.potencia } | ForEach-Object { [double]$_.potencia.cpu_todas * $_.cpu_pct } | Measure-Object -Sum).Sum
  $carga = if ($pot) { $pond / $pot } elseif ($online.Count) { ($online | Measure-Object cpu_pct -Average).Average } else { 0 }
  [pscustomobject]@{
    on = $online.Count; dados = @($slots | Where-Object { $_.m }).Count
    thr = [int]($online | Measure-Object nucleos -Sum).Sum
    ru = [double]($online | Measure-Object ram_usada_gb -Sum).Sum; rt = [double]($online | Measure-Object ram_total_gb -Sum).Sum
    pot = [double]$pot; carga = [double]$carga; online = $online
  }
}

function Montar-Quadro($slots, $Wt, $Ht) {
  $tot = Totais $slots
  $al = Alertas $slots
  Detectar-Eventos $slots $al
  $lw = $Wt - 1
  $big = @($slots | Where-Object { $_.m })
  $lado = $Wt -ge 150
  $SW = if ($lado) { [math]::Min(66, [math]::Max(52, [int]($Wt * 0.31))) } else { $lw }
  $area = if ($lado) { $lw - $SW - 2 } else { $lw }
  $nB = [math]::Max(1, $big.Count)
  $cols = [math]::Max(1, [math]::Min($nB, [math]::Floor(($area + 2) / 62)))
  $cw = [int][math]::Floor(($area - 2 * ($cols - 1)) / $cols)
  $nLin = [math]::Ceiling($nB / $cols)
  $base = 15; foreach ($s in $big) { $base = [math]::Max($base, (Base-Cartao $s.m)) }
  $hLado = ($slots.Count + 2) + 7 + 5 + 5   # frota + cluster + fila (ate 3 linhas) + eventos minimo

  # escolhe cabecalho e altura do grafico que cabem na janela
  # prioridade: cartao + CEREBRO (com banner, depois sem) e so entao cartao sozinho
  $comBanner = $false; $gh = 2; $hCer = 0; $achou = $false
  foreach ($querCer in @($true, $false)) {
    foreach ($tenta in @($false)) {
      if ($tenta -and $Wt -lt 150) { continue }
      $hCab = if ($tenta) { 8 } else { 4 }
      $disp = $Ht - $hCab - 2
      $sobra = if ($lado) { [math]::Floor($disp / $nLin) - $base } else { [math]::Floor(($disp - $hLado) / $nLin) - $base }
      $gMin = 2; $cMin = 7
      $precisa = if ($querCer) { $gMin + $cMin } else { $gMin }
      $cabe = $sobra -ge $precisa
      if ($cabe -and $lado) { $cabe = ($nLin * ($base + $sobra) -ge $hLado) -or ($disp -ge $hLado) }
      if ($cabe) {
        $comBanner = $tenta; $achou = $true
        if ($querCer) { $gh = [math]::Max($gMin, [math]::Min(6, $sobra - 16)); $hCer = [math]::Min(22, $sobra - $gh) }
        else { $gh = [math]::Max(2, [math]::Min($(if ($lado) { 14 } else { 8 }), $sobra)) }
        break
      }
    }
    if ($achou) { break }
  }
  $hCard = $base + $gh

  # ---- cartoes ----
  $main = New-Object System.Collections.ArrayList
  if ($big.Count) {
    $cards = @()
    foreach ($s in $big) {
      $share = if ($tot.pot -and $s.m.potencia -and (Esta-Online $s.m)) { [int](100 * $s.m.potencia.cpu_todas / $tot.pot) } else { $null }
      if (-not $hCer -and $cols -eq 1 -and $cw -ge 100) {   # uma coluna larga e sem altura: cerebro ao lado do cartao
        $wc = 60; $ca = Cartao $s $wc $gh $share $hCard; $ce = Caixa-Cerebro $s ($cw - $wc - 2) $hCard
        $cc = New-Object System.Collections.ArrayList
        for ($r = 0; $r -lt $hCard; $r++) { $l = NovaLinha; $l.AddRange((Ajustar $ca[$r] $wc)); Seg $l '  '; $l.AddRange((Ajustar $ce[$r] ($cw - $wc - 2))); [void]$cc.Add($l) }
      } else {
        $cc = Cartao $s $cw $gh $share $hCard
        if ($hCer) { $cc.AddRange((Caixa-Cerebro $s $cw $hCer)) }
      }
      $cards += , $cc
    }
    for ($c0 = 0; $c0 -lt $cards.Count; $c0 += $cols) {
      $grupo = @($cards[$c0..([math]::Min($c0 + $cols, $cards.Count) - 1)])
      for ($r = 0; $r -lt $hCard + $hCer; $r++) {
        $l = NovaLinha
        for ($g = 0; $g -lt $grupo.Count; $g++) { $l.AddRange((Ajustar $grupo[$g][$r] $cw)); if ($g -lt $grupo.Count - 1) { Seg $l '  ' } }
        [void]$main.Add($l)
      }
    }
  } else {
    $main.AddRange((Caixa (Txt ' AGUARDANDO ' "$($TH.valor)!") $area @((Txt 'nenhuma máquina mandou batimento ainda' $TH.apagado)) $TH.fraco))
  }

  # ---- coluna lateral ----
  $side = New-Object System.Collections.ArrayList
  $side.AddRange((Painel-Frota $slots $SW))
  $side.AddRange((Painel-Cluster $slots $SW $tot))
  $resto = if ($lado) { [math]::Max(4, $main.Count - $side.Count - 3) } else { 8 }
  $side.AddRange((Painel-Eventos $slots $SW $resto))
  $side.AddRange((Painel-Fila $SW))

  $corpo = New-Object System.Collections.ArrayList
  if ($lado) {
    $n = [math]::Max($main.Count, $side.Count)
    for ($i = 0; $i -lt $n; $i++) {
      $l = NovaLinha
      if ($i -lt $main.Count) { $l.AddRange((Ajustar $main[$i] $area)) } else { Seg $l (' ' * $area) }
      Seg $l '  '
      if ($i -lt $side.Count) { $l.AddRange((Ajustar $side[$i] $SW)) }
      [void]$corpo.Add($l)
    }
  } else { $corpo.AddRange($main); $corpo.AddRange($side) }

  # ---- cabecalho ----
  $cab = New-Object System.Collections.ArrayList
  if ($comBanner) {
    $bw = $BANNER[0].Length
    $sw2 = $lw - $bw - 4
    $st = Caixa-Status $sw2 $slots $tot $al
    for ($i = 0; $i -lt 6; $i++) { $l = NovaLinha; Seg $l ' '; $l.AddRange((Linha-Banner $i)); Seg $l '   '; $l.AddRange($st[$i]); [void]$cab.Add($l) }
  } else {
    $l = NovaLinha; Seg $l 'MOTOR DUPLO' "$($TH.valor)!"; Seg $l '  ·  central de operações' $TH.label
    [void]$cab.Add((Centro $l $lw))
    $e = NovaLinha; Seg $e " $($GIRO[$script:quadro % $GIRO.Length]) AO VIVO" "$($TH.verde)!"; Seg $e '  │  ' $TH.fraco
    foreach ($s in $slots) { if (Esta-Online $s.m) { Seg $e '●' $s.cor } elseif ($s.m) { Seg $e '●' $TH.verm } else { Seg $e '○' $TH.fraco } }
    Seg $e " $($tot.on)/$($slots.Count)" "$($TH.valor)!"; Seg $e '  │  CARGA ' $TH.label; Seg $e "$([int]$tot.carga)%" "$(CorPct $tot.carga)!"
    Seg $e '  │  RAM ' $TH.label; Seg $e ('{0:0}/{1:0} GB' -f $tot.ru, $tot.rt) $TH.valor
    $d = NovaLinha; Seg $d (Get-Date -Format 'dd/MM HH:mm:ss') "$($TH.valor)!"; Seg $d ' '
    [void]$cab.Add((Duas $e $d $lw))
  }
  # faixa de alertas
  $l = NovaLinha
  if ($al.Count) {
    $crit = @($al | Where-Object { $_[0] -eq $TH.verm }).Count
    Seg $l " ▲ ALERTAS $($al.Count) " "$BG/$(if ($crit) { $TH.verm } else { $TH.ambar })!"; Seg $l ' '
    $primeiro = $true
    foreach ($a in $al) { if (-not $primeiro) { Seg $l '  ◆  ' $TH.fraco }; Seg $l $a[1] $a[0]; $primeiro = $false }
  } else { Seg $l ('━' * $lw) (Mistura $BG $TH.verde 0.3) }
  [void]$cab.Add($l)
  [void]$cab.Add((NovaLinha))

  # ---- rodape ----
  $rod = NovaLinha; Seg $rod ' '
  foreach ($t in @(@('Q', 'sair'), @('B', 'batimento agora'), @('C', 'cérebro HUD'), @('R', 'redesenhar'))) { Seg $rod " $($t[0]) " "$BG/$($TH.label)!"; Seg $rod " $($t[1])   " $TH.label }
  Seg $rod '  ' ; Seg $rod '■' $TH.barra; Seg $rod ' normal  ' $TH.apagado; Seg $rod '■' $TH.ambar; Seg $rod ' atenção  ' $TH.apagado; Seg $rod '■' $TH.verm; Seg $rod ' crítico' $TH.apagado
  $rd = NovaLinha; $cfgA = Config-Alertas
  Seg $rd 'celular ' $TH.fraco; Seg $rd $(if ($cfgA) { '● ligado' } else { '○ desligado' }) $(if ($cfgA) { $TH.verde } else { $TH.apagado }); Seg $rd '  ·  ' $TH.fraco
  Seg $rd "tela 1 s · dados $Intervalo s · batimento 60 s · $(if ($VT) { 'VT 24 bits' } else { 'modo simples' }) " $TH.fraco

  $todas = New-Object System.Collections.ArrayList
  $todas.AddRange($cab); $todas.AddRange($corpo); [void]$todas.Add((NovaLinha)); [void]$todas.Add((Duas $rod $rd $lw))
  , $todas
}

# ===================== SAIDA =====================
function Render-VT($linhas, $Wt, $Ht, [switch]$Solto) {
  $sb = New-Object Text.StringBuilder
  if (-not $Solto) { [void]$sb.Append("$ESC[H") }
  $max = if ($Solto) { $linhas.Count } else { [math]::Min($linhas.Count, $Ht) }
  for ($i = 0; $i -lt $max; $i++) {
    $cur = ''
    foreach ($s in (Ajustar $linhas[$i] ($Wt - 1))) {
      if ($s[1] -ne $cur) { [void]$sb.Append((Sgr $s[1])); $cur = $s[1] }
      [void]$sb.Append($s[0])
    }
    [void]$sb.Append("$ESC[0m")
    if (-not $Solto) { [void]$sb.Append("$ESC[K") }
    if ($i -lt $max - 1 -or $Solto) { [void]$sb.Append("`r`n") }
  }
  if (-not $Solto) { [void]$sb.Append("$ESC[0m$ESC[J") }
  [Console]::Out.Write($sb.ToString())
}
function Render-Simples($linhas, $Wt, $Ht) {
  try { [Console]::SetCursorPosition(0, 0) } catch {}
  $max = [math]::Min($linhas.Count, $Ht - 1)
  for ($i = 0; $i -lt $max; $i++) {
    foreach ($s in (Ajustar $linhas[$i] ($Wt - 1))) {
      $p = $s[1].TrimEnd('!').Split('/')
      Write-Host $s[0] -ForegroundColor (Cor16 $p[0]) -BackgroundColor $(if ($p.Count -gt 1) { Cor16 $p[1] -Fundo } else { 'Black' }) -NoNewline
    }
    Write-Host ''
  }
  for ($i = $max; $i -lt $Ht - 1; $i++) { Write-Host (' ' * ($Wt - 1)) }
}
function Tamanho-Janela {
  $w = $Largura; $h = $Altura
  if (-not $w) { try { $w = [Console]::WindowWidth } catch {}; if (-not $w) { $w = 200 } }
  if (-not $h) { try { $h = [Console]::WindowHeight } catch {}; if (-not $h) { $h = 60 } }
  @($w, $h)
}
function Sair {
  if ($VT) { [Console]::Out.Write("$ESC[0m$ESC[?25h$ESC[?1049l") } else { Clear-Host }
  try { [Console]::CursorVisible = $true; [Console]::TreatControlCAsInput = $false } catch {}
  exit
}

# ---------- modo cerebro: so alimenta a pagina HUD (atalho "Cérebro · Motor Duplo", roda escondido) ----------
if ($Cerebro) {
  $mtx = New-Object Threading.Mutex($false, 'Local\MotorDuploCerebro'); $dono = $false
  try { $dono = $mtx.WaitOne(0) } catch [Threading.AbandonedMutexException] { $dono = $true }
  $slots = Ler-Frota; Atualizar-Cerebros
  Abrir-Pagina $slots
  if (-not $dono) { exit 0 }   # outro motor escondido ja alimenta a pagina
  $fim = (Get-Date).AddHours(6); $ultF = Get-Date
  while ((Get-Date) -lt $fim) {
    Start-Sleep -Milliseconds 1500
    try {
      $novo = $false
      if (((Get-Date) - $ultF).TotalSeconds -ge 5) { $slots = Ler-Frota; $ultF = Get-Date; $novo = $true }
      if (((Get-Date) - $ultimoBat).TotalSeconds -ge 60) { Batimento-Fundo -F; $ultimoBat = Get-Date }
      $assAnt = $CER_ASS; Atualizar-Cerebros
      if ($novo -or $CER_ASS -ne $assAnt) { Escrever-Pagina $slots | Out-Null }
    } catch {}
  }
  exit 0
}
# ---------- um quadro so (teste/captura) ----------
if ($UmaVez) {
  $tam = Tamanho-Janela
  $slots = Ler-Frota; Atualizar-Cerebros
  Render-VT (Montar-Quadro $slots $tam[0] $tam[1]) $tam[0] $tam[1] -Solto
  exit 0
}

# ---------- laco principal ----------
try { $Host.UI.RawUI.WindowTitle = 'MOTOR DUPLO' } catch {}
try { [Console]::TreatControlCAsInput = $true } catch {}
if ($VT) { [Console]::Out.Write("$ESC[?1049h$ESC[?25l$ESC[2J") }   # tela alternativa: ao sair o terminal volta como estava
else { try { $Host.UI.RawUI.BackgroundColor = 'Black'; [Console]::CursorVisible = $false } catch {}; Clear-Host }

$slots = $null; $ultCer = [datetime]::MinValue
while ($true) {
  if (((Get-Date) - $ultimoBat).TotalSeconds -ge 60) { Batimento-Fundo -F; $ultimoBat = Get-Date }
  if (-not $slots -or ((Get-Date) - $ultimaLeitura).TotalSeconds -ge $Intervalo) { $slots = Ler-Frota; $ultimaLeitura = Get-Date }
  if (((Get-Date) - $ultCer).TotalSeconds -ge $(if ($PAGINA) { 0.9 } else { 3 })) { Atualizar-Cerebros; if ($PAGINA) { try { Escrever-Pagina $slots | Out-Null } catch {} }; $ultCer = Get-Date }
  $tam = Tamanho-Janela
  if ("$tam" -ne $tamAnt) { if ($VT) { [Console]::Out.Write("$ESC[2J") } else { Clear-Host }; $tamAnt = "$tam" }
  $q = Montar-Quadro $slots $tam[0] $tam[1]
  if ($VT) { Render-VT $q $tam[0] $tam[1] } else { Render-Simples $q $tam[0] $tam[1] }
  $script:quadro++

  $fim = (Get-Date).AddMilliseconds(1000)
  while ((Get-Date) -lt $fim) {
    if ([Console]::KeyAvailable) {
      $k = [Console]::ReadKey($true)
      if ($k.KeyChar -eq 'q' -or $k.Key -eq 'Escape' -or (($k.Modifiers -band [ConsoleModifiers]::Control) -and $k.Key -eq 'C')) { Sair }
      if ($k.KeyChar -eq 'b') { Batimento-Fundo -F; $ultimoBat = Get-Date; $ultimaLeitura = [datetime]::MinValue; break }
      if ($k.KeyChar -eq 'c') { try { Abrir-Pagina $slots } catch {}; break }
      if ($k.KeyChar -eq 'r') { $tamAnt = ''; $ultimaLeitura = [datetime]::MinValue; break }
    }
    if ("$(Tamanho-Janela)" -ne $tamAnt) { break }
    Start-Sleep -Milliseconds 80
  }
}
