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
$Versione = '1.1'
$Estensioni = '.jpg','.jpeg','.png','.heic','.heif','.gif','.webp','.bmp','.tif','.tiff','.avif',
              '.dng','.raw','.cr2','.cr3','.nef','.arw',
              '.mp4','.mov','.avi','.mkv','.3gp','.m4v','.webm','.mts','.m2ts','.wmv','.insv'
$script:Passo = 300          # ms tra un controllo e l'altro durante la copia
$script:LimiteBase = 180     # secondi di copia ferma prima di arrendersi (piu' 1 s ogni 2 MB)
$script:FermoDiversaMs = 15000   # file fermo e apribile da tanto = completo, se la dimensione non coincide
$script:FermoIgnotaMs = 3000     # idem, se il telefono non dichiara la dimensione
$script:Esito = 'INTERROTTO (Ctrl+C, finestra chiusa o spegnimento)'
$script:Log = $null
$script:LogUsb = $null
$script:Trovati = New-Object System.Collections.ArrayList
$script:ErroriScansione = 0
$script:CartellaRapporti = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'ScaricaFoto\Rapporti' } else { Join-Path $env:TEMP 'ScaricaFoto_Rapporti' }

# Scrive la riga di chiusura anche se la finestra viene chiusa con la X (o logoff/spegnimento):
# in C# puro, perche' in quel momento PowerShell non puo' piu' eseguire script.
$script:CodiceChiusura = @'
using System;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;
public static class SfChiusura {
    public delegate bool Gestore(int evento);
    [DllImport("kernel32.dll")] static extern bool SetConsoleCtrlHandler(Gestore h, bool aggiungi);
    static Gestore g;
    public static string Log, Copia, Stato;
    public static bool Fine;
    public static void Attiva() { g = new Gestore(Chiudi); SetConsoleCtrlHandler(g, true); }
    public static bool Chiudi(int evento) {
        if (evento == 0 || evento == 1 || Fine) return false;   // Ctrl+C e Ctrl+Break: li gestisce PowerShell
        Fine = true;
        try {
            string causa = evento == 2 ? "finestra chiusa con la X" : evento == 5 ? "logoff di Windows" : evento == 6 ? "spegnimento di Windows" : "evento console " + evento;
            string t = DateTime.Now.ToString("HH:mm:ss") + "  ";
            string s = t + "CHIUSURA FORZATA: " + causa + ". Programma interrotto prima del termine.\r\n"
                     + t + "Ultimo stato noto: " + Stato + "\r\n"
                     + t + "Sul telefono non e' stato toccato nulla. Un file in copia puo' essere rimasto incompleto nella cartella _temp della chiavetta (mai nella destinazione). Rilanciando il programma si riprende da dove era.\r\n"
                     + t + "FINE RAPPORTO\r\n";
            File.AppendAllText(Log, s, Encoding.UTF8);
            if (!String.IsNullOrEmpty(Copia)) File.Copy(Log, Copia, true);
        } catch (Exception) { }
        return false;
    }
}
'@

