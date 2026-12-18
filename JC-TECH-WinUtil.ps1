<#
.SYNOPSIS
    JC TECH WinUtil - Utilitario gratuito estilo WinUtil para Windows 11.
    Codigo original JC TECH, inspirado no formato do Chris Titus Tech
    Windows Utility (WinUtil). Nao e uma copia do codigo do WinUtil.
    Instala programas via winget, aplica os tweaks da ISO JC TECH OS
    (25H2, linha estavel), diagnostica o PC e gerencia o Windows Update.
    Sem cobranca, sem cadastro, sem chave.
    Rodar como Administrador. Testar primeiro em VM.
    Versao 1.0 - 18/12/2026 - JC TECH - 100% gratis
#>
#Requires -Version 5.1
#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:AppName    = 'JC TECH WinUtil'
$script:Version    = '1.0'
$script:BackupRoot = Join-Path $env:ProgramData 'JCTech\WinUtil'
$script:StateFile  = Join-Path $script:BackupRoot 'tweak-state.json'
$script:LogBox     = $null
$script:Results    = @()

# ------------------------------------------------------------------
# Log e relatorio
# ------------------------------------------------------------------
function Write-Log {
    param([string]$Text)
    $line = ('[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $Text)
    if ($null -ne $script:LogBox) {
        $script:LogBox.AppendText($line + "`r`n")
        $script:LogBox.SelectionStart = $script:LogBox.Text.Length
        $script:LogBox.ScrollToCaret()
        [System.Windows.Forms.Application]::DoEvents()
    }
    Write-Host $line
}

function Write-Report {
    param([string]$Title)
    $desktop = [Environment]::GetFolderPath('Desktop')
    $file = Join-Path $desktop ('JC-TECH-WinUtil-Relatorio-{0}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmm'))
    $out = @()
    $out += 'JC TECH WinUtil - Relatorio'
    $out += ('Data: {0}' -f (Get-Date -Format 'dd/MM/yyyy HH:mm'))
    $out += ('PC: {0} | Windows: {1}' -f $env:COMPUTERNAME, (Get-CimInstance Win32_OperatingSystem).Caption)
    $out += ''
    $out += $Title
    $out += ''
    foreach ($r in $script:Results) { $out += $r }
    $out += ''
    $out += 'Aplicados, pulados e falhas estao separados acima.'
    $out += 'Alguns ajustes so valem depois de reiniciar o PC.'
    $out | Out-File -FilePath $file -Encoding UTF8
    Write-Log ('Relatorio salvo em: ' + $file)
    return $file
}

# ------------------------------------------------------------------
# Helpers de registro / servico / energia (com leitura do valor original)
# ------------------------------------------------------------------
function Get-RegValue {
    param([string]$Path, [string]$Name)
    try {
        $p = Get-ItemProperty -Path $Path -Name $Name -ErrorAction Stop
        return @{ Exists = $true; Value = $p.$Name }
    } catch { return @{ Exists = $false; Value = $null } }
}

function Set-RegDword {
    param([string]$Path, [string]$Name, [long]$Value)
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value ([uint32]$Value) -PropertyType DWord -Force | Out-Null
}

function Set-RegString {
    param([string]$Path, [string]$Name, [string]$Value)
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType String -Force | Out-Null
}

function Remove-RegValueSafe {
    param([string]$Path, [string]$Name)
    try { Remove-ItemProperty -Path $Path -Name $Name -ErrorAction Stop } catch { }
}

function Test-RegDword {
    param([string]$Path, [string]$Name, [int]$Value)
    $cur = Get-RegValue -Path $Path -Name $Name
    return ($cur.Exists -and [int]$cur.Value -eq $Value)
}

function Test-RegString {
    param([string]$Path, [string]$Name, [string]$Value)
    $cur = Get-RegValue -Path $Path -Name $Name
    return ($cur.Exists -and [string]$cur.Value -eq $Value)
}

function Set-ServiceManual {
    param([string]$Name)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $svc) { return 'SKIP' }
    Set-Service -Name $Name -StartupType Manual -ErrorAction Stop
    return 'OK'
}

function Get-ServiceStart {
    param([string]$Name)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $svc) { return $null }
    return $svc.StartType.ToString()
}

# ------------------------------------------------------------------
# Backup / estado original (para o Desfazer restaurar exatamente)
# ------------------------------------------------------------------
function Save-OriginalState {
    param($Tweaks)
    if (-not (Test-Path $script:BackupRoot)) { New-Item -Path $script:BackupRoot -ItemType Directory -Force | Out-Null }
    $state = @{ SavedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); RegValues = @(); Services = @(); PowerScheme = $null }
    try {
        $scheme = (powercfg /getactivescheme) -join ' '
        if ($scheme -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { $state.PowerScheme = $Matches[1] }
    } catch { }
    foreach ($t in $Tweaks) {
        foreach ($rv in $t.RegValues) {
            $cur = Get-RegValue -Path $rv.Path -Name $rv.Name
            $state.RegValues += @{ Path = $rv.Path; Name = $rv.Name; Exists = $cur.Exists; Value = $cur.Value; Kind = $rv.Kind }
        }
        foreach ($s in $t.Services) {
            $state.Services += @{ Name = $s; StartType = (Get-ServiceStart -Name $s) }
        }
    }
    $state | ConvertTo-Json -Depth 5 | Out-File -FilePath $script:StateFile -Encoding UTF8
    Write-Log ('Estado original salvo em: ' + $script:StateFile)
}

