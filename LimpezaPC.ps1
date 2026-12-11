#requires -version 5.1
<#
    Limpeza do PC
    Analisa o computador e mostra o que pode ser limpo, em 4 categorias:
      VERDE    - seguro, pode apagar
      AMARELO  - pode apagar, depende do uso
      AZUL     - avaliar antes (cache do Google Drive)
      VERMELHO - não mexer (somente informação)

    Regra fixa: NADA relacionado à Autodesk é apagado.

    Uso:  .\LimpezaPC.ps1            abre a janela
          .\LimpezaPC.ps1 -Teste     só analisa e mostra o resultado no console
#>
param(
    [switch]$Teste,
    [string]$Captura,
    [switch]$Agendado      # passado pelo Agendador de Tarefas na abertura automática
)

$ErrorActionPreference = 'SilentlyContinue'
$script:SelfPath = $PSCommandPath

# Padrão de proteção: qualquer arquivo/pasta cujo nome bata com isto nunca é apagado.
$ProtectPattern = '(?i)autodesk|\badsk|autocad|\brevit|3ds ?max|\bmaya|navisworks|civil ?3d|\badlm|flexnet|\bodis|fusion ?360'

# =====================================================================
#  Motor de arquivos (C#): medir e apagar sem seguir atalhos/junções
# =====================================================================
if (-not ('Faxina' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.IO;
using System.Collections.Generic;
using System.Text.RegularExpressions;

public static class Faxina
{
    static bool IsReparse(string p)
    {
        try { return (File.GetAttributes(p) & FileAttributes.ReparsePoint) != 0; }
        catch { return true; }
    }

    public static long FileSize(string path)
    {
        try
        {
            string dir = Path.GetDirectoryName(path);
            string name = Path.GetFileName(path);
            if (string.IsNullOrEmpty(dir) || string.IsNullOrEmpty(name)) return -1;
            FileInfo[] fs = new DirectoryInfo(dir).GetFiles(name);
            if (fs.Length > 0) return fs[0].Length;
        }
        catch { }
        return -1;
    }

    public static long TreeSize(string root)
    {
        long total = 0;
        Stack<string> stack = new Stack<string>();
        stack.Push(root);
        while (stack.Count > 0)
        {
            string d = stack.Pop();
            try { foreach (FileInfo f in new DirectoryInfo(d).GetFiles()) total += f.Length; } catch { }
            try { foreach (string s in Directory.GetDirectories(d)) if (!IsReparse(s)) stack.Push(s); } catch { }
        }
        return total;
    }

    static bool TreeHasMatch(string root, Regex rx)
    {
        Stack<string> stack = new Stack<string>();
        stack.Push(root);
        while (stack.Count > 0)
        {
            string d = stack.Pop();
            try { foreach (string e in Directory.GetFileSystemEntries(d)) if (rx.IsMatch(Path.GetFileName(e))) return true; } catch { }
            try { foreach (string s in Directory.GetDirectories(d)) if (!IsReparse(s)) stack.Push(s); } catch { }
        }
        return false;
    }

    static bool IsExcluded(string entry, bool isDir, Regex rx, bool deep, string[] skip)
    {
        string name = Path.GetFileName(entry);
        if (skip != null)
            foreach (string s in skip)
                if (string.Equals(s, name, StringComparison.OrdinalIgnoreCase)) return true;
        if (rx == null) return false;
        if (rx.IsMatch(name)) return true;
        if (deep && isDir && TreeHasMatch(entry, rx)) return true;
        return false;
    }

    static bool TryDeleteFile(string f)
    {
        try
        {
            FileAttributes a = File.GetAttributes(f);
            if ((a & (FileAttributes.ReadOnly | FileAttributes.Hidden | FileAttributes.System)) != 0)
                File.SetAttributes(f, FileAttributes.Normal);
            File.Delete(f);
            return true;
        }
        catch { return false; }
    }

    // Apaga uma pasta inteira (melhor esforço). Retorna { bytes liberados, falhas }
    static long[] DeleteTree(string root)
    {
        long freed = 0, failed = 0;
        FileInfo[] files = new FileInfo[0];
        try { files = new DirectoryInfo(root).GetFiles(); } catch { failed++; }
        foreach (FileInfo f in files)
        {
            if (TryDeleteFile(f.FullName)) freed += f.Length; else failed++;
        }
        string[] dirs = new string[0];
        try { dirs = Directory.GetDirectories(root); } catch { }
        foreach (string d in dirs)
        {
            // Junção/atalho de pasta: remove só o link, nunca o destino
            if (IsReparse(d)) { try { Directory.Delete(d, false); } catch { failed++; } continue; }
            long[] r = DeleteTree(d);
            freed += r[0]; failed += r[1];
        }
        try { Directory.Delete(root, false); } catch { }
        return new long[] { freed, failed };
    }

    // Mede (apagar=false) ou apaga (apagar=true) o CONTEÚDO de root.
    // Retorna { bytes limpáveis/liberados, bytes protegidos, falhas }
    public static long[] Process(string root, string pattern, bool recursive, string protect, bool deep, string[] skip, bool apagar)
    {
        long done = 0, prot = 0, failed = 0;
        if (!Directory.Exists(root)) return new long[] { 0, 0, 0 };
        Regex rx = string.IsNullOrEmpty(protect) ? null : new Regex(protect, RegexOptions.IgnoreCase);

        FileInfo[] files = new FileInfo[0];
        try { files = new DirectoryInfo(root).GetFiles(string.IsNullOrEmpty(pattern) ? "*" : pattern); } catch { }
        foreach (FileInfo f in files)
        {
            if (IsExcluded(f.FullName, false, rx, false, skip)) { prot += f.Length; continue; }
            if (!apagar) { done += f.Length; continue; }
            if (TryDeleteFile(f.FullName)) done += f.Length; else failed++;
        }

        if (recursive)
        {
            string[] dirs = new string[0];
            try { dirs = Directory.GetDirectories(root); } catch { }
            foreach (string d in dirs)
            {
                if (IsReparse(d))
                {
                    if (apagar && !IsExcluded(d, false, rx, false, skip)) { try { Directory.Delete(d, false); } catch { failed++; } }
                    continue;
                }
                if (IsExcluded(d, true, rx, deep, skip)) { if (!apagar) prot += TreeSize(d); continue; }
                if (!apagar) { done += TreeSize(d); continue; }
                long[] r = DeleteTree(d);
                done += r[0]; failed += r[1];
            }
        }
        return new long[] { done, prot, failed };
    }
}
'@
}

# =====================================================================
#  Lista de itens
# =====================================================================
$L = $env:LOCALAPPDATA; $R = $env:APPDATA; $U = $env:USERPROFILE; $W = $env:windir
$PD = $env:ProgramData; $PF = $env:ProgramFiles; $PF86 = ${env:ProgramFiles(x86)}; $SD = $env:SystemDrive

function New-CleanItem {
    param(
        [string]$Id, [string]$Cat, [string]$Name, [string]$Short, [string]$Desc,
        [string]$Kind = 'folder', [string[]]$Paths = @(), [string]$Pattern = $null,
        [string[]]$Skip = $null, [bool]$Admin = $false, [bool]$Measure = $true
    )
    @{
        Id = $Id; Cat = $Cat; Name = $Name; Short = $Short; Desc = $Desc; Kind = $Kind
        Paths = $Paths; Pattern = $Pattern; Skip = $Skip; Admin = $Admin; Measure = $Measure
        Bytes = [long]0; Protected = [long]0; Found = $false; Available = $true
        Note = ''; SizeText = $null; Resolved = @()
    }
}

function Get-BrowserCaches([string]$userData) {
    @("$userData\*\Cache", "$userData\*\Code Cache", "$userData\*\GPUCache")
}

# Pastas de staging do Epic Games (instalação padrão + jogos instalados em outros lugares)
$epicPaths = @("$PF\Epic Games\*\.egstore\bps")
Get-ChildItem "$PD\Epic\EpicGamesLauncher\Data\Manifests" -Filter *.item -ErrorAction SilentlyContinue | ForEach-Object {
    try {
        $j = Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
        if ($j.InstallLocation) { $epicPaths += (Join-Path $j.InstallLocation '.egstore\bps') }
    } catch { }
}

$Items = @(
    # ------------------------------ VERDE ------------------------------
    (New-CleanItem -Id 'temp' -Cat 'verde' -Name 'Arquivos temporários do usuário' -Kind 'temp' `
        -Short 'Restos de instaladores e programas' `
        -Desc 'Pasta Temp do seu usuário. Itens da Autodesk (Maya, ODIS, AdskIdentityManager...) e a pasta do Claude são preservados automaticamente. Arquivos em uso são pulados.' `
        -Paths @($env:TEMP) -Skip @('claude'))
    (New-CleanItem -Id 'wintemp' -Cat 'verde' -Name 'Temporários do Windows' -Kind 'temp' -Admin $true `
        -Short 'Pasta Temp do sistema' -Desc 'C:\Windows\Temp. Itens da Autodesk são preservados.' -Paths @("$W\Temp"))
    (New-CleanItem -Id 'nvidia' -Cat 'verde' -Name 'Cache de shaders da NVIDIA' `
        -Short 'O driver recria; jogos podem engasgar na 1ª abertura' `
        -Desc 'Shaders compilados pelo driver da placa de vídeo. São recriados automaticamente conforme você joga.' `
        -Paths @("$L\NVIDIA\DXCache", "$L\NVIDIA\GLCache", "$L\NVIDIA\OptixCache"))
    (New-CleanItem -Id 'amd' -Cat 'verde' -Name 'Cache de shaders da AMD' `
        -Short 'O driver recria' -Desc 'Shaders compilados pelo driver AMD. São recriados automaticamente.' `
        -Paths @("$L\AMD\DxCache", "$L\AMD\DxcCache", "$L\AMD\GLCache", "$L\AMD\VkCache"))
    (New-CleanItem -Id 'd3d' -Cat 'verde' -Name 'Cache de shaders do DirectX' `
        -Short 'O Windows recria' -Desc 'Cache de shaders do DirectX (D3DSCache).' -Paths @("$L\D3DSCache"))
    (New-CleanItem -Id 'adobe' -Cat 'verde' -Name 'Atualizações antigas do Adobe' `
        -Short 'Pacotes .msp já instalados' `
        -Desc 'Pacotes de atualização do Acrobat/Reader baixados pelo atualizador da Adobe (C:\ProgramData\Adobe\ARM). Já foram instalados.' `
        -Paths @("$PD\Adobe\ARM"))
    (New-CleanItem -Id 'thumbs' -Cat 'verde' -Name 'Cache de miniaturas' -Kind 'files' -Pattern 'thumbcache_*.db' `
        -Short 'O Windows recria' -Desc 'Miniaturas de fotos e vídeos do Explorador de Arquivos. Arquivos em uso pelo Explorer são pulados.' `
        -Paths @("$L\Microsoft\Windows\Explorer"))
    (New-CleanItem -Id 'chrome' -Cat 'verde' -Name 'Cache do Google Chrome' `
        -Short 'Não afeta senhas, histórico nem favoritos' `
        -Desc 'Cache de páginas e scripts de todos os perfis do Chrome. Feche o Chrome antes para limpar tudo.' `
        -Paths (Get-BrowserCaches "$L\Google\Chrome\User Data"))
    (New-CleanItem -Id 'edge' -Cat 'verde' -Name 'Cache do Microsoft Edge' `
        -Short 'Não afeta senhas, histórico nem favoritos' `
        -Desc 'Cache de páginas e scripts de todos os perfis do Edge.' `
        -Paths (Get-BrowserCaches "$L\Microsoft\Edge\User Data"))
    (New-CleanItem -Id 'browsers' -Cat 'verde' -Name 'Cache de outros navegadores' `
        -Short 'Brave, Opera, Firefox' -Desc 'Cache do Brave, Opera e Firefox (se instalados).' `
        -Paths ((Get-BrowserCaches "$L\BraveSoftware\Brave-Browser\User Data") + @("$L\Opera Software\Opera Stable\Cache", "$L\Opera Software\Opera GX Stable\Cache", "$L\Mozilla\Firefox\Profiles\*\cache2")))
    (New-CleanItem -Id 'vscode' -Cat 'verde' -Name 'Cache do VS Code' `
        -Short 'Recriado ao abrir' -Desc 'Cache, dados compilados e instaladores de extensões já instaladas do VS Code.' `
        -Paths @("$R\Code\Cache", "$R\Code\CachedData", "$R\Code\CachedExtensionVSIXs", "$R\Code\GPUCache", "$R\Code\Code Cache"))
    (New-CleanItem -Id 'discord' -Cat 'verde' -Name 'Cache do Discord' `
        -Short 'Recriado ao abrir' -Desc 'Imagens e scripts em cache do Discord.' `
        -Paths @("$R\discord\Cache", "$R\discord\Code Cache", "$R\discord\GPUCache"))
    (New-CleanItem -Id 'steam' -Cat 'verde' -Name 'Cache da loja Steam' `
        -Short 'Páginas da loja; não afeta jogos' -Desc 'Cache do navegador interno da Steam (htmlcache). Não mexe nos jogos.' `
        -Paths @("$L\Steam\htmlcache"))
    (New-CleanItem -Id 'dumps' -Cat 'verde' -Name 'Relatórios de erro e crash dumps' `
        -Short 'Registros de travamentos antigos' -Desc 'Arquivos gerados quando programas travam (CrashDumps e relatórios do Windows).' `
        -Paths @("$L\CrashDumps", "$L\Microsoft\Windows\WER\ReportArchive", "$L\Microsoft\Windows\WER\ReportQueue"))
    (New-CleanItem -Id 'wersys' -Cat 'verde' -Name 'Relatórios de erro do sistema' -Admin $true `
        -Short 'Registros de travamentos do Windows' -Desc 'Relatórios de erro gerais do Windows (ProgramData\Microsoft\Windows\WER).' `
        -Paths @("$PD\Microsoft\Windows\WER\ReportArchive", "$PD\Microsoft\Windows\WER\ReportQueue"))
    (New-CleanItem -Id 'wu' -Cat 'verde' -Name 'Cache do Windows Update' -Admin $true `
        -Short 'Atualizações já baixadas' -Desc 'Arquivos de atualização já baixados (SoftwareDistribution\Download). O Windows baixa de novo se precisar.' `
        -Paths @("$W\SoftwareDistribution\Download"))
    (New-CleanItem -Id 'delivery' -Cat 'verde' -Name 'Otimização de Entrega' -Admin $true `
        -Short 'Cache de atualizações compartilhadas' -Desc 'Cache do serviço de Otimização de Entrega do Windows.' `
        -Paths @("$W\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"))
    (New-CleanItem -Id 'recycle' -Cat 'verde' -Name 'Lixeira' -Kind 'recycle' `
        -Short 'Esvaziar a Lixeira' -Desc 'Esvazia a Lixeira. O que estiver lá será apagado definitivamente.')

    # ------------------------------ AMARELO ----------------------------
    (New-CleanItem -Id 'npm' -Cat 'amarelo' -Name 'Cache do npm' `
        -Short 'Pacotes baixam de novo quando precisar' -Desc 'Cache de pacotes do Node.js (npm). Será baixado novamente no próximo npm install.' `
        -Paths @("$L\npm-cache"))
    (New-CleanItem -Id 'yarn' -Cat 'amarelo' -Name 'Cache do Yarn' `
        -Short 'Pacotes baixam de novo quando precisar' -Desc 'Cache de pacotes do Yarn.' -Paths @("$L\Yarn\Cache"))
    (New-CleanItem -Id 'pip' -Cat 'amarelo' -Name 'Cache do pip (Python)' `
        -Short 'Pacotes baixam de novo quando precisar' -Desc 'Cache de pacotes do Python (pip).' -Paths @("$L\pip\Cache"))
    (New-CleanItem -Id 'gradle' -Cat 'amarelo' -Name 'Cache do Gradle' `
        -Short 'Próximo build Android/Java fica mais lento' -Desc 'Dependências e builds em cache do Gradle. O próximo build baixa tudo de novo.' `
        -Paths @("$U\.gradle\caches"))
    (New-CleanItem -Id 'nuget' -Cat 'amarelo' -Name 'Cache do NuGet (.NET)' `
        -Short 'Pacotes baixam de novo quando precisar' -Desc 'Pacotes .NET em cache do NuGet.' -Paths @("$U\.nuget\packages"))
    (New-CleanItem -Id 'playwright' -Cat 'amarelo' -Name 'Navegadores do Playwright' `
        -Short 'Reinstale com "npx playwright install"' -Desc 'Navegadores baixados pelo Playwright para testes automatizados.' `
        -Paths @("$L\ms-playwright"))
    (New-CleanItem -Id 'epic' -Cat 'amarelo' -Name 'Downloads pendentes do Epic Games' `
        -Short 'Atualização pausada recomeça do zero' `
        -Desc 'Arquivos temporários de downloads/atualizações interrompidos do Epic Games (.egstore\bps). Depois de apagar, use "Verificar" no launcher se o jogo pedir.' `
        -Paths $epicPaths)
    (New-CleanItem -Id 'avd' -Cat 'amarelo' -Name 'Emuladores Android (AVD)' `
        -Short 'Só se não usa mais o emulador' -Desc 'Máquinas virtuais do emulador Android. Precisam ser recriadas no Android Studio.' `
        -Paths @("$U\.android\avd"))
    (New-CleanItem -Id 'androidsdk' -Cat 'amarelo' -Name 'Android SDK' `
        -Short 'Só se não desenvolve mais para Android' -Desc 'Kit de desenvolvimento Android. O Android Studio baixa de novo se precisar.' `
        -Paths @("$SD\Android", "$L\Android\Sdk"))
    (New-CleanItem -Id 'docker' -Cat 'amarelo' -Name 'Docker (imagens e containers parados)' -Kind 'docker' `
        -Short 'docker system prune' `
        -Desc 'Remove containers parados, imagens sem uso e cache de build (volumes são mantidos). O arquivo do disco virtual pode só encolher depois que o Docker compactar.' `
        -Paths @("$L\Docker\wsl\disk\docker_data.vhdx", "$L\Docker\wsl\data\ext4.vhdx"))

    # ------------------------------ AZUL -------------------------------
    (New-CleanItem -Id 'gdrive' -Cat 'azul' -Name 'Cache do Google Drive' -Kind 'drive' `
        -Short 'Avaliar antes: feche o Drive e confira a sincronização' `
        -Desc 'Cópias locais de arquivos que já estão na nuvem e foram abertos recentemente. Seguro SOMENTE se não houver uploads pendentes. O Drive precisa estar fechado (ícone > Sair). Os arquivos continuam na nuvem e são baixados de novo quando abertos.' `
        -Paths @("$L\Google\DriveFS\*\content_cache"))

    # ------------------------------ VERMELHO ---------------------------
    (New-CleanItem -Id 'autodesk' -Cat 'vermelho' -Name 'Programas Autodesk (PROTEGIDOS)' -Kind 'info' `
        -Short 'Nunca são apagados por este app' -Desc 'Pastas da Autodesk e do licenciamento FLEXnet. Este app nunca apaga nada que tenha relação com a Autodesk.' `
        -Paths @("$SD\Autodesk", "$PF\Autodesk", "$PF86\Autodesk", "$PD\Autodesk", "$PD\FLEXnet", "$L\Autodesk", "$R\Autodesk"))
    (New-CleanItem -Id 'installer' -Cat 'vermelho' -Name 'Windows Installer' -Kind 'info' `
        -Short 'Apagar quebra desinstalações e atualizações' -Desc 'C:\Windows\Installer guarda os instaladores usados para atualizar e desinstalar programas. Nunca apague manualmente.' `
        -Paths @("$W\Installer"))
    (New-CleanItem -Id 'sysfiles' -Cat 'vermelho' -Name 'Memória virtual e hibernação' -Kind 'info' `
        -Short 'Arquivos do sistema (pagefile/hiberfil)' `
        -Desc 'pagefile.sys e swapfile.sys são a memória virtual do Windows. hiberfil.sys é da hibernação/início rápido; só some com "powercfg /h off" (como admin), o que desativa o início rápido.' `
        -Paths @("$SD\pagefile.sys", "$SD\hiberfil.sys", "$SD\swapfile.sys"))
    (New-CleanItem -Id 'winsxs' -Cat 'vermelho' -Name 'Componentes do Windows (WinSxS)' -Kind 'info' -Measure $false `
        -Short 'Nunca apague manualmente' `
        -Desc 'Componentes do sistema. Para reduzir com segurança use, como admin: Dism /Online /Cleanup-Image /StartComponentCleanup' `
        -Paths @("$W\WinSxS"))
)

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

$sync = [hashtable]::Synchronized(@{
    Items     = $Items
    Protect   = $ProtectPattern
    IsAdmin   = $isAdmin
    SysDrive  = $SD.TrimEnd(':')
    Selected  = @()
    Log       = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
    Status    = ''
    Progress  = 0
    Done      = $false
    Freed     = [long]0
})

# =====================================================================
#  Motor de análise/limpeza (roda em segundo plano)
# =====================================================================
$Engine = {
    $ErrorActionPreference = 'SilentlyContinue'

    function Format-Size([double]$b) {
        if ($b -ge 1GB) { return ('{0:N1} GB' -f ($b / 1GB)) }
        if ($b -ge 1MB) { return ('{0:N0} MB' -f ($b / 1MB)) }
        if ($b -gt 0)   { return ('{0:N0} KB' -f ($b / 1KB)) }
        return '0'
    }

    function Add-Log([string]$m) { [void]$sync.Log.Add($m) }

    function ConvertFrom-DockerSize([string]$s) {
        if ($s -match '([\d\.]+)\s*([kKMGT]?B)') {
            $n = [double]::Parse($matches[1], [Globalization.CultureInfo]::InvariantCulture)
            $mult = @{ 'B' = 1; 'KB' = 1e3; 'MB' = 1e6; 'GB' = 1e9; 'TB' = 1e12 }[$matches[2]]
            return [long]($n * $mult)
        }
        return [long]0
    }

    function Get-Paths($it) {
        $seen = @{}
        $out = New-Object System.Collections.ArrayList
        foreach ($p in $it.Paths) {
            if ([string]::IsNullOrWhiteSpace($p)) { continue }
            $found = @()
            if ($p -match '[\*\?]') {
                $found = @(Get-Item -Path $p -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
            } elseif ((Test-Path -LiteralPath $p) -or ([Faxina]::FileSize($p) -ge 0)) {
                $found = @($p)
            }
            foreach ($f in $found) {
                if (-not $seen.ContainsKey($f)) { $seen[$f] = 1; [void]$out.Add($f) }
            }
        }
        return ,$out.ToArray()
    }

    function Test-SafePath([string]$p) {
        if ([string]::IsNullOrWhiteSpace($p)) { return $false }
        $full = [IO.Path]::GetFullPath($p).TrimEnd('\')
        if ($full.Length -lt 10) { return $false }
        $blocked = @($env:SystemDrive, $env:windir, "$env:windir\System32", $env:USERPROFILE, $env:ProgramFiles,
                     ${env:ProgramFiles(x86)}, $env:ProgramData, $env:LOCALAPPDATA, $env:APPDATA) |
                   Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') }
        if ($blocked -contains $full) { return $false }
        if ($full -match $sync.Protect) { return $false }
        return $true
    }

    function Scan-Paths($it) {
        $paths = Get-Paths $it
        $it.Resolved = $paths
        if ($paths.Count -eq 0) { return }
        $it.Found = $true
        foreach ($p in $paths) {
            if ($it.Kind -eq 'info') {
                $fs = [Faxina]::FileSize($p)
                if ($fs -ge 0) { $it.Bytes += $fs }
                elseif ($it.Measure) { $it.Bytes += [Faxina]::TreeSize($p) }
                continue
            }
            $r = [Faxina]::Process($p, $it.Pattern, ($it.Kind -ne 'files'), $sync.Protect, ($it.Kind -eq 'temp'), $it.Skip, $false)
            $it.Bytes += $r[0]
            $it.Protected += $r[1]
        }
        if (-not $it.Measure) { $it.SizeText = '—' }
        if ($it.Kind -ne 'info' -and $it.Protected -gt 1MB) {
            $it.Note = "$(Format-Size $it.Protected) protegidos (Autodesk e outros) serão mantidos"
        }
        if ($it.Kind -eq 'drive' -and (Get-Process GoogleDriveFS -ErrorAction SilentlyContinue)) {
            $it.Available = $false
            $it.Note = 'Google Drive aberto: confira se está sincronizado, feche-o (ícone > Sair) e clique em Analisar'
        }
    }

    function Scan-Recycle($it) {
        $sh = New-Object -ComObject Shell.Application
        $rb = $sh.Namespace(10)
        $s = [long]0; $c = 0
        foreach ($x in $rb.Items()) { $s += [long]$x.Size; $c++ }
        $it.Bytes = $s
        $it.Found = ($c -gt 0)
        if ($c -eq 1) { $it.Note = '1 item na Lixeira' } elseif ($c -gt 1) { $it.Note = "$c itens na Lixeira" }
    }

    function Scan-Docker($it) {
        if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { return }
        $vhd = Get-Paths $it
        if ($vhd.Count -eq 0) { return }
        $it.Found = $true
        $it.Resolved = $vhd
        $vsize = [long]0
        foreach ($v in $vhd) { $s = [Faxina]::FileSize($v); if ($s -gt 0) { $vsize += $s } }
        if (-not (Get-Process 'com.docker.backend' -ErrorAction SilentlyContinue)) {
            $it.Available = $false
            $it.SizeText = '—'
            $it.Note = "Docker fechado (disco virtual: $(Format-Size $vsize)). Abra o Docker Desktop e clique em Analisar"
            return
        }
        $job = Start-Job { docker system df --format '{{.Reclaimable}}' 2>$null }
        $lines = @()
        if (Wait-Job $job -Timeout 25) { $lines = @(Receive-Job $job) }
        Remove-Job $job -Force
        $sum = [long]0
        foreach ($l in $lines) { $sum += ConvertFrom-DockerSize $l }
        $it.Bytes = $sum
        $it.Note = "Recuperável dentro do Docker (disco virtual: $(Format-Size $vsize))"
    }

    function Invoke-Scan {
        $items = $sync.Items
        $n = $items.Count; $i = 0
        foreach ($it in $items) {
            $i++
            $sync.Status = "Analisando: $($it.Name)..."
            $sync.Progress = [int](100 * ($i - 1) / $n)
            $it.Bytes = [long]0; $it.Protected = [long]0; $it.Found = $false; $it.Available = $true
            $it.Note = ''; $it.SizeText = $null; $it.Resolved = @()
            if ($it.Kind -eq 'recycle') { Scan-Recycle $it }
            elseif ($it.Kind -eq 'docker') { Scan-Docker $it }
            else { Scan-Paths $it }
            if ($it.Admin -and -not $sync.IsAdmin -and $it.Found) {
                $it.Available = $false
                $it.Note = 'Requer administrador (botão "Abrir como administrador")'
            }
        }
        $sync.Progress = 100
        $sync.Status = 'Análise concluída.'
    }

    function Invoke-Clean {
        $sel = @($sync.Items | Where-Object { $sync.Selected -contains $_.Id })
        $freeBefore = (Get-PSDrive -Name $sync.SysDrive).Free
        $n = [Math]::Max(1, $sel.Count); $i = 0; $total = [long]0
        foreach ($it in $sel) {
            $i++
            $sync.Status = "Limpando: $($it.Name)..."
            $sync.Progress = [int](100 * ($i - 1) / $n)
            if ($it.Cat -eq 'vermelho' -or $it.Kind -eq 'info') { Add-Log "⛔ $($it.Name): protegido, ignorado"; continue }

            $freed = [long]0; $fail = [long]0; $skip = $false
            if ($it.Kind -eq 'recycle') {
                Clear-RecycleBin -Force -ErrorAction SilentlyContinue
                $freed = $it.Bytes
            } elseif ($it.Kind -eq 'docker') {
                $out = (& docker system prune -f 2>&1 | Out-String)
                if ($out -match 'Total reclaimed space:\s*(\S+)') { $freed = ConvertFrom-DockerSize $matches[1] }
            } elseif ($it.Kind -eq 'drive' -and (Get-Process GoogleDriveFS -ErrorAction SilentlyContinue)) {
                Add-Log "⚠ $($it.Name): o Google Drive está aberto, item pulado"
                $skip = $true
            } else {
                foreach ($p in (Get-Paths $it)) {
                    if (-not (Test-SafePath $p)) { Add-Log "   pulado (caminho protegido): $p"; continue }
                    $r = [Faxina]::Process($p, $it.Pattern, ($it.Kind -ne 'files'), $sync.Protect, ($it.Kind -eq 'temp'), $it.Skip, $true)
                    $freed += $r[0]; $fail += $r[2]
                }
            }
            if ($skip) { continue }
            $total += $freed
            $msg = "✔ $($it.Name): $(Format-Size $freed) liberados"
            if ($fail -gt 0) { $msg += "  ($fail arquivos em uso ou sem permissão ficaram)" }
            Add-Log $msg
        }
        $freeAfter = (Get-PSDrive -Name $sync.SysDrive).Free
        $sync.Freed = $total
        $sync.Progress = 100
        $sync.Status = 'Limpeza concluída.'
        Add-Log ''
        Add-Log "Total liberado: $(Format-Size $total)   |   Espaço livre agora: $(Format-Size $freeAfter)"
    }
}

# =====================================================================
#  Modo teste (sem janela)
# =====================================================================
if ($Teste) {
    . $Engine
    Invoke-Scan
    $Items | ForEach-Object {
        [pscustomobject]@{
            Cor = $_.Cat; Item = $_.Name; Tamanho = $(if ($_.SizeText) { $_.SizeText } else { Format-Size $_.Bytes })
            Achou = $_.Found; Disponivel = $_.Available; Obs = $_.Note
        }
    } | Format-Table -AutoSize | Out-String -Width 250
    return
}

# =====================================================================
#  Interface
# =====================================================================
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
try {
    Add-Type -Name Dpi -Namespace Win32 -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
    [void][Win32.Dpi]::SetProcessDPIAware()
} catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

. $Engine   # traz Format-Size para a interface

$g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$script:Scale = $g.DpiX / 96.0
$g.Dispose()
function Px([int]$n) { [int]($n * $script:Scale) }

$Hex = { param($h) [System.Drawing.ColorTranslator]::FromHtml($h) }
$RowColor = @{ verde = (& $Hex '#E8F5E9'); amarelo = (& $Hex '#FFF8E1'); azul = (& $Hex '#E3F2FD'); vermelho = (& $Hex '#FFEBEE') }
$TagColor = @{ verde = (& $Hex '#2E7D32'); amarelo = (& $Hex '#F9A825'); azul = (& $Hex '#1565C0'); vermelho = (& $Hex '#C62828') }

$font     = New-Object System.Drawing.Font('Segoe UI', 9.75)
$fontBold = New-Object System.Drawing.Font('Segoe UI', 9.75, [System.Drawing.FontStyle]::Bold)

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Limpeza do PC'
$form.Font = $font
$form.Size = New-Object System.Drawing.Size((Px 1240), (Px 780))
$form.MinimumSize = New-Object System.Drawing.Size((Px 1220), (Px 600))
$form.StartPosition = 'CenterScreen'
$form.BackColor = [System.Drawing.Color]::White
try { $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon("$env:windir\System32\cleanmgr.exe") } catch { }
if ($Captura) { $form.StartPosition = 'Manual'; $form.Location = New-Object System.Drawing.Point(-4000, -4000); $form.ShowInTaskbar = $false }

$layout = New-Object System.Windows.Forms.TableLayoutPanel
$layout.Dock = 'Fill'
$layout.ColumnCount = 1
$layout.Padding = New-Object System.Windows.Forms.Padding((Px 12))
foreach ($st in @('AutoSize', 'AutoSize', 'Percent', 'Absolute', 'AutoSize', 'AutoSize')) {
    $rs = New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::$st)
    if ($st -eq 'Percent') { $rs.Height = 100 }
    if ($st -eq 'Absolute') { $rs.Height = (Px 130) }
    [void]$layout.RowStyles.Add($rs)
}
$form.Controls.Add($layout)

# --- Cabeçalho ---
$header = New-Object System.Windows.Forms.FlowLayoutPanel
$header.FlowDirection = 'TopDown'; $header.AutoSize = $true; $header.Dock = 'Fill'; $header.WrapContents = $false
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = 'Limpeza do PC'
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)
$lblTitle.AutoSize = $true
$lblDisk = New-Object System.Windows.Forms.Label
$lblDisk.AutoSize = $true
$lblDisk.ForeColor = (& $Hex '#444444')
$lblSched = New-Object System.Windows.Forms.Label
$lblSched.AutoSize = $true
$lblSched.ForeColor = (& $Hex '#1565C0')
$lblSched.Margin = New-Object System.Windows.Forms.Padding(0, (Px 2), 0, 0)
$header.Controls.AddRange(@($lblTitle, $lblDisk, $lblSched))
$layout.Controls.Add($header, 0, 0)

function Update-Disk {
    $d = Get-PSDrive -Name $sync.SysDrive
    $tot = $d.Used + $d.Free
    $adm = if ($sync.IsAdmin) { 'Modo administrador' } else { 'Modo normal (alguns itens do sistema precisam de administrador)' }
    $lblDisk.Text = "Disco $($sync.SysDrive):  $(Format-Size $d.Free) livres de $(Format-Size $tot)     •     $adm     •     Autodesk sempre protegida"
}

# --- Legenda ---
$legend = New-Object System.Windows.Forms.FlowLayoutPanel
$legend.AutoSize = $true; $legend.Dock = 'Fill'; $legend.Margin = New-Object System.Windows.Forms.Padding(0, (Px 6), 0, (Px 6))
$CatInfo = [ordered]@{
    verde    = @('VERDE', 'seguro, pode apagar', 'White')
    amarelo  = @('AMARELO', 'pode apagar, depende do uso', 'Black')
    azul     = @('AZUL', 'avaliar antes', 'White')
    vermelho = @('VERMELHO', 'não mexer (só informação)', 'White')
}
# Verde/Amarelo/Azul: caixa que marca/desmarca a lista inteira. Vermelho: só rótulo.
$CatBox = @{}
foreach ($k in $CatInfo.Keys) {
    $info = $CatInfo[$k]
    if ($k -eq 'vermelho') {
        $ctl = New-Object System.Windows.Forms.Label
    } else {
        $ctl = New-Object System.Windows.Forms.CheckBox
        $ctl.Tag = $k
        $ctl.Cursor = [System.Windows.Forms.Cursors]::Hand
        $ctl.add_Click({ param($s, $e) Set-CategoryChecked $s.Tag $s.Checked })
    }
    $ctl.Text = "$($info[0])  $($info[1])"
    $ctl.AutoSize = $true; $ctl.Font = $fontBold
    $ctl.BackColor = $TagColor[$k]; $ctl.ForeColor = [System.Drawing.Color]::FromName($info[2])
    $ctl.Padding = New-Object System.Windows.Forms.Padding((Px 8), (Px 4), (Px 8), (Px 4))
    $ctl.Margin = New-Object System.Windows.Forms.Padding(0, 0, (Px 8), (Px 4))
    $CatBox[$k] = $ctl
    $legend.Controls.Add($ctl)
}
$layout.Controls.Add($legend, 0, 1)

# --- Lista ---
$lv = New-Object System.Windows.Forms.ListView
$lv.View = 'Details'; $lv.CheckBoxes = $true; $lv.FullRowSelect = $true; $lv.Dock = 'Fill'
$lv.ShowGroups = $true; $lv.HeaderStyle = 'Nonclickable'; $lv.HideSelection = $false
[void]$lv.Columns.Add('Item', (Px 330))
[void]$lv.Columns.Add('Tamanho', (Px 95), 'Right')
[void]$lv.Columns.Add('Observação', (Px 600))
$Groups = @{}   # criados em Fill-List, com o total no nome
$layout.Controls.Add($lv, 0, 2)

# --- Detalhes / registro ---
$txt = New-Object System.Windows.Forms.TextBox
$txt.Multiline = $true; $txt.ReadOnly = $true; $txt.ScrollBars = 'Vertical'; $txt.Dock = 'Fill'
$txt.BackColor = (& $Hex '#FAFAFA')
$txt.Text = 'Selecione um item para ver os detalhes.'
$layout.Controls.Add($txt, 0, 3)

# --- Progresso ---
$prog = New-Object System.Windows.Forms.FlowLayoutPanel
$prog.AutoSize = $true; $prog.Dock = 'Fill'; $prog.WrapContents = $false
$pb = New-Object System.Windows.Forms.ProgressBar
$pb.Width = (Px 320); $pb.Height = (Px 18)
$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.AutoSize = $true
$lblStatus.Margin = New-Object System.Windows.Forms.Padding((Px 8), (Px 2), 0, 0)
$prog.Controls.AddRange(@($pb, $lblStatus))
$layout.Controls.Add($prog, 0, 4)

# --- Botões ---
# Barra inferior: botões à esquerda, espaço livre no meio, total + "Limpar" à direita
$bar = New-Object System.Windows.Forms.TableLayoutPanel
$bar.AutoSize = $true; $bar.Dock = 'Fill'; $bar.ColumnCount = 3; $bar.RowCount = 1
[void]$bar.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
[void]$bar.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
[void]$bar.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::AutoSize)))
$barL = New-Object System.Windows.Forms.FlowLayoutPanel
$barL.AutoSize = $true; $barL.WrapContents = $false; $barL.Margin = New-Object System.Windows.Forms.Padding(0)
$barR = New-Object System.Windows.Forms.FlowLayoutPanel
$barR.AutoSize = $true; $barR.WrapContents = $false; $barR.Anchor = 'Top, Right'; $barR.Margin = New-Object System.Windows.Forms.Padding(0)
function New-Btn($text) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.AutoSize = $true
    $b.Padding = New-Object System.Windows.Forms.Padding((Px 4), (Px 3), (Px 4), (Px 3))
    $b
}
$btnScan  = New-Btn 'Analisar novamente'
$btnRec   = New-Btn 'Marcar recomendados'
$btnNone  = New-Btn 'Desmarcar tudo'
$btnAdmin = New-Btn 'Abrir como administrador'
$btnClean = New-Btn 'Limpar selecionados'
$btnClean.Font = $fontBold
$btnClean.BackColor = $TagColor['verde']; $btnClean.ForeColor = [System.Drawing.Color]::White
$btnClean.FlatStyle = 'Flat'
$lblSel = New-Object System.Windows.Forms.Label
$lblSel.AutoSize = $true; $lblSel.Font = $fontBold
$lblSel.Margin = New-Object System.Windows.Forms.Padding((Px 16), (Px 8), (Px 8), 0)
$btnSched = New-Btn 'Abertura automática...'
$barL.Controls.AddRange(@($btnScan, $btnRec, $btnNone, $btnSched))
if (-not $isAdmin) { $barL.Controls.Add($btnAdmin) }
$barR.Controls.AddRange(@($lblSel, $btnClean))
$bar.Controls.Add($barL, 0, 0)
$bar.Controls.Add($barR, 2, 0)
$layout.Controls.Add($bar, 0, 5)