function Registra($testo) {
    try { [IO.File]::AppendAllText($script:Log, ("{0:HH:mm:ss}  {1}`r`n" -f (Get-Date), $testo), [Text.Encoding]::UTF8) } catch {}
}
function Scrivi($testo, $colore = 'Gray') {
    Write-Host $testo -ForegroundColor $colore
    Registra $testo
}
function Stato($testo) { if ('SfChiusura' -as [type]) { [SfChiusura]::Stato = $testo } }
function ImpostaEsito($testo) { $script:Esito = $testo }
function Sincronizza {
    if ($script:LogUsb) { try { Copy-Item -LiteralPath $script:Log -Destination $script:LogUsb -Force } catch {} }
}
function DettaglioErrore($e) {
    $x = $e.Exception
    $t = "{0}: {1}" -f $x.GetType().FullName, $x.Message
    while ($x.InnerException) { $x = $x.InnerException; $t += " <- {0}: {1}" -f $x.GetType().FullName, $x.Message }
    return $t
}
function PreparaChiusura {
    try {
        if (-not ('SfChiusura' -as [type])) { Add-Type -TypeDefinition $script:CodiceChiusura }
        [SfChiusura]::Log = $script:Log
        [SfChiusura]::Copia = $null
        [SfChiusura]::Fine = $false
        [SfChiusura]::Stato = 'avvio'
        return $true
    } catch { Registra "AVVISO: gestione della chiusura con la X non disponibile: $($_.Exception.Message)"; return $false }
}
function NuovoRapporto {
    New-Item -ItemType Directory -Force -Path $script:CartellaRapporti | Out-Null
    $script:Log = Join-Path $script:CartellaRapporti ("ScaricaFoto_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
    $script:LogUsb = $null
}
function RapportiIncompleti {
    try {
        @(Get-ChildItem -LiteralPath $script:CartellaRapporti -Filter 'ScaricaFoto_*.txt' -File |
            Where-Object { $_.FullName -ne $script:Log -and -not (Select-String -LiteralPath $_.FullName -Pattern 'FINE RAPPORTO' -Quiet) } |
            Sort-Object Name | Select-Object -Last 5 | ForEach-Object { $_.Name })
    } catch { @() }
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
    # Explorer puo' nascondere l'estensione in Name: se manca, prova con l'ultimo pezzo del percorso.
    if ($n -notmatch '\.' -and -not $item.IsFolder) {
        try { $p = [string]$item.Path; $l = $p.Substring($p.LastIndexOfAny([char[]]'\/') + 1); if ($l -match '\.') { $n = $l } } catch {}
    }
    return $n
}
function Dimensione($item) {
    try { $d = $item.ExtendedProperty('System.Size'); if ($d) { return [int64]$d } } catch {}
    return [int64]0
}
function DirDestinazione($base, $rel) {
    if ($rel) { return (Join-Path $base ($rel.Replace('\', [string][IO.Path]::DirectorySeparatorChar))) }
    return $base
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
    catch { $script:ErroriScansione++; Registra "ERRORE lettura cartella '$relativo': $(DettaglioErrore $_)"; return }
    foreach ($e in $elementi) {
        try {
            $nome = NomeFile $e
            if ($nome.StartsWith('.')) { continue }
            $est = [IO.Path]::GetExtension((NomeSicuro $nome)).ToLower()
            if ($e.IsFolder) {
                if ($est -eq '.zip') { continue }   # Windows mostra gli zip come cartelle: non si aprono
                $sotto = (([string]$relativo) + '\' + (NomeSicuro $nome)).TrimStart('\')
                if ($sotto -match '(^|\\)Android\\(data|obb)$') { continue }
                Scansiona $e.GetFolder $sotto
            }
            elseif ($Estensioni -contains $est) {
                [void]$script:Trovati.Add([pscustomobject]@{ Item = $e; Nome = $nome; Cartella = $relativo; Byte = (Dimensione $e) })
                if ($script:Trovati.Count % 100 -eq 0) { Write-Host "  Trovati $($script:Trovati.Count) file..." }
            }
        } catch { $script:ErroriScansione++; Registra "ERRORE elemento in '$relativo': $(DettaglioErrore $_)" }
    }
}

# Copia in una cartella temporanea e sposta solo a file completo: mai file mozzi nella destinazione.
# Ritorna un avviso (testo) se la dimensione copiata non coincide con quella dichiarata dal telefono, altrimenti $null.
function CopiaUno($file, $finale, $cartellaTemp) {
    New-Item -ItemType Directory -Force -Path $cartellaTemp | Out-Null
    $script:Shell.NameSpace($cartellaTemp).CopyHere($file.Item, 1556)
    $ultima = [int64]-1
    $fermoDa = Get-Date
    $stabile = 0
    # shortcut: dimensione non dichiarata o diversa (iPhone converte HEIC) = "completo" dopo 3 s (15 s se diversa) di file fermo e apribile in esclusiva.
    $fermoTick = if ($file.Byte -gt 0) { $script:FermoDiversaMs / $script:Passo } else { $script:FermoIgnotaMs / $script:Passo }
    while ($true) {
        Start-Sleep -Milliseconds $script:Passo
        $f = @(Get-ChildItem -LiteralPath $cartellaTemp -Force | Where-Object { -not $_.PSIsContainer }) | Select-Object -First 1
        $ora = [int64]-1
        if ($f) { $f.Refresh(); $ora = $f.Length }
        if ($ora -ne $ultima) { $ultima = $ora; $fermoDa = Get-Date; $stabile = 0 } else { $stabile++ }
        if ($f -and $ora -gt 0) {
            $uguale = ($file.Byte -gt 0 -and $ora -eq $file.Byte)
            if ($uguale -or $stabile -ge $fermoTick) {
                $libero = $false
                try { $s = [IO.File]::Open($f.FullName, 'Open', 'ReadWrite', 'None'); $s.Close(); $libero = $true } catch {}
                if ($libero) {
                    Move-Item -LiteralPath $f.FullName -Destination $finale
                    Remove-Item -LiteralPath $cartellaTemp -Recurse -Force -ErrorAction SilentlyContinue
                    if ($uguale) { return $null }
                    if ($file.Byte -gt 0) { return "dimensione copiata $ora byte diversa da quella dichiarata dal telefono $($file.Byte)" }
                    return "dimensione non dichiarata dal telefono, copiati $ora byte"
                }
            }
        }
        # shortcut: Windows puo' scrivere il file solo alla fine, quindi attesa lunga per i video grandi.
        $limite = $script:LimiteBase + $file.Byte / 2MB
        if (((Get-Date) - $fermoDa).TotalSeconds -gt $limite) { throw "copia ferma da troppo tempo (telefono bloccato, scollegato o chiavetta con problemi)" }
    }
}

function NuovaShell { New-Object -ComObject Shell.Application }
function ElencoTelefoni {
    @($script:Shell.NameSpace(17).Items() | Where-Object { ($_.Path -like '*usb#*' -or -not $_.IsFileSystem) -and $_.Path -notmatch '^[A-Za-z]:' })
}
function ElencoDischi {
    @(Get-CimInstance Win32_LogicalDisk | Where-Object { ($_.DriveType -eq 2 -or $_.DriveType -eq 3) -and $_.Size -and $_.DeviceID -ne $env:SystemDrive } | Sort-Object DriveType)
}
function SpazioLibero($dispositivo) { (New-Object IO.DriveInfo $dispositivo).AvailableFreeSpace }

# Decide cosa copiare: salta i file gia' presenti e (su FAT32) quelli da 4 GB in su.
function Pianifica($trovati, $base, $fs) {
    $daCopiare = New-Object System.Collections.ArrayList
    $r = [pscustomobject]@{ DaCopiare = $daCopiare; GiaPresenti = 0; TroppoGrandi = 0; Totale = [int64]0 }
    foreach ($f in $trovati) {
        $dir = DirDestinazione $base $f.Cartella
        $nome = NomeSicuro $f.Nome
        if (-not (PercorsoLibero $dir $nome $f.Byte)) { $r.GiaPresenti++; continue }
        if ($fs -eq 'FAT32' -and $f.Byte -ge 4GB) { $r.TroppoGrandi++; Scrivi "SALTATO (oltre 4 GB, chiavetta FAT32): $($f.Cartella)\$($f.Nome)" Yellow; continue }
        [void]$daCopiare.Add([pscustomobject]@{ File = $f; Dir = $dir; Nome = $nome })
        $r.Totale += $f.Byte
    }
    return $r
}

# Toglie le cartelle _temp_PID lasciate da esecuzioni morte (chiusura forzata, corrente staccata...).
function PulisciTemp($radice) {
    foreach ($d in @(Get-ChildItem -LiteralPath $radice -Directory -Filter '_temp_*' -ErrorAction SilentlyContinue)) {
        $pidVecchio = 0
        if ([int]::TryParse(($d.Name -replace '^_temp_', ''), [ref]$pidVecchio) -and (Get-Process -Id $pidVecchio -ErrorAction SilentlyContinue)) { continue }
        try { Remove-Item -LiteralPath $d.FullName -Recurse -Force; Registra "Rimossa cartella temporanea rimasta da un'esecuzione precedente: $($d.Name)" }
        catch { Registra "AVVISO: non riesco a rimuovere $($d.FullName): $($_.Exception.Message)" }
    }
}

function Principale {
    $script:Trovati = New-Object System.Collections.ArrayList
    $script:ErroriScansione = 0
    Write-Host "=== ScaricaFoto $Versione : foto e video dal telefono alla chiavetta ===" -ForegroundColor Green
    Write-Host "Prima di iniziare: telefono SBLOCCATO e in modalita' 'Trasferimento file'."
    Registra "=== RAPPORTO ScaricaFoto $Versione ==="
    Registra ("Avvio: {0:yyyy-MM-dd HH:mm:ss}" -f $script:Inizio)
    Registra "Windows $([Environment]::OSVersion.Version) - PowerShell $($PSVersionTable.PSVersion) - computer $env:COMPUTERNAME - cultura $((Get-Culture).Name) - PID $PID"
    Registra "File del programma: $env:SF_SELF"
    Registra "Rapporto locale: $script:Log"
    foreach ($n in (RapportiIncompleti)) { Registra "ATTENZIONE: il rapporto precedente '$n' non ha la riga di chiusura: quell'uso e' terminato in modo anomalo (crash, spegnimento, processo ucciso)." }
    $script:Shell = NuovaShell

    # 1) telefono
    while ($true) {
        Stato 'ricerca telefono'
        $telefoni = ElencoTelefoni
        foreach ($t in $telefoni) { Registra "Dispositivo trovato: '$($t.Name)' percorso '$($t.Path)'" }
        if ($telefoni.Count -gt 0) { break }
        Scrivi "Nessun telefono trovato. Collegalo, sbloccalo e scegli 'Trasferimento file' (iPhone: 'Autorizza')." Yellow
        if ((Read-Host "Premi Invio per riprovare (0 = esci)") -eq '0') { ImpostaEsito 'ANNULLATO: nessun telefono, l utente ha scelto di uscire'; return }
    }
    $i = Scegli "Quale telefono?" @($telefoni | ForEach-Object { $_.Name })
    if ($i -lt 0) { ImpostaEsito 'ANNULLATO: l utente ha scelto di uscire (scelta telefono)'; return }
    $telefono = $telefoni[$i]
    Scrivi "Telefono scelto: $($telefono.Name)"

    # 2) chiavetta
    Stato 'scelta chiavetta'
    $dischi = ElencoDischi
    foreach ($d in $dischi) { Registra ("Disco: {0} '{1}' tipo {2} {3} totale {4:N1} GB liberi {5:N1} GB" -f $d.DeviceID, $d.VolumeName, $d.DriveType, $d.FileSystem, ($d.Size / 1GB), ($d.FreeSpace / 1GB)) }
    if ($dischi.Count -eq 0) { Scrivi "Nessuna chiavetta trovata. Inseriscila e riavvia il programma." Red; ImpostaEsito 'ANNULLATO: nessuna chiavetta trovata'; return }
    $voci = @($dischi | ForEach-Object {
        $tipo = if ($_.DriveType -eq 2) { 'chiavetta' } else { 'disco' }
        "{0}  {1}  ({2}, {3}, liberi {4:N1} GB)" -f $_.DeviceID, $_.VolumeName, $tipo, $_.FileSystem, ($_.FreeSpace / 1GB)
    })
    $i = Scegli "Dove salvo? (scegli la chiavetta)" $voci
    if ($i -lt 0) { ImpostaEsito 'ANNULLATO: l utente ha scelto di uscire (scelta chiavetta)'; return }
    $disco = $dischi[$i]
    $radice = Join-Path $disco.DeviceID 'FotoTelefono'
    $base = Join-Path $radice (NomeSicuro $telefono.Name)
    $rapporti = Join-Path $radice '_Rapporti'
    New-Item -ItemType Directory -Force -Path $base, $rapporti | Out-Null
    $script:LogUsb = Join-Path $rapporti (Split-Path $script:Log -Leaf)
    if ('SfChiusura' -as [type]) { [SfChiusura]::Copia = $script:LogUsb }
    Scrivi "Destinazione: $base ($($disco.FileSystem), liberi $([math]::Round($disco.FreeSpace / 1GB, 1)) GB)"
    Registra "Copia del rapporto sulla chiavetta: $script:LogUsb"
    Sincronizza

    # 3) scansione
    Stato 'scansione del telefono'
    Scrivi "Cerco foto e video sul telefono (puo' richiedere diversi minuti)..." Cyan
    $t0 = Get-Date
    Scansiona $telefono.GetFolder ''
    $sommaByte = [int64](($script:Trovati | Measure-Object Byte -Sum).Sum)
    Registra ("Scansione finita in {0:N0} s: {1} file, {2:N2} GB, errori di lettura {3}" -f ((Get-Date) - $t0).TotalSeconds, $script:Trovati.Count, ($sommaByte / 1GB), $script:ErroriScansione)
    if ($script:Trovati.Count -gt 0) {
        Registra ("Per estensione: " + (($script:Trovati | Group-Object { [IO.Path]::GetExtension($_.Nome).ToLower() } | Sort-Object Count -Descending | ForEach-Object { "{0}={1}" -f $_.Name, $_.Count }) -join ', '))
        foreach ($g in ($script:Trovati | Group-Object Cartella | Sort-Object Count -Descending | Select-Object -First 30)) { Registra ("  cartella '{0}': {1} file" -f $g.Name, $g.Count) }
    }
    if ($script:Trovati.Count -eq 0) { Scrivi "Nessuna foto o video trovato. Controlla che il telefono sia sbloccato e in 'Trasferimento file'." Red; ImpostaEsito 'FINITO: nessun file trovato sul telefono'; return }

    $piano = Pianifica $script:Trovati $base $disco.FileSystem
    $daCopiare = $piano.DaCopiare; $giaPresenti = $piano.GiaPresenti; $troppoGrandi = $piano.TroppoGrandi; $totale = $piano.Totale
    Scrivi ("Trovati {0} file. Gia' sulla chiavetta: {1}. Da copiare: {2} ({3:N2} GB)." -f $script:Trovati.Count, $giaPresenti, $daCopiare.Count, ($totale / 1GB)) Green
    if ($daCopiare.Count -eq 0) { Scrivi "Niente di nuovo da copiare." Green; ImpostaEsito 'COMPLETATO: niente di nuovo da copiare'; return }
    if ($totale -gt $disco.FreeSpace) { Scrivi ("ATTENZIONE: spazio insufficiente (liberi {0:N2} GB). Copio finche' c'e' posto." -f ($disco.FreeSpace / 1GB)) Yellow }
    Stato 'in attesa della conferma per iniziare la copia'
    if ((Read-Host "Premi Invio per iniziare (0 = esci)") -eq '0') { Scrivi "Annullato dall'utente."; ImpostaEsito 'ANNULLATO: l utente non ha avviato la copia'; return }

    # 4) copia
    $temp = Join-Path $radice "_temp_$PID"
    PulisciTemp $radice
    $ok = 0; $errori = 0; $consecutivi = 0; $k = 0; $avvisi = 0; $copiati = [int64]0
    $n = $daCopiare.Count
    $inizio = Get-Date
    Registra "Inizio copia di $n file."
    try {
        foreach ($d in $daCopiare) {
            $k++
            $f = $d.File
            $etichetta = "$($f.Cartella)\$($f.Nome)"
            Stato "copia del file $k di ${n}: $etichetta (copiati $ok, errori $errori)"
            Write-Progress -Activity "Copia in corso - NON scollegare nulla" -Status "$k di ${n}: $($f.Nome)" -PercentComplete (100 * ($k - 1) / $n)
            $t1 = Get-Date
            try {
                if ($f.Byte -gt (SpazioLibero $disco.DeviceID)) { throw "spazio insufficiente sulla chiavetta" }
                New-Item -ItemType Directory -Force -Path $d.Dir | Out-Null
                $finale = PercorsoLibero $d.Dir $d.Nome $f.Byte
                if (-not $finale) { $giaPresenti++; continue }
                $avviso = CopiaUno $f $finale (Join-Path $temp $k)
                $sec = [math]::Max(((Get-Date) - $t1).TotalSeconds, 0.001)
                $ok++; $consecutivi = 0; $copiati += $f.Byte
                Registra ("OK  {0}  ({1} byte, {2:N1} s, {3:N1} MB/s)" -f $etichetta, $f.Byte, $sec, ($f.Byte / 1MB / $sec))
                if ($avviso) { $avvisi++; Registra "AVVISO  ${etichetta}: $avviso" }
            } catch {
                $errori++; $consecutivi++
                Write-Host "ERRORE  ${etichetta}: $($_.Exception.Message)" -ForegroundColor Red
                Registra "ERRORE  ${etichetta}: $(DettaglioErrore $_) | $($_.ScriptStackTrace -replace '\r?\n', ' / ')"
                if ($consecutivi -ge 3) { Scrivi "3 errori di fila: mi fermo. Ricollega il telefono e rilancia: riprendo da dove ero." Red; ImpostaEsito 'FERMATO: 3 errori di fila durante la copia'; break }
            }
            if ($k % 25 -eq 0) { Registra ("AVANZAMENTO: {0} di {1}, copiati {2}, errori {3}, {4:N2} GB" -f $k, $n, $ok, $errori, ($copiati / 1GB)); Sincronizza }
        }
        if ($script:Esito -like 'INTERROTTO*') { ImpostaEsito $(if ($errori -eq 0) { 'COMPLETATO' } else { "COMPLETATO CON $errori ERRORI" }) }
    } finally {
        Write-Progress -Activity "Copia" -Completed
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        $durata = (Get-Date) - $inizio
        $libero = ''
        try { $libero = " Spazio libero ora sulla chiavetta: {0:N2} GB." -f ((SpazioLibero $disco.DeviceID) / 1GB) } catch {}
        Scrivi ("RIEPILOGO: elaborati {0} di {1}, copiati {2} ({3:N2} GB), gia' presenti {4}, errori {5}, avvisi {6}, saltati oltre 4 GB {7}, errori di lettura {8}, durata {9:00}:{10:mm\:ss}.{11}" -f $k, $n, $ok, ($copiati / 1GB), $giaPresenti, $errori, $avvisi, $troppoGrandi, $script:ErroriScansione, [math]::Floor($durata.TotalHours), $durata, $libero) Green
    }
}

function Avvia {
    $script:Inizio = Get-Date
    $script:Esito = 'INTERROTTO (Ctrl+C, finestra chiusa o spegnimento)'
    NuovoRapporto
    $conX = PreparaChiusura
    if ($conX) { try { [SfChiusura]::Attiva() } catch { Registra "AVVISO: non riesco ad attivare la gestione della X: $($_.Exception.Message)" } }
    try {
        Principale
        if ($script:Esito -like 'INTERROTTO*') { ImpostaEsito 'NORMALE' }
    }
    catch {
        ImpostaEsito 'ERRORE IMPREVISTO'
        Write-Host "ERRORE IMPREVISTO: $($_.Exception.Message)" -ForegroundColor Red
        Registra "ERRORE IMPREVISTO: $(DettaglioErrore $_)"
        Registra "Dettaglio: $($_.ScriptStackTrace -replace '\r?\n', ' / ')"
    }
    finally {
        if ('SfChiusura' -as [type]) { [SfChiusura]::Fine = $true }
        Stato 'chiusura'
        Registra "ESITO: $script:Esito"
        Registra ("Fine: {0:yyyy-MM-dd HH:mm:ss}, durata totale {1:00}:{2:mm\:ss}" -f (Get-Date), [math]::Floor(((Get-Date) - $script:Inizio).TotalHours), ((Get-Date) - $script:Inizio))
        Registra "Sul telefono non e' stato modificato o cancellato nulla."
        Registra "Chiusura programma."
        Registra "FINE RAPPORTO"
        Sincronizza
        Write-Host ""
        Write-Host "Esito: $script:Esito" -ForegroundColor Cyan
        Write-Host "Rapporto sul PC: $script:Log" -ForegroundColor Cyan
        if ($script:LogUsb) { Write-Host "Copia sulla chiavetta: $script:LogUsb" -ForegroundColor Cyan }
    }
}

if (-not $env:SF_TEST) { Avvia }