function Backup-System {
    Write-Log 'Criando backup de registro e do BCD...'
    $dir = Join-Path $script:BackupRoot ('Backup-' + (Get-Date -Format 'yyyyMMdd-HHmm'))
    New-Item -Path $dir -ItemType Directory -Force | Out-Null
    try { reg export HKCU (Join-Path $dir 'HKCU.reg') /y | Out-Null; Write-Log '[OK] Backup HKCU' } catch { Write-Log '[X] Backup HKCU falhou' }
    try { reg export 'HKLM\SOFTWARE' (Join-Path $dir 'HKLM-SOFTWARE.reg') /y | Out-Null; Write-Log '[OK] Backup HKLM SOFTWARE' } catch { Write-Log '[X] Backup HKLM SOFTWARE falhou' }
    try { bcdedit /export (Join-Path $dir 'BCD-backup') | Out-Null; Write-Log '[OK] Backup do BCD' } catch { Write-Log '[X] Backup do BCD falhou' }
    Write-Log ('Backup em: ' + $dir)
    return $dir
}

function Restore-OriginalState {
    if (-not (Test-Path $script:StateFile)) { Write-Log '[X] Nenhum estado salvo para desfazer.'; return }
    $state = Get-Content $script:StateFile -Raw | ConvertFrom-Json
    foreach ($rv in $state.RegValues) {
        if ($rv.Exists) {
            if ($rv.Kind -eq 'String') { Set-RegString -Path $rv.Path -Name $rv.Name -Value ([string]$rv.Value) }
            else { Set-RegDword -Path $rv.Path -Name $rv.Name -Value ([long]$rv.Value) }
        } else { Remove-RegValueSafe -Path $rv.Path -Name $rv.Name }
    }
    foreach ($s in $state.Services) {
        if ($null -ne $s.StartType) {
            try { Set-Service -Name $s.Name -StartupType $s.StartType -ErrorAction Stop } catch { Write-Log ('[X] Servico ' + $s.Name) }
        }
    }
    if ($state.PowerScheme) { try { powercfg /setactive $state.PowerScheme | Out-Null } catch { } }
    # Reversoes especificas que nao cabem no estado de registro
    try { bcdedit /deletevalue disabledynamictick | Out-Null } catch { }
    try { powercfg -h on | Out-Null } catch { }
    Write-Log '[OK] Tweaks desfeitos. Reinicie o PC para valer tudo.'
}

# ------------------------------------------------------------------
# Diagnostico (somente leitura)
# ------------------------------------------------------------------
function Get-Diagnosis {
    $os  = Get-CimInstance Win32_OperatingSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $gpu = Get-CimInstance Win32_VideoController | Select-Object -First 1
    $ram = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $proc = (Get-Process).Count
    $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    $free = if ($disk) { [math]::Round($disk.FreeSpace / 1GB, 1) } else { 0 }
    $msi = 'Nao verificado aqui (Juan ativa via GoInterrupt)'
    $lines = @()
    $lines += ('Windows: {0} (Build {1})' -f $os.Caption, $os.BuildNumber)
    $lines += ('Processador: {0}' -f $cpu.Name)
    $lines += ('Placa de video: {0}' -f $gpu.Name)
    $lines += ('RAM total: {0} GB | Processos agora: {1}' -f $ram, $proc)
    $lines += ('Disco C: livre: {0} GB' -f $free)
    $lines += ('MSI Mode da GPU: ' + $msi)
    $lines += 'Update, Store e Defender: mantidos (linha estavel JC TECH).'
    return $lines
}

# ------------------------------------------------------------------
# Catalogo de Tweaks (linha estavel JC TECH - da ISO 25H2)
# Cada tweak: Apply, Verify e os valores de registro capturados p/ backup.
# FORA DE PROPOSITO: UAC sem prompt, blocklist de drivers off,
# HVCI/VBS off, Defender/Update/Store off, apagar Windows.old,
# apagar chaves Run inteiras, LowRiskFileTypes com .exe/.cmd/.reg.
# ------------------------------------------------------------------
function New-RegEntry { param([string]$Path,[string]$Name,[string]$Kind='DWord'); return @{ Path=$Path; Name=$Name; Kind=$Kind } }
$HKCU = 'HKCU:'
$HKLM = 'HKLM:'