# =====================================================================
#  Lógica da interface
# =====================================================================
$script:Filling = $false
$script:LogIdx = 0
$script:Busy = $false

function Get-SizeText($it) { if ($it.SizeText) { $it.SizeText } else { Format-Size $it.Bytes } }

function Update-Total {
    $sum = [long]0; $n = 0
    $selCat = @{ verde = [long]0; amarelo = [long]0; azul = [long]0 }
    $avail  = @{ verde = 0; amarelo = 0; azul = 0 }
    $chk    = @{ verde = 0; amarelo = 0; azul = 0 }
    foreach ($li in $lv.Items) {
        $it = $li.Tag
        if ($it.Cat -eq 'vermelho') { continue }
        if ($it.Available) { $avail[$it.Cat]++ }
        if ($li.Checked) { $sum += $it.Bytes; $n++; $selCat[$it.Cat] += $it.Bytes; $chk[$it.Cat]++ }
    }
    $lblSel.Text = "Selecionado: $n itens  •  $(Format-Size $sum)"
    foreach ($k in @('verde', 'amarelo', 'azul')) {
        $cb = $CatBox[$k]; $info = $CatInfo[$k]
        $cb.Enabled = -not $script:Busy
        $cb.Checked = ($avail[$k] -gt 0) -and ($chk[$k] -eq $avail[$k])
        $extra = if ($chk[$k] -gt 0) { "  •  $(Format-Size $selCat[$k]) marcados" } else { '' }
        $cb.Text = "$($info[0])  $($info[1])$extra"
    }
}

