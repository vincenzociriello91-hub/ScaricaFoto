<# : batch
@echo off
title ScaricaFoto - Telefono verso chiavetta USB
set "SF_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -STA -Command "iex ([IO.File]::ReadAllText($env:SF_SELF))"
echo.
pause
exit /b
#>

$ErrorActionPreference = 'Stop'
$Versione = '1.0'
$Estensioni = '.jpg','.jpeg','.png','.heic','.heif','.gif','.webp','.bmp','.tif','.tiff','.avif',
              '.dng','.raw','.cr2','.cr3','.nef','.arw',
              '.mp4','.mov','.avi','.mkv','.3gp','.m4v','.webm','.mts','.m2ts','.wmv','.insv'
$script:Log = Join-Path $env:TEMP ("ScaricaFoto_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
$script:Trovati = New-Object System.Collections.ArrayList
$script:ErroriScansione = 0

function Scrivi($testo, $colore = 'Gray') {
    Write-Host $testo -ForegroundColor $colore
    Registra $testo
}
function Registra($testo) {
    try { Add-Content -LiteralPath $script:Log -Value ("{0:HH:mm:ss}  {1}" -f (Get-Date), $testo) -Encoding UTF8 } catch {}
}
function Scegli($titolo, $voci) {
    Write-Host ""
    Write-Host $titolo -ForegroundColor Cyan
    for ($i = 0; $i -lt $voci.Count; $i++) { Write-Host ("  [{0}] {1}" -f ($i + 1), $voci[$i]) }
    while ($true) {
        $r = Read-Host "Scrivi il numero e premi Invio (0 = esci)"
        $n = 0
        if ([int]::TryParse($r, [ref]$n) -and $n -ge 0 -and $n -le $voci.Count) { return ($n - 1) }
    }
}
function NomeSicuro($nome) {
    $s = ([string]$nome) -replace '[\\/:*?"<>|\x00-\x1F]', '_'
    $s = $s.Trim().TrimEnd('.')
    if (-not $s) { $s = '_' }
    return $s
}
function NomeFile($item) {
    $n = $null
    try { $n = [string]$item.ExtendedProperty('System.FileName') } catch {}
    if (-not $n) { $n = [string]$item.Name }
    return $n
}
function Dimensione($item) {
    try { $d = $item.ExtendedProperty('System.Size'); if ($d) { return [int64]$d } } catch {}
    return [int64]0
}
# Percorso libero per il file; $null se una copia identica (stessa dimensione) c'e' gia'.
function PercorsoLibero($dir, $nome, $byte) {
    $finale = Join-Path $dir $nome
    $n = 1
    while (Test-Path -LiteralPath $finale) {
        if ($byte -gt 0 -and (Get-Item -LiteralPath $finale -Force).Length -eq $byte) { return $null }
        $finale = Join-Path $dir ("{0} ({1}){2}" -f [IO.Path]::GetFileNameWithoutExtension($nome), $n, [IO.Path]::GetExtension($nome))
        $n++
    }
    return $finale
}

function Scansiona($cartella, $relativo) {
    try { $elementi = @($cartella.Items()) }
    catch { $script:ErroriScansione++; Registra "ERRORE lettura cartella '$relativo': $($_.Exception.Message)"; return }
    foreach ($e in $elementi) {
        try {
            $nome = NomeFile $e
            if ($nome.StartsWith('.')) { continue }
            $est = [IO.Path]::GetExtension((NomeSicuro $nome)).ToLower()
            if ($Estensioni -contains $est) {
                [void]$script:Trovati.Add([pscustomobject]@{ Item = $e; Nome = $nome; Cartella = $relativo; Byte = (Dimensione $e) })
                if ($script:Trovati.Count % 100 -eq 0) { Write-Host "  Trovati $($script:Trovati.Count) file..." }
            }
            elseif ($e.IsFolder -and $est -ne '.zip') {
                $sotto = (([string]$relativo) + '\' + (NomeSicuro $e.Name)).TrimStart('\')
                if ($sotto -match 'Android\\(data|obb)$') { continue }
                Scansiona $e.GetFolder $sotto
            }
        } catch { $script:ErroriScansione++; Registra "ERRORE elemento in '$relativo': $($_.Exception.Message)" }
    }
}

# Copia in una cartella temporanea e sposta solo a file completo: mai file mozzi nella destinazione.
function CopiaUno($file, $finale, $cartellaTemp) {
    New-Item -ItemType Directory -Force -Path $cartellaTemp | Out-Null
    $script:Shell.NameSpace($cartellaTemp).CopyHere($file.Item, 1556)
    $ultima = [int64]-1
    $fermoDa = Get-Date
    $stabile = 0
    while ($true) {
        Start-Sleep -Milliseconds 300
        $f = @(Get-ChildItem -LiteralPath $cartellaTemp -Force | Where-Object { -not $_.PSIsContainer }) | Select-Object -First 1
        $ora = [int64]-1
        if ($f) { $f.Refresh(); $ora = $f.Length }
        if ($ora -ne $ultima) { $ultima = $ora; $fermoDa = Get-Date; $stabile = 0 } else { $stabile++ }
        if ($f) {
            # shortcut: se il telefono non dichiara la dimensione, "completo" = fermo da 3 secondi.
            $completo = if ($file.Byte -gt 0) { $ora -eq $file.Byte } else { $ora -gt 0 -and $stabile -ge 10 }
            if ($completo) {
                try {
                    $s = [IO.File]::Open($f.FullName, 'Open', 'ReadWrite', 'None'); $s.Close()
                    Move-Item -LiteralPath $f.FullName -Destination $finale
                    Remove-Item -LiteralPath $cartellaTemp -Recurse -Force -ErrorAction SilentlyContinue
                    return
                } catch [System.IO.IOException] {}
            }
        }
        # shortcut: Windows puo' scrivere il file solo alla fine, quindi attesa lunga per i video grandi.
        $limite = 180 + $file.Byte / 2MB
        if (((Get-Date) - $fermoDa).TotalSeconds -gt $limite) { throw "copia ferma da troppo tempo (telefono bloccato, scollegato o chiavetta con problemi)" }
    }
}

function Principale {
    Write-Host "=== ScaricaFoto $Versione : foto e video dal telefono alla chiavetta ===" -ForegroundColor Green
    Write-Host "Prima di iniziare: telefono SBLOCCATO e in modalita' 'Trasferimento file'."
    Registra "ScaricaFoto $Versione - Windows $([Environment]::OSVersion.Version) - PowerShell $($PSVersionTable.PSVersion)"
    $script:Shell = New-Object -ComObject Shell.Application

    # 1) telefono
    while ($true) {
        $telefoni = @($script:Shell.NameSpace(17).Items() | Where-Object { $_.Path -like '*\\?\usb#*' -and $_.Path -notmatch '^[A-Za-z]:' })
        if ($telefoni.Count -gt 0) { break }
        Scrivi "Nessun telefono trovato. Collegalo, sbloccalo e scegli 'Trasferimento file' (iPhone: 'Autorizza')." Yellow
        if ((Read-Host "Premi Invio per riprovare (0 = esci)") -eq '0') { return }
    }
    $i = Scegli "Quale telefono?" @($telefoni | ForEach-Object { $_.Name })
    if ($i -lt 0) { return }
    $telefono = $telefoni[$i]
    Scrivi "Telefono: $($telefono.Name)"

    # 2) chiavetta
    $dischi = @(Get-CimInstance Win32_LogicalDisk | Where-Object { ($_.DriveType -eq 2 -or $_.DriveType -eq 3) -and $_.Size -and $_.DeviceID -ne $env:SystemDrive } | Sort-Object DriveType)
    if ($dischi.Count -eq 0) { Scrivi "Nessuna chiavetta trovata. Inseriscila e riavvia il programma." Red; return }
    $voci = @($dischi | ForEach-Object {
        $tipo = if ($_.DriveType -eq 2) { 'chiavetta' } else { 'disco' }
        "{0}  {1}  ({2}, {3}, liberi {4:N1} GB)" -f $_.DeviceID, $_.VolumeName, $tipo, $_.FileSystem, ($_.FreeSpace / 1GB)
    })
    $i = Scegli "Dove salvo? (scegli la chiavetta)" $voci
    if ($i -lt 0) { return }
    $disco = $dischi[$i]
    $radice = $disco.DeviceID + '\FotoTelefono'
    $base = Join-Path $radice (NomeSicuro $telefono.Name)
    $rapporti = Join-Path $radice '_Rapporti'
    New-Item -ItemType Directory -Force -Path $base, $rapporti | Out-Null
    $nuovoLog = Join-Path $rapporti (Split-Path $script:Log -Leaf)
    if (Test-Path -LiteralPath $script:Log) { Move-Item -LiteralPath $script:Log -Destination $nuovoLog -Force }
    $script:Log = $nuovoLog
    Scrivi "Destinazione: $base ($($disco.FileSystem), liberi $([math]::Round($disco.FreeSpace / 1GB, 1)) GB)"

    # 3) scansione
    Scrivi "Cerco foto e video sul telefono (puo' richiedere diversi minuti)..." Cyan
    Scansiona $telefono.GetFolder ''
    if ($script:Trovati.Count -eq 0) { Scrivi "Nessuna foto o video trovato. Controlla che il telefono sia sbloccato e in 'Trasferimento file'." Red; return }

    $daCopiare = New-Object System.Collections.ArrayList
    $giaPresenti = 0; $troppoGrandi = 0; $totale = [int64]0
    foreach ($f in $script:Trovati) {
        $dir = if ($f.Cartella) { Join-Path $base $f.Cartella } else { $base }
        $nome = NomeSicuro $f.Nome
        if (-not (PercorsoLibero $dir $nome $f.Byte)) { $giaPresenti++; continue }
        if ($disco.FileSystem -eq 'FAT32' -and $f.Byte -ge 4GB) { $troppoGrandi++; Scrivi "SALTATO (oltre 4 GB, chiavetta FAT32): $($f.Cartella)\$($f.Nome)" Yellow; continue }
        [void]$daCopiare.Add([pscustomobject]@{ File = $f; Dir = $dir; Nome = $nome })
        $totale += $f.Byte
    }
    Scrivi ("Trovati {0} file. Gia' sulla chiavetta: {1}. Da copiare: {2} ({3:N2} GB)." -f $script:Trovati.Count, $giaPresenti, $daCopiare.Count, ($totale / 1GB)) Green
    if ($daCopiare.Count -eq 0) { Scrivi "Niente di nuovo da copiare." Green; return }
    if ($totale -gt $disco.FreeSpace) { Scrivi ("ATTENZIONE: spazio insufficiente (liberi {0:N2} GB). Copio finche' c'e' posto." -f ($disco.FreeSpace / 1GB)) Yellow }
    if ((Read-Host "Premi Invio per iniziare (0 = esci)") -eq '0') { Scrivi "Annullato dall'utente."; return }

    # 4) copia
    $temp = Join-Path $radice "_temp_$PID"
    $ok = 0; $errori = 0; $consecutivi = 0; $k = 0; $copiati = [int64]0
    $inizio = Get-Date
    try {
        foreach ($d in $daCopiare) {
            $k++
            $f = $d.File
            Write-Progress -Activity "Copia in corso - NON scollegare nulla" -Status "$k di $($daCopiare.Count): $($f.Nome)" -PercentComplete (100 * ($k - 1) / $daCopiare.Count)
            try {
                if ($f.Byte -gt (New-Object IO.DriveInfo $disco.DeviceID).AvailableFreeSpace) { throw "spazio insufficiente sulla chiavetta" }
                New-Item -ItemType Directory -Force -Path $d.Dir | Out-Null
                $finale = PercorsoLibero $d.Dir $d.Nome $f.Byte
                if (-not $finale) { $giaPresenti++; continue }
                CopiaUno $f $finale (Join-Path $temp $k)
                $ok++; $consecutivi = 0; $copiati += $f.Byte
                Registra "OK  $($f.Cartella)\$($f.Nome)  ($($f.Byte) byte)"
            } catch {
                $errori++; $consecutivi++
                Scrivi "ERRORE  $($f.Cartella)\$($f.Nome): $($_.Exception.Message)" Red
                if ($consecutivi -ge 3) { Scrivi "3 errori di fila: mi fermo. Ricollega il telefono e rilancia: riprendo da dove ero." Red; break }
            }
        }
    } finally {
        Write-Progress -Activity "Copia" -Completed
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        $durata = (Get-Date) - $inizio
        Scrivi ("RIEPILOGO: copiati {0} ({1:N2} GB), gia' presenti {2}, errori {3}, saltati oltre 4 GB {4}, errori di lettura {5}, durata {6}" -f $ok, ($copiati / 1GB), $giaPresenti, $errori, $troppoGrandi, $script:ErroriScansione, $durata.ToString('hh\:mm\:ss')) Green
    }
}

if ($env:SF_TEST) { return }
try { Principale }
catch {
    Scrivi "ERRORE IMPREVISTO: $($_.Exception.Message)" Red
    Registra $_.ScriptStackTrace
}
finally {
    Registra "Chiusura programma."
    Write-Host ""
    Write-Host "Rapporto salvato in: $script:Log" -ForegroundColor Cyan
}
