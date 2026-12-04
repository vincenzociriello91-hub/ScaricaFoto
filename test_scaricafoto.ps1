# Prova con telefono e chiavetta finti (pwsh su Linux o Windows): scansione, esclusioni, copia, ripresa,
# omonimi, FAT32, rapporti, chiusura forzata, percorso completo di Avvia/Principale.
# Uso:  pwsh -NoProfile -File test_scaricafoto.ps1
$ErrorActionPreference = 'Stop'
$radiceTest = Join-Path ([IO.Path]::GetTempPath()) ("sf_test_{0}" -f $PID)
New-Item -ItemType Directory -Force $radiceTest | Out-Null
$env:TEMP = $radiceTest
$env:LOCALAPPDATA = Join-Path $radiceTest 'locale'
$env:SF_TEST = '1'
$src = Get-Content -Raw (Join-Path $PSScriptRoot 'ScaricaFoto.bat')
. ([scriptblock]::Create($src))
$script:Passo = 5; $script:LimiteBase = 1; $script:FermoDiversaMs = 100; $script:FermoIgnotaMs = 50   # prove veloci

$script:Prove = 0
function Assert($c, $m) { $script:Prove++; if (-not $c) { throw "FALLITO: $m" } }

# --- telefono finto -------------------------------------------------------------------------------
function FFile($n, $b, $contenuto = 'abc') {
    $o = [pscustomobject]@{ Name = $n; IsFolder = $false; B = $b; C = $contenuto; Path = "::{x}\\\?\usb#fake\$n" }
    $o | Add-Member ScriptMethod ExtendedProperty { param($p) if ($p -eq 'System.Size') { $this.B } elseif ($p -eq 'System.FileName') { $this.Name } } -PassThru }
function FDir($n, $items) {
    $f = [pscustomobject]@{ L = $items }
    $f | Add-Member ScriptMethod Items { $this.L }
    $o = [pscustomobject]@{ Name = $n; IsFolder = $true; GetFolder = $f; Path = "::{x}\$n" }
    $o | Add-Member ScriptMethod ExtendedProperty { param($p) if ($p -eq 'System.FileName') { $this.Name } } -PassThru }