# Marca/desmarca todos os itens de uma cor (itens bloqueados ficam de fora)
function Set-CategoryChecked([string]$cat, [bool]$on) {
    $mine = @($lv.Items | Where-Object { $_.Tag.Cat -eq $cat })
    if ($on -and -not ($mine | Where-Object { $_.Tag.Available })) {
        $CatBox[$cat].Checked = $false
        $why = if ($mine.Count -eq 0) { 'Não há itens nesta lista.' }
               else { ($mine | ForEach-Object { "• $($_.Tag.Name): $($_.Tag.Note)" }) -join "`n" }
        [void][System.Windows.Forms.MessageBox]::Show("Nenhum item desta lista pode ser marcado agora.`n`n$why", $CatInfo[$cat][0], 'OK', 'Information')
        return
    }
    foreach ($li in $lv.Items) {
        $it = $li.Tag
        if ($it.Cat -ne $cat) { continue }
        if ($on) { if ($it.Available -and -not $li.Checked) { $li.Checked = $true } }
        else { $li.Checked = $false }
    }
    Update-Total
}

function Test-Show($it) {
    if ($it.Cat -eq 'vermelho' -or $it.Kind -eq 'docker') { return [bool]$it.Found }
    return ($it.Found -and ($it.Bytes -ge 1MB))
}