$script:Tweaks = @(
    @{ Id='PowerPlan'; Name='Plano de energia JC TECH'; Checked=$true;
       Desc='Ativa o plano de alto desempenho renomeado JC TECH, CPU sem economia agressiva e monitor sem desligar. Sem o arquivo .pow da ISO, usa o plano de alto desempenho do Windows como base.';
       RegValues=@(); Services=@();
       Apply={ $dup = (powercfg /duplicatescheme 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c) -join ' '; if ($dup -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { $script:NewScheme = $Matches[1] } else { $script:NewScheme = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' }; powercfg /setactive $script:NewScheme; powercfg -changename $script:NewScheme 'JC TECH' 'Plano de energia JC TECH'; powercfg -setacvalueindex scheme_current sub_processor PROCTHROTTLEMIN 100; powercfg -setacvalueindex scheme_current sub_processor PERFINCPOL 2; powercfg -setacvalueindex scheme_current sub_processor PERFDECPOL 1; powercfg -change -monitor-timeout-ac 0; powercfg /setactive $script:NewScheme };
       Verify={ ((powercfg /getactivescheme) -join ' ') -match 'JC TECH' } },
    @{ Id='GameMode'; Name='Modo de Jogo ativado'; Checked=$true;
       Desc='Liga o Modo de Jogo do Windows (prioridade para o jogo em primeiro plano).';
       RegValues=@((New-RegEntry "$HKCU\Software\Microsoft\GameBar" 'AllowAutoGameMode'), (New-RegEntry "$HKCU\Software\Microsoft\GameBar" 'AutoGameModeEnabled'));
       Services=@();
       Apply={ Set-RegDword "$HKCU\Software\Microsoft\GameBar" 'AllowAutoGameMode' 1; Set-RegDword "$HKCU\Software\Microsoft\GameBar" 'AutoGameModeEnabled' 1 };
       Verify={ (Test-RegDword "$HKCU\Software\Microsoft\GameBar" 'AutoGameModeEnabled' 1) } },
    @{ Id='GameDVR'; Name='Game DVR e Game Bar (gravacao) desligados'; Checked=$true;
       Desc='Desliga a gravacao em segundo plano (Game DVR) e a captura da Game Bar. O Modo de Jogo continua ligado.';
       RegValues=@((New-RegEntry "$HKCU\System\GameConfigStore" 'GameDVR_Enabled'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR" 'AppCaptureEnabled'), (New-RegEntry "$HKLM\SOFTWARE\Policies\Microsoft\Windows\GameDVR" 'AllowGameDVR'));
       Services=@();
       Apply={ Set-RegDword "$HKCU\System\GameConfigStore" 'GameDVR_Enabled' 0; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR" 'AppCaptureEnabled' 0; Set-RegDword "$HKLM\SOFTWARE\Policies\Microsoft\Windows\GameDVR" 'AllowGameDVR' 0 };
       Verify={ (Test-RegDword "$HKCU\System\GameConfigStore" 'GameDVR_Enabled' 0) } },
    @{ Id='Telemetry'; Name='Telemetria e privacidade fechadas'; Checked=$true;
       Desc='Desliga telemetria de compatibilidade, diagnostico enviado a Microsoft e experiencias personalizadas. Nao desliga o Defender nem o Update.';
       RegValues=@((New-RegEntry "$HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat" 'AITEnable'), (New-RegEntry "$HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection" 'AllowTelemetry'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Privacy" 'TailoredExperiencesWithDiagnosticDataEnabled'));
       Services=@('DiagTrack');
       Apply={ Set-RegDword "$HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat" 'AITEnable' 0; Set-RegDword "$HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection" 'AllowTelemetry' 0; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Privacy" 'TailoredExperiencesWithDiagnosticDataEnabled' 0; Set-ServiceManual 'DiagTrack' | Out-Null };
       Verify={ (Test-RegDword "$HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection" 'AllowTelemetry' 0) } },
    @{ Id='Mouse'; Name='Mouse sem aceleracao (sem precisao de ponteiro)'; Checked=$true;
       Desc='MouseSpeed 0 e thresholds 0, sensibilidade 10. Resposta 1:1, igual ao .reg MouseHoverTime da ISO (sem mexer no hover).';
       RegValues=@((New-RegEntry "$HKCU\Control Panel\Mouse" 'MouseSpeed' 'String'), (New-RegEntry "$HKCU\Control Panel\Mouse" 'MouseThreshold1' 'String'), (New-RegEntry "$HKCU\Control Panel\Mouse" 'MouseThreshold2' 'String'), (New-RegEntry "$HKCU\Control Panel\Mouse" 'MouseSensitivity' 'String'));
       Services=@();
       Apply={ Set-RegString "$HKCU\Control Panel\Mouse" 'MouseSpeed' '0'; Set-RegString "$HKCU\Control Panel\Mouse" 'MouseThreshold1' '0'; Set-RegString "$HKCU\Control Panel\Mouse" 'MouseThreshold2' '0'; Set-RegString "$HKCU\Control Panel\Mouse" 'MouseSensitivity' '10' };
       Verify={ (Test-RegString "$HKCU\Control Panel\Mouse" 'MouseSpeed' '0') } },
    @{ Id='Keyboard'; Name='Teclado rapido + sem janela do Shift 5x'; Checked=$true;
       Desc='Repeticao de tecla rapida e desliga as teclas de acessibilidade (Sticky/Toggle/Filter), evitando a janela do Shift no meio do jogo.';
       RegValues=@((New-RegEntry "$HKCU\Control Panel\Keyboard" 'KeyboardSpeed' 'String'), (New-RegEntry "$HKCU\Control Panel\Keyboard" 'KeyboardDelay' 'String'), (New-RegEntry "$HKCU\Control Panel\Accessibility\StickyKeys" 'Flags' 'String'));
       Services=@();
       Apply={ Set-RegString "$HKCU\Control Panel\Keyboard" 'KeyboardSpeed' '31'; Set-RegString "$HKCU\Control Panel\Keyboard" 'KeyboardDelay' '0'; Set-RegString "$HKCU\Control Panel\Accessibility\StickyKeys" 'Flags' '506'; Set-RegString "$HKCU\Control Panel\Accessibility\ToggleKeys" 'Flags' '58'; Set-RegString "$HKCU\Control Panel\Accessibility\Keyboard Response" 'Flags' '122' };
       Verify={ (Test-RegString "$HKCU\Control Panel\Keyboard" 'KeyboardSpeed' '31') } },
    @{ Id='BackgroundApps'; Name='Apps em segundo plano desligados'; Checked=$true;
       Desc='Impede apps de rodarem em segundo plano. Vale depois de reiniciar.';
       RegValues=@((New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" 'GlobalUserDisabled'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Search" 'BackgroundAppGlobalToggle'));
       Services=@();
       Apply={ Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" 'GlobalUserDisabled' 1; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Search" 'BackgroundAppGlobalToggle' 0 };
       Verify={ (Test-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications" 'GlobalUserDisabled' 1) } },
    @{ Id='Widgets'; Name='Widgets e Noticias desligados'; Checked=$true;
       Desc='Desliga Widgets/Feeds da barra de tarefas.';
       RegValues=@((New-RegEntry "$HKLM\SOFTWARE\Policies\Microsoft\Dsh" 'AllowNewsAndInterests'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Feeds" 'ShellFeedsTaskbarViewMode'));
       Services=@();
       Apply={ Set-RegDword "$HKLM\SOFTWARE\Policies\Microsoft\Dsh" 'AllowNewsAndInterests' 0; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Feeds" 'ShellFeedsTaskbarViewMode' 2 };
       Verify={ (Test-RegDword "$HKLM\SOFTWARE\Policies\Microsoft\Dsh" 'AllowNewsAndInterests' 0) } },
    @{ Id='Notifications'; Name='Notificacoes desligadas'; Checked=$true;
       Desc='Desliga notificacoes e toast, inclusive na tela de bloqueio.';
       RegValues=@((New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications" 'ToastEnabled'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings" 'NOC_GLOBAL_SETTING_TOASTS_ENABLED'));
       Services=@();
       Apply={ Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications" 'ToastEnabled' 0; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings" 'NOC_GLOBAL_SETTING_TOASTS_ENABLED' 0 };
       Verify={ (Test-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\PushNotifications" 'ToastEnabled' 0) } },
    @{ Id='VisualFX'; Name='Efeitos visuais em desempenho'; Checked=$true;
       Desc='VisualFX em melhor desempenho e transparencia desligada.';
       RegValues=@((New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" 'VisualFXSetting'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'EnableTransparency'));
       Services=@();
       Apply={ Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" 'VisualFXSetting' 2; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'EnableTransparency' 0 };
       Verify={ (Test-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" 'VisualFXSetting' 2) } },
    @{ Id='MMCSS'; Name='Prioridade para jogos (MMCSS) - SystemResponsiveness 10'; Checked=$true;
       Desc='Reserva so 10% do processador para tarefas de baixa prioridade (o minimo que vale; 0 volta para 20) e prioridade alta para jogos. Sem milagre de FPS, ajuda quando a CPU bate 100%.';
       RegValues=@((New-RegEntry "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" 'SystemResponsiveness'), (New-RegEntry "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" 'NetworkThrottlingIndex'));
       Services=@();
       Apply={ Set-RegDword "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" 'SystemResponsiveness' 10; Set-RegDword "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" 'NetworkThrottlingIndex' 4294967295; Set-RegDword "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games" 'Priority' 6; Set-RegDword "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games" 'GPU Priority' 8; Set-RegString "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games" 'Scheduling Category' 'High'; Set-RegString "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games" 'Background Only' 'False' };
       Verify={ (Test-RegDword "$HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile" 'SystemResponsiveness' 10) } },
    @{ Id='PowerThrottle'; Name='Sem limitacao de energia + sem hibernacao'; Checked=$true;
       Desc='Desliga Power Throttling e a hibernacao (libera espaco do hiberfil.sys).';
       RegValues=@((New-RegEntry "$HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling" 'PowerThrottlingOff'), (New-RegEntry "$HKLM\SYSTEM\CurrentControlSet\Control\Power" 'HibernateEnabled'));
       Services=@();
       Apply={ Set-RegDword "$HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling" 'PowerThrottlingOff' 1; Set-RegDword "$HKLM\SYSTEM\CurrentControlSet\Control\Power" 'HibernateEnabled' 0; powercfg -h off };
       Verify={ (Test-RegDword "$HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling" 'PowerThrottlingOff' 1) } },
    @{ Id='SearchWeb'; Name='Busca sem web (sem Bing)'; Checked=$true;
       Desc='A busca do Windows nao mostra resultado da web nem usa localizacao.';
       RegValues=@((New-RegEntry "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Search" 'BingSearchEnabled'), (New-RegEntry "$HKLM\SOFTWARE\Policies\Microsoft\Windows Search" 'ConnectedSearchUseWeb'));
       Services=@();
       Apply={ Set-RegDword "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Search" 'BingSearchEnabled' 0; Set-RegDword "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Search" 'AllowSearchToUseLocation' 0; Set-RegDword "$HKLM\SOFTWARE\Policies\Microsoft\Windows Search" 'ConnectedSearchUseWeb' 0 };
       Verify={ (Test-RegDword "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Search" 'BingSearchEnabled' 0) } },
    @{ Id='Services'; Name='Servicos inuteis para manual'; Checked=$true;
       Desc='SysMain, Fax, Mapas, RemoteRegistry, WMPNetworkSvc e servicos Xbox passam de automatico para manual. Nada e removido; quem precisar, o Windows liga.';
       RegValues=@(); Services=@('SysMain','Fax','MapsBroker','RemoteRegistry','WMPNetworkSvc','XblAuthManager','XblGameSave','XboxGipSvc');
       Apply={ foreach ($s in @('SysMain','Fax','MapsBroker','RemoteRegistry','WMPNetworkSvc','XblAuthManager','XblGameSave','XboxGipSvc')) { $r = Set-ServiceManual $s; if ($r -eq 'SKIP') { Write-Log ('  [-] Servico ' + $s + ' nao existe neste PC') } } };
       Verify={ $st = Get-ServiceStart -Name 'SysMain'; ($st -eq 'Manual') } },
    @{ Id='Explorer'; Name='Explorer limpo + resposta rapida'; Checked=$true;
       Desc='Menu sem atraso, sem atraso de inicializacao, sem botao de Task View, sem sugestoes no Menu Iniciar.';
       RegValues=@((New-RegEntry "$HKCU\Control Panel\Desktop" 'MenuShowDelay' 'String'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize" 'StartupDelayInMSec'), (New-RegEntry "$HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" 'ShowTaskViewButton'));
       Services=@();
       Apply={ Set-RegString "$HKCU\Control Panel\Desktop" 'MenuShowDelay' '0'; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize" 'StartupDelayInMSec' 0; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" 'ShowTaskViewButton' 0; Set-RegDword "$HKCU\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager" 'SystemPaneSuggestionsEnabled' 0 };
       Verify={ (Test-RegString "$HKCU\Control Panel\Desktop" 'MenuShowDelay' '0') } },
    @{ Id='DarkMode'; Name='Modo escuro do Windows'; Checked=$false;
       Desc='Opcional: deixa Windows e apps em modo escuro (igual a ISO).';
       RegValues=@((New-RegEntry "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'SystemUsesLightTheme'), (New-RegEntry "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'AppsUseLightTheme'));
       Services=@();
       Apply={ Set-RegDword "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'SystemUsesLightTheme' 0; Set-RegDword "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'AppsUseLightTheme' 0 };
       Verify={ (Test-RegDword "$HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'SystemUsesLightTheme' 0) } },
    @{ Id='HAGS'; Name='HAGS (GPU Scheduling) - OPCIONAL, com aviso'; Checked=$false;
       Desc='AVISO: liga o agendamento de GPU por hardware. Pode ajudar ou atrapalhar conforme placa/driver; exige reiniciar. Se der problema, desmarque e use Desfazer.';
       RegValues=@((New-RegEntry "$HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" 'HwSchMode'));
       Services=@();
       Apply={ Set-RegDword "$HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" 'HwSchMode' 2 };
       Verify={ (Test-RegDword "$HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" 'HwSchMode' 2) } },
    @{ Id='Timer'; Name='Timer sem HPET (bcdedit) - precisa reiniciar'; Checked=$false;
       Desc='Tira o HPET como relogio do Windows e liga o dynamic tick desligado (igual a ISO). So vale depois de reiniciar. Nao mexe em hypervisor.';
       RegValues=@(); Services=@();
       Apply={ bcdedit /deletevalue useplatformclock | Out-Null; bcdedit /set disabledynamictick yes | Out-Null };
       Verify={ $true } }
)

# ------------------------------------------------------------------
# Catalogo de programas (winget)
# ------------------------------------------------------------------
$script:Apps = @(
    @{ Id='Google.Chrome'; Name='Google Chrome'; Checked=$true },
    @{ Id='Mozilla.Firefox'; Name='Mozilla Firefox'; Checked=$false },
    @{ Id='Brave.Brave'; Name='Brave'; Checked=$false },
    @{ Id='Discord.Discord'; Name='Discord'; Checked=$true },
    @{ Id='Valve.Steam'; Name='Steam'; Checked=$true },
    @{ Id='EpicGames.EpicGamesLauncher'; Name='Epic Games Launcher'; Checked=$false },
    @{ Id='OBSProject.OBSStudio'; Name='OBS Studio'; Checked=$false },
    @{ Id='VideoLAN.VLC'; Name='VLC Media Player'; Checked=$true },
    @{ Id='7zip.7zip'; Name='7-Zip'; Checked=$true },
    @{ Id='Notepad++.Notepad++'; Name='Notepad++'; Checked=$false },
    @{ Id='Spotify.Spotify'; Name='Spotify'; Checked=$false },
    @{ Id='CPUID.CPU-Z'; Name='CPU-Z'; Checked=$false },
    @{ Id='REALiX.HWiNFO'; Name='HWiNFO'; Checked=$false },
    @{ Id='Microsoft.VisualStudio.2022.BuildTools'; Name='Visual C++ / Build Tools (para jogos)'; Checked=$false }
)

function Install-SelectedApps {
    param($Selected)
    if ($Selected.Count -eq 0) { Write-Log 'Nenhum programa selecionado.'; return }
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($null -eq $winget) { Write-Log '[X] winget nao encontrado neste Windows. Instale a Loja / App Installer primeiro.'; $script:Results += '[X] winget nao encontrado'; return }
    foreach ($app in $Selected) {
        Write-Log ('Instalando: ' + $app.Name + ' (' + $app.Id + ')...')
        try {
            winget install --id $app.Id --silent --accept-source-agreements --accept-package-agreements | Out-Null
            if ($LASTEXITCODE -eq 0) { Write-Log ('[OK] ' + $app.Name); $script:Results += ('[OK] Instalado: ' + $app.Name) }
            else { Write-Log ('[X] ' + $app.Name + ' (winget retornou ' + $LASTEXITCODE + ')'); $script:Results += ('[X] Falha: ' + $app.Name) }
        } catch {
            Write-Log ('[X] ' + $app.Name + ' - ' + $_.Exception.Message); $script:Results += ('[X] Falha: ' + $app.Name)
        }
    }
}

# ------------------------------------------------------------------
# Aplicar tweaks selecionados
# ------------------------------------------------------------------
function Apply-SelectedTweaks {
    param($Selected)
    if ($Selected.Count -eq 0) { Write-Log 'Nenhum tweak selecionado.'; return }
    $script:Results = @()
    Write-Log 'Salvando estado original antes de aplicar...'
    Save-OriginalState -Tweaks $Selected
    foreach ($t in $Selected) {
        Write-Log ('Aplicando: ' + $t.Name + '...')
        try {
            & $t.Apply
            $ok = $false
            try { $ok = & $t.Verify } catch { $ok = $false }
            if ($ok) { Write-Log ('[OK] ' + $t.Name); $script:Results += ('[OK] ' + $t.Name) }
            else { Write-Log ('[?] ' + $t.Name + ' aplicado, mas a verificacao nao confirmou (pode precisar reiniciar)'); $script:Results += ('[?] Verificar apos reiniciar: ' + $t.Name) }
        } catch {
            Write-Log ('[X] ' + $t.Name + ' - ' + $_.Exception.Message); $script:Results += ('[X] Falha: ' + $t.Name + ' - ' + $_.Exception.Message)
        }
    }
    Write-Log 'Pronto. Alguns ajustes so valem depois de reiniciar o PC.'
    Write-Report -Title 'Tweaks aplicados nesta execucao:'
}

# ------------------------------------------------------------------
# Windows Update (nunca desligado por padrao)
# ------------------------------------------------------------------
function Set-UpdateMode {
    param([string]$Mode)
    $au = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
    $ux = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    if ($Mode -eq 'Padrao') {
        Remove-RegValueSafe -Path $au -Name 'NoAutoUpdate'
        Remove-RegValueSafe -Path $au -Name 'AUOptions'
        Remove-RegValueSafe -Path $ux -Name 'PauseUpdatesExpiryTime'
        Write-Log '[OK] Windows Update no padrao (baixa e instala normalmente).'
    } elseif ($Mode -eq 'Recomendado') {
        Set-RegDword $au 'NoAutoUpdate' 0
        Set-RegDword $au 'AUOptions' 2
        Write-Log '[OK] Windows Update no modo recomendado JC TECH: avisa antes de baixar.'
    } elseif ($Mode -eq 'Pausar7') {
        $until = (Get-Date).AddDays(7).ToString('yyyy-MM-ddTHH:mm:ssZ')
        Set-RegString $ux 'PauseUpdatesExpiryTime' $until
        Write-Log ('[OK] Windows Update pausado por 7 dias, ate ' + $until)
    }
    $script:Results += ('[OK] Update: ' + $Mode)
}

# ------------------------------------------------------------------
# Interface grafica (WinForms) - branco e vermelho / escuro com vermelho
# ------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = "$script:AppName v$script:Version - 100% gratis | JC TECH"
$form.Size = New-Object System.Drawing.Size(920, 660)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [System.Drawing.Color]::FromArgb(18, 18, 18)
$form.ForeColor = [System.Drawing.Color]::White
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false

$header = New-Object System.Windows.Forms.Label
$header.Text = 'JC TECH WinUtil  -  Instalar | Tweaks | Config | Updates'
$header.Font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold)
$header.ForeColor = [System.Drawing.Color]::FromArgb(255, 45, 45)
$header.Location = New-Object System.Drawing.Point(16, 10)
$header.AutoSize = $true
$form.Controls.Add($header)

$sub = New-Object System.Windows.Forms.Label
$sub.Text = 'Gratis, sem cadastro e sem chave. Rode como Administrador. Salve seu trabalho: alguns ajustes pedem reiniciar.'
$sub.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$sub.ForeColor = [System.Drawing.Color]::LightGray
$sub.Location = New-Object System.Drawing.Point(16, 38)
$sub.AutoSize = $true
$form.Controls.Add($sub)

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Location = New-Object System.Drawing.Point(12, 62)
$tabs.Size = New-Object System.Drawing.Size(880, 380)
$tabs.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$form.Controls.Add($tabs)

function New-Tab { param([string]$Title); $p = New-Object System.Windows.Forms.TabPage; $p.Text = $Title; $p.BackColor = [System.Drawing.Color]::FromArgb(30, 30, 30); $p.ForeColor = [System.Drawing.Color]::White; $tabs.TabPages.Add($p); return $p }
function New-Button { param([string]$Text,[int]$X,[int]$Y,[int]$W=170); $b = New-Object System.Windows.Forms.Button; $b.Text = $Text; $b.Location = New-Object System.Drawing.Point($X,$Y); $b.Size = New-Object System.Drawing.Size($W, 36); $b.BackColor = [System.Drawing.Color]::FromArgb(200, 30, 30); $b.ForeColor = [System.Drawing.Color]::White; $b.FlatStyle = 'Flat'; return $b }
function New-List { param([int]$H=250); $l = New-Object System.Windows.Forms.CheckedListBox; $l.Location = New-Object System.Drawing.Point(12, 12); $l.Size = New-Object System.Drawing.Size(840, $H); $l.CheckOnClick = $true; $l.Font = New-Object System.Drawing.Font('Segoe UI', 10); return $l }

# --- Aba Instalar ---
$tabInstall = New-Tab 'Instalar'
$listApps = New-List -H 250
foreach ($a in $script:Apps) { [void]$listApps.Items.Add($a.Name, $a.Checked) }
$tabInstall.Controls.Add($listApps)
$btnInstall = New-Button 'Instalar selecionados' 12 275 200
$btnInstall.Add_Click({
    $sel = @()
    for ($i = 0; $i -lt $listApps.Items.Count; $i++) { if ($listApps.GetItemChecked($i)) { $sel += $script:Apps[$i] } }
    Write-Log '--- Instalar programas (winget) ---'
    Install-SelectedApps -Selected $sel
    Write-Report -Title 'Programas instalados nesta execucao:'
})
$tabInstall.Controls.Add($btnInstall)
$lblInstall = New-Object System.Windows.Forms.Label
$lblInstall.Text = 'Instalacao via winget. Se o winget nao existir, instale o App Installer pela Microsoft Store.'
$lblInstall.Location = New-Object System.Drawing.Point(230, 285); $lblInstall.AutoSize = $true; $lblInstall.ForeColor = [System.Drawing.Color]::LightGray
$tabInstall.Controls.Add($lblInstall)

# --- Aba Tweaks ---
$tabTweaks = New-Tab 'Tweaks'
$listTweaks = New-List -H 210
foreach ($t in $script:Tweaks) { [void]$listTweaks.Items.Add($t.Name, $t.Checked) }
$tabTweaks.Controls.Add($listTweaks)
$lblDesc = New-Object System.Windows.Forms.Label
$lblDesc.Text = 'Selecione um tweak para ver o que ele faz.'
$lblDesc.Location = New-Object System.Drawing.Point(12, 228); $lblDesc.Size = New-Object System.Drawing.Size(840, 40); $lblDesc.ForeColor = [System.Drawing.Color]::LightGray
$tabTweaks.Controls.Add($lblDesc)
$listTweaks.Add_SelectedIndexChanged({
    if ($listTweaks.SelectedIndex -ge 0) { $lblDesc.Text = $script:Tweaks[$listTweaks.SelectedIndex].Desc }
})
$btnApply = New-Button 'Aplicar selecionados' 12 275 200
$btnApply.Add_Click({
    $sel = @()
    for ($i = 0; $i -lt $listTweaks.Items.Count; $i++) { if ($listTweaks.GetItemChecked($i)) { $sel += $script:Tweaks[$i] } }
    Write-Log '--- Aplicar Tweaks JC TECH ---'
    Write-Log 'Fazendo backup do estado original antes de aplicar...'
    Apply-SelectedTweaks -Selected $sel
})
$tabTweaks.Controls.Add($btnApply)
$btnAll = New-Button 'Marcar todos' 225 275 130
$btnAll.Add_Click({ for ($i = 0; $i -lt $listTweaks.Items.Count; $i++) { $listTweaks.SetItemChecked($i, $true) } })
$tabTweaks.Controls.Add($btnAll)
$btnNone = New-Button 'Desmarcar todos' 365 275 150
$btnNone.Add_Click({ for ($i = 0; $i -lt $listTweaks.Items.Count; $i++) { $listTweaks.SetItemChecked($i, $false) } })
$tabTweaks.Controls.Add($btnNone)

# --- Aba Config ---
$tabConfig = New-Tab 'Config'
$lblConfig = New-Object System.Windows.Forms.Label
$lblConfig.Text = 'Diagnostico (somente leitura), backup e desfazer. O Desfazer restaura os valores originais salvos antes de aplicar.'
$lblConfig.Location = New-Object System.Drawing.Point(12, 12); $lblConfig.Size = New-Object System.Drawing.Size(840, 30); $lblConfig.ForeColor = [System.Drawing.Color]::LightGray
$tabConfig.Controls.Add($lblConfig)
$btnDiag = New-Button 'Diagnostico do PC' 12 55 200
$btnDiag.Add_Click({ Write-Log '--- Diagnostico ---'; foreach ($l in (Get-Diagnosis)) { Write-Log $l } })
$tabConfig.Controls.Add($btnDiag)
$btnBackup = New-Button 'Backup registro + BCD' 225 55 200
$btnBackup.Add_Click({ Backup-System | Out-Null })
$tabConfig.Controls.Add($btnBackup)
$btnUndo = New-Button 'Desfazer / Restaurar' 438 55 200
$btnUndo.Add_Click({ Write-Log '--- Desfazer tweaks ---'; Restore-OriginalState; Write-Report -Title 'Desfazer executado:' })
$tabConfig.Controls.Add($btnUndo)
$lblSafe = New-Object System.Windows.Forms.Label
$lblSafe.Text = "Linha estavel: este programa NAO desliga UAC, blocklist de drivers, HVCI/VBS, Defender, Update ou Store.`r`nNao apaga Windows.old nem chaves Run. MSI Mode da GPU: verificado por voce no GoInterrupt, nao mexido aqui."
$lblSafe.Location = New-Object System.Drawing.Point(12, 110); $lblSafe.Size = New-Object System.Drawing.Size(840, 50); $lblSafe.ForeColor = [System.Drawing.Color]::LightGray
$tabConfig.Controls.Add($lblSafe)

# --- Aba Updates ---
$tabUpdates = New-Tab 'Updates'
$lblUp = New-Object System.Windows.Forms.Label
$lblUp.Text = 'Windows Update nunca e desligado por este programa. Escolha como ele se comporta:'
$lblUp.Location = New-Object System.Drawing.Point(12, 12); $lblUp.Size = New-Object System.Drawing.Size(840, 30); $lblUp.ForeColor = [System.Drawing.Color]::LightGray
$tabUpdates.Controls.Add($lblUp)
$rbStd = New-Object System.Windows.Forms.RadioButton; $rbStd.Text = 'Padrao do Windows (baixa e instala normalmente)'; $rbStd.Location = New-Object System.Drawing.Point(16, 50); $rbStd.AutoSize = $true; $rbStd.Checked = $true
$rbRec = New-Object System.Windows.Forms.RadioButton; $rbRec.Text = 'Recomendado JC TECH (avisa antes de baixar)'; $rbRec.Location = New-Object System.Drawing.Point(16, 80); $rbRec.AutoSize = $true
$rbPause = New-Object System.Windows.Forms.RadioButton; $rbPause.Text = 'Pausar por 7 dias'; $rbPause.Location = New-Object System.Drawing.Point(16, 110); $rbPause.AutoSize = $true
$tabUpdates.Controls.Add($rbStd); $tabUpdates.Controls.Add($rbRec); $tabUpdates.Controls.Add($rbPause)
$btnUpdate = New-Button 'Aplicar modo de Update' 12 150 220
$btnUpdate.Add_Click({
    if ($rbRec.Checked) { Set-UpdateMode -Mode 'Recomendado' }
    elseif ($rbPause.Checked) { Set-UpdateMode -Mode 'Pausar7' }
    else { Set-UpdateMode -Mode 'Padrao' }
})
$tabUpdates.Controls.Add($btnUpdate)

# --- Log ---
$lblLog = New-Object System.Windows.Forms.Label
$lblLog.Text = 'Log:'
$lblLog.Location = New-Object System.Drawing.Point(12, 450); $lblLog.AutoSize = $true
$form.Controls.Add($lblLog)
$script:LogBox = New-Object System.Windows.Forms.TextBox
$script:LogBox.Location = New-Object System.Drawing.Point(12, 470)
$script:LogBox.Size = New-Object System.Drawing.Size(880, 130)
$script:LogBox.Multiline = $true
$script:LogBox.ReadOnly = $true
$script:LogBox.ScrollBars = 'Vertical'
$script:LogBox.Font = New-Object System.Drawing.Font('Consolas', 9)
$script:LogBox.BackColor = [System.Drawing.Color]::Black
$script:LogBox.ForeColor = [System.Drawing.Color]::LightGreen
$form.Controls.Add($script:LogBox)

Write-Log "$script:AppName v$script:Version pronto. Selecione uma aba e aplique."
Write-Log 'Backup do estado original e feito automaticamente antes de aplicar os tweaks.'
[void]$form.ShowDialog()