function NuovaRadice {
    (FDir 'r' @(
        (FDir 'DCIM' @((FFile 'a.JPG' 3), (FFile '.trashed.jpg' 3), (FFile 'x.txt' 1), (FDir 'Camera' @((FFile 'v.mp4' 3 'xyz')))))
        (FDir 'Android' @((FDir 'data' @((FFile 'no.jpg' 1))), (FDir 'obb' @((FFile 'no2.jpg' 1))), (FDir 'media' @((FFile 'si.png' 3)))))
        (FDir 'backup.zip' @((FFile 'dentro.jpg' 1)))
        (FDir '$RECYCLE.BIN' @((FFile 'cestino.jpg' 1)))
        (FDir 'System Volume Information' @((FFile 'sys.jpg' 1)))
        (FDir 'Video.mp4' @((FFile 'figlio.mp4' 3)))
        (FFile 'senzaext' 3)
    )).GetFolder
}
# Shell finta: CopyHere scrive il contenuto del file nella cartella di destinazione.
$script:ModoCopia = 'ok'
$script:ShellFinta = [pscustomobject]@{}
$script:ShellFinta | Add-Member ScriptMethod NameSpace { param($p) if ($p -eq 'SORG\') { return $script:RadiceSorgDisco }; $o = [pscustomobject]@{ P = $p }
    $o | Add-Member ScriptMethod CopyHere { param($i, $fl)
        switch ($script:ModoCopia) {
            'ok'      { [IO.File]::WriteAllText((Join-Path $this.P $i.Name), $i.C) }
            'diversa' { [IO.File]::WriteAllText((Join-Path $this.P $i.Name), $i.C + '12') }
            'nulla'   { }
        } } -PassThru }

# 1) scansione ---------------------------------------------------------------------------------------
$script:Trovati = New-Object System.Collections.ArrayList
Scansiona (NuovaRadice) ''
$nomi = @($script:Trovati | ForEach-Object { "$($_.Cartella)|$($_.Nome)" } | Sort-Object)
Assert ($nomi -contains 'DCIM|a.JPG') 'a.JPG trovato'
Assert ($nomi -contains 'DCIM\Camera|v.mp4') 'sottocartella'
Assert ($nomi -contains 'Android\media|si.png') 'Android\media si'
Assert (-not ($nomi -contains '|Video.mp4')) 'cartella chiamata Video.mp4 non e un file'
Assert ($nomi -contains 'Video.mp4|figlio.mp4') 'dentro cartella Video.mp4 si entra'
Assert (-not ($nomi -match 'no\.jpg|no2\.jpg|trashed|dentro|cestino|sys\.jpg|x\.txt')) "esclusioni: $($nomi -join ',')"
Assert ($script:Trovati.Count -eq 4) "conteggio $($script:Trovati.Count): $($nomi -join ',')"
Assert ((NomeFile (FFile 'senzaext' 3)) -eq 'senzaext') 'nome senza estensione resta com e'
$conPath = FFile 'IMG_0001' 3; $conPath.Path = '::{x}\\\?\usb#fake\SID\DCIM\IMG_0001.HEIC'
Assert ((NomeFile $conPath) -eq 'IMG_0001.HEIC') 'estensione recuperata dal percorso'

# 2) nomi, percorsi, ripresa -----------------------------------------------------------------------------
Assert ((NomeSicuro 'a:b?.') -eq 'a_b_') 'nome sicuro'
Assert ((NomeSicuro '   ') -eq '_') 'nome vuoto'
$d = Join-Path $radiceTest 'dest'; New-Item -ItemType Directory -Force $d | Out-Null
[IO.File]::WriteAllText("$d/a.JPG", 'abc')
Assert ($null -eq (PercorsoLibero $d 'a.JPG' 3)) 'ripresa: gia presente stessa dimensione'
Assert ((PercorsoLibero $d 'a.JPG' 9) -like '*a (1).JPG') 'omonimo diverso non sovrascritto'
[IO.File]::WriteAllText("$d/a (1).JPG", '123456789')
Assert ($null -eq (PercorsoLibero $d 'a.JPG' 9)) 'ripresa: copia (1) gia presente'
Assert ((PercorsoLibero $d 'a.JPG' 7) -like '*a (2).JPG') 'terzo omonimo'
Assert ((PercorsoLibero $d 'a.JPG' 0) -like '*a (2).JPG') 'dimensione ignota: mai sovrascrivere'

# 3) copia ---------------------------------------------------------------------------------------------
$script:Shell = $script:ShellFinta
$trov = $script:Trovati | Where-Object { $_.Nome -eq 'a.JPG' }
$finale = Join-Path $d 'nuovo.JPG'
$script:ModoCopia = 'ok'
Assert ($null -eq (CopiaUno $trov $finale (Join-Path $d 't1'))) 'copia ok: nessun avviso'
Assert ((Get-Item $finale).Length -eq 3) 'copia: dimensione'
Assert (-not (Test-Path (Join-Path $d 't1'))) 'temp rimossa'
$script:ModoCopia = 'diversa'
$av = CopiaUno $trov (Join-Path $d 'div.JPG') (Join-Path $d 't2')
Assert ($av -like '*diversa da quella dichiarata*') "avviso dimensione diversa: $av"
Assert (Test-Path (Join-Path $d 'div.JPG')) 'dimensione diversa: file comunque salvato'
$script:ModoCopia = 'ok'
$ignota = [pscustomobject]@{ Item = $trov.Item; Nome = 'a.JPG'; Cartella = ''; Byte = [int64]0 }
$av = CopiaUno $ignota (Join-Path $d 'ign.JPG') (Join-Path $d 't3')
Assert ($av -like '*non dichiarata*') "avviso dimensione ignota: $av"
$script:ModoCopia = 'nulla'
$falli = $false
try { CopiaUno $trov (Join-Path $d 'mai.JPG') (Join-Path $d 't4') } catch { $falli = $_.Exception.Message -like '*ferma da troppo tempo*' }
Assert $falli 'timeout se la copia non parte'
Assert (-not (Test-Path (Join-Path $d 'mai.JPG'))) 'timeout: nessun file nella destinazione'
$script:ModoCopia = 'ok'

# 4) pianificazione: FAT32 e file presenti ---------------------------------------------------------------
$grandi = @(
    [pscustomobject]@{ Nome = 'grande.mp4'; Cartella = ''; Byte = [int64](5GB) },
    [pscustomobject]@{ Nome = 'ok.mp4'; Cartella = 'V\W'; Byte = [int64]10 },
    [pscustomobject]@{ Nome = 'a.JPG'; Cartella = ''; Byte = [int64]3 })
$p = Pianifica $grandi $d 'FAT32'
Assert ($p.TroppoGrandi -eq 1 -and $p.GiaPresenti -eq 1 -and $p.DaCopiare.Count -eq 1) "FAT32: $($p.TroppoGrandi)/$($p.GiaPresenti)/$($p.DaCopiare.Count)"
$p = Pianifica $grandi $d 'exFAT'
Assert ($p.TroppoGrandi -eq 0 -and $p.DaCopiare.Count -eq 2) 'exFAT: i file grandi si copiano'

# 5) rapporto e chiusura forzata con la X ----------------------------------------------------------------------
$script:Inizio = Get-Date
NuovoRapporto
Assert ($script:Log.StartsWith($env:LOCALAPPDATA)) 'rapporto locale in LOCALAPPDATA'
Assert (PreparaChiusura) 'compilazione gestore chiusura'
Registra 'riga di prova'
$usb = Join-Path $d 'copia_rapporto.txt'
[SfChiusura]::Copia = $usb
Stato 'copia del file 7 di 20: DCIM\Camera\prova.mp4'
[void][SfChiusura]::Chiudi(2)   # evento CTRL_CLOSE: finestra chiusa con la X
$t = Get-Content -Raw $script:Log
Assert ($t -match 'CHIUSURA FORZATA: finestra chiusa con la X') 'riga di chiusura con la X'
Assert ($t -match 'Ultimo stato noto: copia del file 7 di 20') 'ultimo stato nel rapporto'
Assert ($t -match 'FINE RAPPORTO') 'FINE RAPPORTO scritto'
Assert (Test-Path $usb) 'rapporto copiato anche sulla chiavetta'
$prima = (Get-Content -Raw $script:Log).Length
[void][SfChiusura]::Chiudi(2)
Assert ((Get-Content -Raw $script:Log).Length -eq $prima) 'chiusura scritta una volta sola'
[SfChiusura]::Fine = $false
Assert (-not [SfChiusura]::Chiudi(0)) 'Ctrl+C lasciato a PowerShell'
Start-Sleep -Seconds 1
NuovoRapporto
Assert (@(RapportiIncompleti).Count -eq 0) 'rapporto chiuso: non segnalato'
[IO.File]::WriteAllText((Join-Path $script:CartellaRapporti 'ScaricaFoto_20000101_000000.txt'), "10:00:00  avvio senza chiusura`r`n")
Assert (@(RapportiIncompleti) -contains 'ScaricaFoto_20000101_000000.txt') 'rapporto senza chiusura segnalato'

# 6) programma intero: Avvia con telefono, chiavetta e tastiera finti -----------------------------------------------------------
$disco = Join-Path $radiceTest 'chiavetta'; New-Item -ItemType Directory -Force $disco | Out-Null
$telefonoFinto = [pscustomobject]@{ Name = 'Telefono: Prova'; Path = '::{x}\\\?\usb#vid_1&pid_2'; IsFileSystem = $false; GetFolder = (NuovaRadice) }
function NuovaShell { $script:ShellFinta }
function ElencoTelefoni { @($telefonoFinto) }
function ElencoDischi { @([pscustomobject]@{ DeviceID = $disco; VolumeName = 'USBTEST'; DriveType = 2; FileSystem = 'exFAT'; Size = [uint64]64GB; FreeSpace = [uint64]32GB }) }
function SpazioLibero($x) { [int64]32GB }
function CartellaImmagini { Join-Path $radiceTest 'Immagini' }
function Read-Host { param($Prompt) if ($Prompt -like '*numero*') { '1' } else { '' } }
function UltimoRapportoUsb { Get-Content -Raw (Get-ChildItem (Join-Path $disco 'FotoCopiate\_Rapporti') -Filter '*.txt' | Sort-Object Name | Select-Object -Last 1).FullName }

Avvia
$cartella = Join-Path $disco 'FotoCopiate'
$nomeTel = 'Telefono_ Prova'
Assert (Test-Path (Join-Path $cartella "$nomeTel/DCIM/a.JPG")) 'avvia: a.JPG copiato'
Assert (Test-Path (Join-Path $cartella "$nomeTel/DCIM/Camera/v.mp4")) 'avvia: sottocartella copiata'
Assert (Test-Path (Join-Path $cartella "$nomeTel/Android/media/si.png")) 'avvia: Android\media copiato'
Assert (-not (Get-ChildItem $cartella -Recurse -Filter '*no*.jpg')) 'avvia: esclusi non copiati'
Assert (-not (Get-ChildItem $cartella -Directory -Filter '_temp_*')) 'avvia: temp rimossa'
$t = UltimoRapportoUsb
foreach ($voce in 'RAPPORTO ScaricaFoto', 'Avvio:', 'Dispositivo trovato', 'Disco:', 'Scansione finita', 'Per estensione', 'Inizio copia', 'OK  DCIM\a.JPG', 'RIEPILOGO: elaborati 4 di 4, copiati 4', 'ESITO: COMPLETATO', 'Chiusura programma', 'FINE RAPPORTO') {
    Assert ($t -match [regex]::Escape($voce)) "rapporto contiene '$voce'"
}
Assert ($t -notmatch 'CHIUSURA FORZATA') 'uscita normale: niente chiusura forzata'
Assert ($script:Esito -eq 'COMPLETATO') "esito $script:Esito"

# seconda esecuzione: riprende, niente duplicati
Start-Sleep -Seconds 1
Avvia
Assert ($script:Esito -like 'COMPLETATO*') "seconda esecuzione: $script:Esito"
Assert (@(Get-ChildItem (Join-Path $cartella $nomeTel) -Recurse -File).Count -eq 4) 'seconda esecuzione: nessun duplicato'
Assert ((UltimoRapportoUsb) -match 'Niente di nuovo da copiare') 'seconda esecuzione: niente da copiare'

# errori: copia che non parte, 3 di fila -> si ferma, rapporto completo
Remove-Item -Recurse -Force (Join-Path $cartella $nomeTel)
Start-Sleep -Seconds 1
$script:ModoCopia = 'nulla'
Avvia
Assert ($script:Esito -like 'FERMATO*') "tre errori di fila: $script:Esito"
$t = UltimoRapportoUsb
Assert ($t -match 'ERRORE  .*copia ferma da troppo tempo' -and $t -match 'FINE RAPPORTO') 'errori nel rapporto con dettaglio'

# errore imprevisto nel programma: viene scritto e c e la chiusura
Start-Sleep -Seconds 1
$script:ModoCopia = 'ok'
function ElencoDischi { throw 'guasto finto' }
Avvia
Assert ($script:Esito -eq 'ERRORE IMPREVISTO') 'errore imprevisto gestito'
Assert ((Get-Content -Raw $script:Log) -match '(?s)guasto finto.*FINE RAPPORTO') 'errore imprevisto nel rapporto'

# da chiavetta/scheda verso il computer (nessuna scelta da fare: tutto automatico)
Start-Sleep -Seconds 1
$script:RadiceSorgDisco = NuovaRadice
function ElencoTelefoni { @() }
function ElencoDischi { @([pscustomobject]@{ DeviceID = 'SORG'; VolumeName = 'SCHEDA'; DriveType = 2; FileSystem = 'FAT32'; Size = [uint64]8GB; FreeSpace = [uint64]1GB }) }
Avvia
Assert ($script:Esito -eq 'COMPLETATO') "chiavetta -> computer: $script:Esito"
$pcFoto = Join-Path $radiceTest 'Immagini/FotoCopiate/SCHEDA (SORG)'
Assert (Test-Path (Join-Path $pcFoto 'DCIM/a.JPG')) 'chiavetta -> computer: foto copiata'
Assert (Test-Path (Join-Path $radiceTest 'Immagini/FotoCopiate/_Rapporti')) 'chiavetta -> computer: rapporto accanto alle foto'
Assert (-not (Get-ChildItem (Join-Path $radiceTest 'Immagini') -Recurse -Filter '*cestino*')) 'cestino della chiavetta ignorato'

Remove-Item -Recurse -Force $radiceTest
"TUTTE LE PROVE OK ($script:Prove controlli)"