function Fill-List {
    $script:Filling = $true
    $lv.BeginUpdate()
    $lv.Items.Clear()

    # Grupos com quantidade e tamanho total no nome
    $tot = @{}; $cnt = @{}
    foreach ($k in $CatInfo.Keys) { $tot[$k] = [long]0; $cnt[$k] = 0 }
    foreach ($it in $sync.Items) { if (Test-Show $it) { $tot[$it.Cat] += $it.Bytes; $cnt[$it.Cat]++ } }
    $lv.Groups.Clear(); $Groups.Clear()
    foreach ($k in $CatInfo.Keys) {
        $word = if ($cnt[$k] -eq 1) { 'item' } else { 'itens' }
        $hdr = "$($CatInfo[$k][0])  —  $($CatInfo[$k][1])     •     $($cnt[$k]) $word     •     Total: $(Format-Size $tot[$k])"
        if ($k -eq 'vermelho') { $hdr += '     (não podem ser marcados)' }
        $grp = New-Object System.Windows.Forms.ListViewGroup($hdr)
        $Groups[$k] = $grp
        [void]$lv.Groups.Add($grp)
    }
    $CatBox['vermelho'].Text = "$($CatInfo['vermelho'][0])  $($CatInfo['vermelho'][1])  •  $(Format-Size $tot['vermelho'])"

    foreach ($it in $sync.Items) {
        if (-not (Test-Show $it)) { continue }

        $note = if ($it.Note) { $it.Note } else { $it.Short }
        $li = New-Object System.Windows.Forms.ListViewItem($it.Name)
        [void]$li.SubItems.Add((Get-SizeText $it))
        [void]$li.SubItems.Add($note)
        $li.Group = $Groups[$it.Cat]
        $li.Tag = $it
        $li.BackColor = $RowColor[$it.Cat]
        $locked = ($it.Cat -eq 'vermelho') -or (-not $it.Available)
        if ($locked) { $li.ForeColor = [System.Drawing.Color]::DimGray }
        $li.Checked = (-not $locked) -and ($it.Cat -eq 'verde')
        [void]$lv.Items.Add($li)
    }
    $lv.EndUpdate()
    $script:Filling = $false
    Update-Total
}

function Set-Busy([bool]$b) {
    $script:Busy = $b
    foreach ($c in @($btnScan, $btnRec, $btnNone, $btnAdmin, $btnClean, $CatBox['verde'], $CatBox['amarelo'], $CatBox['azul'])) { $c.Enabled = -not $b }
    $lv.Enabled = -not $b
    $form.UseWaitCursor = $b
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 200
$timer.add_Tick({
    $pb.Value = [Math]::Max(0, [Math]::Min(100, [int]$sync.Progress))
    $lblStatus.Text = $sync.Status
    while ($script:LogIdx -lt $sync.Log.Count) {
        $txt.AppendText([string]$sync.Log[$script:LogIdx] + "`r`n")
        $script:LogIdx++
    }
    if ($sync.Done) {
        $timer.Stop()
        try { $script:PS.EndInvoke($script:Handle) } catch { }
        try { $script:PS.Dispose(); $script:RS.Close() } catch { }
        Set-Busy $false
        & $script:OnDone
    }
})

function Start-Work([string]$cmd, [scriptblock]$onDone) {
    Set-Busy $true
    $sync.Done = $false
    $sync.Progress = 0
    $script:OnDone = $onDone
    $script:RS = [runspacefactory]::CreateRunspace()
    $script:RS.ApartmentState = 'STA'
    $script:RS.Open()
    $script:RS.SessionStateProxy.SetVariable('sync', $sync)
    $script:PS = [powershell]::Create()
    $script:PS.Runspace = $script:RS
    $code = $Engine.ToString() + "`n" + 'try { ' + $cmd + ' } catch { [void]$sync.Log.Add("ERRO: " + $_.Exception.Message) } finally { $sync.Done = $true }'
    [void]$script:PS.AddScript($code)
    $script:Handle = $script:PS.BeginInvoke()
    $timer.Start()
}

function Start-Scan([bool]$KeepLog = $false) {
    $script:KeepLog = $KeepLog
    $lv.Items.Clear()
    if ($KeepLog) { $txt.AppendText("`r`nAtualizando a lista...`r`n") }
    else { $txt.Text = 'Analisando o PC... isso pode levar alguns minutos.' }
    Start-Work 'Invoke-Scan' {
        Fill-List
        Update-Disk
        if ($script:KeepLog) { $txt.AppendText("Lista atualizada.`r`n") }
        else { $txt.Text = 'Análise concluída. Os itens VERDES já vêm marcados. Selecione um item para ver os detalhes.' }
        if ($Captura) {
            $form.Refresh()
            $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
            $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
            $bmp.Save($Captura, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $form.Close()
        }
    }
}

$lv.add_ItemCheck({
    param($s, $e)
    if ($script:Filling) { return }
    $it = $lv.Items[$e.Index].Tag
    if ($e.NewValue -ne [System.Windows.Forms.CheckState]::Checked) { return }
    if ($it.Cat -eq 'vermelho') {
        $e.NewValue = $e.CurrentValue
        [void][System.Windows.Forms.MessageBox]::Show("$($it.Name) é protegido e não pode ser apagado por este app.", 'Item protegido', 'OK', 'Information')
        return
    }
    if (-not $it.Available) {
        $e.NewValue = $e.CurrentValue
        [void][System.Windows.Forms.MessageBox]::Show($it.Note, $it.Name, 'OK', 'Information')
        return
    }
    if ($it.Cat -eq 'azul') {
        $r = [System.Windows.Forms.MessageBox]::Show(
            "Antes de limpar o cache do Google Drive:`n`n1. Confira se o ícone do Drive mostra que está tudo sincronizado (sem uploads pendentes).`n2. O Drive precisa estar fechado.`n`nArquivos que ainda não subiram para a nuvem podem ser perdidos. Os demais continuam na nuvem.`n`nMarcar mesmo assim?",
            'Atenção: Google Drive', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { $e.NewValue = $e.CurrentValue }
    }
})
$lv.add_ItemChecked({ if (-not $script:Filling) { Update-Total } })

$lv.add_SelectedIndexChanged({
    if ($script:Busy -or $lv.SelectedItems.Count -eq 0) { return }
    $it = $lv.SelectedItems[0].Tag
    $lines = @("$($it.Name)  —  $(Get-SizeText $it)", '', $it.Desc)
    if ($it.Note) { $lines += ''; $lines += "Obs.: $($it.Note)" }
    if ($it.Resolved.Count -gt 0) { $lines += ''; $lines += 'Locais:'; $lines += ($it.Resolved | ForEach-Object { "   $_" }) }
    $txt.Text = ($lines -join "`r`n")
})

$btnScan.add_Click({ Start-Scan })

$btnRec.add_Click({
    foreach ($li in $lv.Items) {
        $it = $li.Tag
        $li.Checked = ($it.Cat -eq 'verde') -and $it.Available
    }
})

$btnNone.add_Click({ foreach ($li in $lv.Items) { $li.Checked = $false } })

$btnAdmin.add_Click({
    try {
        Start-Process powershell.exe -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-STA', '-File', "`"$script:SelfPath`"")
        $form.Close()
    } catch { }
})

$btnClean.add_Click({
    $sel = @($lv.CheckedItems | ForEach-Object { $_.Tag })
    if ($sel.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show('Nenhum item marcado.', 'Limpeza do PC', 'OK', 'Information')
        return
    }
    $sum = [long]0; foreach ($it in $sel) { $sum += $it.Bytes }
    $names = ($sel | ForEach-Object { "  • $($_.Name)  ($(Get-SizeText $_))" }) -join "`n"
    $r = [System.Windows.Forms.MessageBox]::Show(
        "Apagar $($sel.Count) itens (cerca de $(Format-Size $sum))?`n`n$names`n`nArquivos da Autodesk são sempre preservados.`nEsta ação não pode ser desfeita.",
        'Confirmar limpeza', 'YesNo', 'Question')
    if ($r -ne 'Yes') { return }

    $sync.Selected = @($sel | ForEach-Object { $_.Id })
    $sync.Log.Clear(); $script:LogIdx = 0
    $txt.Clear()
    Start-Work 'Invoke-Clean' {
        Update-Disk
        [void][System.Windows.Forms.MessageBox]::Show("Limpeza concluída!`n`nEspaço liberado: $(Format-Size $sync.Freed)`n`nOs detalhes estão no registro. A lista será atualizada agora.", 'Limpeza do PC', 'OK', 'Information')
        Start-Scan $true
    }
})

# =====================================================================
#  Abertura automática (Agendador de Tarefas do Windows)
#  - Dias da semana escolhidos OU a cada N dias, num horário fixo.
#  - "Executar o quanto antes após uma inicialização perdida" fica DESLIGADO:
#    se o PC estiver desligado no horário, aquela data é pulada.
# =====================================================================
$TaskName = 'Limpeza do PC - Abertura automatica'
$DayShort = @('dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb')   # índice = [DayOfWeek]
$DayOrder = @(1, 2, 3, 4, 5, 6, 0)                                 # segunda primeiro

function Get-Schedule {
    try {
        $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop
        $tr = @($t.Triggers)[0]
        if (-not $tr) { return $null }
        $start = [datetime]::Parse($tr.StartBoundary)
        $s = @{ Time = $start; Start = $start.Date; Mode = 'weekly'; Days = @(); Interval = 1; Next = $null
                Enabled = ($t.State -ne 'Disabled') }
        try { $s.Next = (Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction Stop).NextRunTime } catch { }
        if ($tr.CimClass.CimClassName -eq 'MSFT_TaskDailyTrigger') {
            $s.Mode = 'interval'; $s.Interval = [int]$tr.DaysInterval
        } else {
            $mask = [int]$tr.DaysOfWeek
            $s.Days = @(0..6 | Where-Object { $mask -band (1 -shl $_) })
        }
        return $s
    } catch { return $null }
}

function Get-NextRun([string]$mode, [datetime]$time, [int[]]$days, [int]$interval, [datetime]$start) {
    $now = Get-Date
    if ($mode -eq 'weekly') {
        if (-not $days -or $days.Count -eq 0) { return $null }
        for ($i = 0; $i -le 7; $i++) {
            $d = $now.Date.AddDays($i).Add($time.TimeOfDay)
            if ($d -gt $now -and ($days -contains [int]$d.DayOfWeek)) { return $d }
        }
        return $null
    }
    if ($interval -lt 1) { return $null }
    $d = $start.Date.Add($time.TimeOfDay)
    while ($d -le $now) { $d = $d.AddDays($interval) }
    return $d
}

function Format-Schedule([string]$mode, [datetime]$time, [int[]]$days, [int]$interval) {
    $h = $time.ToString('HH:mm')
    if ($mode -eq 'interval') {
        if ($interval -eq 1) { return "todo dia às $h" }
        return "a cada $interval dias às $h"
    }
    $sorted = @($DayOrder | Where-Object { $days -contains $_ })
    if ($sorted.Count -eq 7) { $txt = 'todos os dias' }
    elseif (($sorted -join ',') -eq '1,2,3,4,5') { $txt = 'segunda a sexta' }
    else { $txt = ($sorted | ForEach-Object { $DayShort[$_] }) -join ', ' }
    return "$txt às $h"
}

function Update-ScheduleLabel {
    $s = Get-Schedule
    if (-not $s) { $lblSched.Text = 'Abertura automática: desativada'; return }
    $txt = 'Abertura automática: ' + (Format-Schedule $s.Mode $s.Time $s.Days $s.Interval)
    if (-not $s.Enabled) { $txt += '  (pausada no Agendador de Tarefas)' }
    elseif ($s.Next) { $txt += '   •   próxima: ' + ([datetime]$s.Next).ToString('ddd dd/MM \à\s HH:mm') }
    $lblSched.Text = $txt
}

function Set-Schedule([string]$mode, [datetime]$time, [int[]]$days, [int]$interval, [datetime]$startDate) {
    $at = $startDate.Date.Add($time.TimeOfDay)
    if ($mode -eq 'weekly') {
        $trig = New-ScheduledTaskTrigger -Weekly -WeeksInterval 1 -DaysOfWeek ([System.DayOfWeek[]]$days) -At $at
    } else {
        $trig = New-ScheduledTaskTrigger -Daily -DaysInterval $interval -At $at
    }
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$script:SelfPath`" -Agendado"
    $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg -WorkingDirectory (Split-Path -Parent $script:SelfPath)
    # Sem -StartWhenAvailable: horário perdido (PC desligado) é pulado.
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
    $pri = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $TaskName -Action $act -Trigger $trig -Settings $set -Principal $pri -Force -ErrorAction Stop `
        -Description 'Abre o app Limpeza do PC automaticamente. Configurado pelo próprio app (botão "Abertura automática...").' | Out-Null
}

function Remove-Schedule {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop
}

function Show-ScheduleDialog([string]$CapturePath) {
    $cur = Get-Schedule
    $D = @{}
    $script:D = $D

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'Abertura automática'
    $dlg.Font = $font
    $dlg.BackColor = [System.Drawing.Color]::White
    $dlg.FormBorderStyle = 'FixedDialog'; $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.ShowInTaskbar = $false; $dlg.StartPosition = 'CenterParent'
    $dlg.AutoSize = $true; $dlg.AutoSizeMode = 'GrowAndShrink'
    $dlg.Padding = New-Object System.Windows.Forms.Padding((Px 16))
    $D.dlg = $dlg

    $main = New-Object System.Windows.Forms.FlowLayoutPanel
    $main.FlowDirection = 'TopDown'; $main.WrapContents = $false; $main.AutoSize = $true
    $dlg.Controls.Add($main)

    function New-Row([int]$indent = 0) {
        $r = New-Object System.Windows.Forms.FlowLayoutPanel
        $r.AutoSize = $true; $r.WrapContents = $false
        $r.Margin = New-Object System.Windows.Forms.Padding((Px $indent), 0, 0, (Px 4))
        $r
    }
    function New-Lbl([string]$t, [int]$top = 6) {
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $t; $l.AutoSize = $true
        $l.Margin = New-Object System.Windows.Forms.Padding(0, (Px $top), (Px 4), 0)
        $l
    }

    $intro = New-Lbl ("O app abre sozinho no horário escolhido.`n" +
        "Se o PC estiver desligado (ou ninguém estiver conectado) nesse horário, " +
        "aquela data é pulada e ele abre só na próxima.") 0
    $intro.MaximumSize = New-Object System.Drawing.Size((Px 470), 0)
    $intro.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, (Px 12))
    $main.Controls.Add($intro)

    # Horário
    $rowTime = New-Row
    $lt = New-Lbl 'Horário:'; $lt.Font = $fontBold
    $D.time = New-Object System.Windows.Forms.DateTimePicker
    $D.time.Format = 'Custom'; $D.time.CustomFormat = 'HH:mm'; $D.time.ShowUpDown = $true; $D.time.Width = (Px 80)
    $rowTime.Controls.AddRange(@($lt, $D.time))
    $main.Controls.Add($rowTime)

    # Opção 1: dias da semana
    $D.rbWeek = New-Object System.Windows.Forms.RadioButton
    $D.rbWeek.Text = 'Nos dias da semana:'; $D.rbWeek.AutoSize = $true; $D.rbWeek.Font = $fontBold
    $D.rbWeek.Margin = New-Object System.Windows.Forms.Padding(0, (Px 10), 0, (Px 2))
    $main.Controls.Add($D.rbWeek)
    $D.rowDays = New-Row 22
    $D.days = @{}
    foreach ($dw in $DayOrder) {   # (não usar $d: o PowerShell não diferencia $d de $D)
        $cb = New-Object System.Windows.Forms.CheckBox
        $cb.Text = $DayShort[$dw].Substring(0, 1).ToUpper() + $DayShort[$dw].Substring(1)
        $cb.AutoSize = $true; $cb.Tag = $dw
        $cb.add_CheckedChanged({ & $script:D.refresh })
        $D.days[$dw] = $cb
        $D.rowDays.Controls.Add($cb)
    }
    $main.Controls.Add($D.rowDays)
    $D.rowQuick = New-Row 22
    foreach ($q in @(@('Segunda a sexta', @(1, 2, 3, 4, 5)), @('Todos os dias', @(0, 1, 2, 3, 4, 5, 6)), @('Nenhum', @()))) {
        $ll = New-Object System.Windows.Forms.LinkLabel
        $ll.Text = $q[0]; $ll.AutoSize = $true; $ll.Tag = $q[1]
        $ll.Margin = New-Object System.Windows.Forms.Padding(0, 0, (Px 12), 0)
        $ll.add_LinkClicked({ param($s, $e) $sel = @($s.Tag); foreach ($k in $script:D.days.Keys) { $script:D.days[$k].Checked = ($sel -contains $k) } })
        $D.rowQuick.Controls.Add($ll)
    }
    $main.Controls.Add($D.rowQuick)

    # Opção 2: a cada N dias
    $D.rbInt = New-Object System.Windows.Forms.RadioButton
    $D.rbInt.Text = 'A cada X dias:'; $D.rbInt.AutoSize = $true; $D.rbInt.Font = $fontBold
    $D.rbInt.Margin = New-Object System.Windows.Forms.Padding(0, (Px 10), 0, (Px 2))
    $main.Controls.Add($D.rbInt)
    $D.rowInt = New-Row 22
    $D.num = New-Object System.Windows.Forms.NumericUpDown
    $D.num.Minimum = 1; $D.num.Maximum = 365; $D.num.Width = (Px 60)
    $D.start = New-Object System.Windows.Forms.DateTimePicker
    $D.start.Format = 'Short'; $D.start.Width = (Px 120)
    $D.rowInt.Controls.AddRange(@((New-Lbl 'A cada' 4), $D.num, (New-Lbl 'dias, começando em' 4), $D.start))
    $main.Controls.Add($D.rowInt)

    # Prévia da próxima abertura
    $D.next = New-Lbl '' 14
    $D.next.Font = $fontBold; $D.next.ForeColor = (& $Hex '#1565C0')
    $main.Controls.Add($D.next)

    # Botões
    $rowBtn = New-Row
    $rowBtn.Margin = New-Object System.Windows.Forms.Padding(0, (Px 14), 0, 0)
    $D.save = New-Btn 'Salvar'
    $D.save.Font = $fontBold; $D.save.FlatStyle = 'Flat'
    $D.save.BackColor = $TagColor['verde']; $D.save.ForeColor = [System.Drawing.Color]::White
    $D.off = New-Btn 'Desativar abertura automática'
    $D.cancel = New-Btn 'Cancelar'
    $D.cancel.DialogResult = 'Cancel'
    $rowBtn.Controls.Add($D.save)
    if ($cur) { $rowBtn.Controls.Add($D.off) }
    $rowBtn.Controls.Add($D.cancel)
    $main.Controls.Add($rowBtn)
    $dlg.CancelButton = $D.cancel

    # Lê o que está na tela
    $D.read = {
        $x = $script:D
        @{
            Mode     = $(if ($x.rbWeek.Checked) { 'weekly' } else { 'interval' })
            Time     = $x.time.Value
            Days     = [int[]]@($x.days.Keys | Where-Object { $x.days[$_].Checked })
            Interval = [int]$x.num.Value
            Start    = $x.start.Value.Date
        }
    }
    $D.refresh = {
        $x = $script:D
        if (-not $x.ready) { return }
        $x.rowDays.Enabled = $x.rbWeek.Checked; $x.rowQuick.Enabled = $x.rbWeek.Checked
        $x.rowInt.Enabled = $x.rbInt.Checked
        $v = & $x.read
        $nx = Get-NextRun $v.Mode $v.Time $v.Days $v.Interval $v.Start
        if ($nx) {
            $x.next.Text = 'Próxima abertura: ' + $nx.ToString('dddd, dd/MM/yyyy \à\s HH:mm') +
                           "`n(" + (Format-Schedule $v.Mode $v.Time $v.Days $v.Interval) + ')'
        } else {
            $x.next.Text = "Marque pelo menos um dia da semana.`n "
        }
    }

    # Valores atuais (ou padrão: segunda a sexta às 13:00, a cada 15 dias)
    $D.time.Value = $(if ($cur) { (Get-Date).Date.Add($cur.Time.TimeOfDay) } else { (Get-Date).Date.AddHours(13) })
    $isInt = [bool]($cur -and $cur.Mode -eq 'interval')
    $weekDays = $(if ($cur -and -not $isInt) { $cur.Days } else { @(1, 2, 3, 4, 5) })
    foreach ($k in $D.days.Keys) { $D.days[$k].Checked = ($weekDays -contains $k) }
    $D.num.Value = $(if ($isInt) { [Math]::Min(365, [Math]::Max(1, $cur.Interval)) } else { 15 })
    $D.start.Value = $(if ($isInt) { $cur.Start } else { (Get-Date).Date })
    $D.rbWeek.Checked = -not $isInt
    $D.rbInt.Checked = $isInt
    $D.ready = $true
    & $D.refresh

    foreach ($c in @($D.time, $D.start)) { $c.add_ValueChanged({ & $script:D.refresh }) }
    $D.num.add_ValueChanged({ & $script:D.refresh })
    $D.rbWeek.add_CheckedChanged({ & $script:D.refresh })

    $D.save.add_Click({
        $x = $script:D
        $v = & $x.read
        if ($v.Mode -eq 'weekly' -and $v.Days.Count -eq 0) {
            [void][System.Windows.Forms.MessageBox]::Show('Marque pelo menos um dia da semana.', 'Abertura automática', 'OK', 'Warning')
            return
        }
        $start = $(if ($v.Mode -eq 'interval') { $v.Start } else { (Get-Date).Date })
        try {
            Set-Schedule $v.Mode $v.Time $v.Days $v.Interval $start
            $x.dlg.DialogResult = 'OK'
            $x.dlg.Close()
        } catch {
            [void][System.Windows.Forms.MessageBox]::Show("Não foi possível criar o agendamento:`n`n$($_.Exception.Message)", 'Abertura automática', 'OK', 'Error')
        }
    })
    $D.off.add_Click({
        $x = $script:D
        $r = [System.Windows.Forms.MessageBox]::Show('Desativar a abertura automática?', 'Abertura automática', 'YesNo', 'Question')
        if ($r -ne 'Yes') { return }
        try { Remove-Schedule } catch { }
        $x.dlg.DialogResult = 'OK'
        $x.dlg.Close()
    })

    if ($CapturePath) {
        $dlg.StartPosition = 'Manual'; $dlg.Location = New-Object System.Drawing.Point(-4000, -4000)
        $dlg.Show(); $dlg.Refresh()
        $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
        $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
        $bmp.Save($CapturePath, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose(); $dlg.Close()
        return
    }
    [void]$dlg.ShowDialog($form)
    $dlg.Dispose()
    Update-ScheduleLabel
}

$btnSched.add_Click({ Show-ScheduleDialog })

$form.add_Shown({
    Update-Disk
    Update-ScheduleLabel
    if ($Agendado) {
        # Abertura automática: traz a janela para frente
        $form.TopMost = $true; $form.Activate(); $form.TopMost = $false
    }
    Start-Scan
})
$form.add_FormClosing({ try { if ($script:Busy) { $script:PS.Stop() } } catch { } })

[void]$form.ShowDialog()
