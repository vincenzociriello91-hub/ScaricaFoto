# Prova con telefono finto (pwsh su Linux): scansione, esclusioni, copia, ripresa.
$env:TEMP = '/tmp'; $env:SF_TEST = '1'
$src = Get-Content -Raw "$PSScriptRoot/ScaricaFoto.bat"
. ([scriptblock]::Create($src))
function Assert($c, $m) { if (-not $c) { throw "FALLITO: $m" } }
function File($n, $b) { $o = [pscustomobject]@{ Name = $n; IsFolder = $false; B = $b }
    $o | Add-Member ScriptMethod ExtendedProperty { param($p) if ($p -eq 'System.Size') { $this.B } else { $this.Name } } -PassThru }
function Dir($n, $items) { $f = [pscustomobject]@{ L = $items }
    $f | Add-Member ScriptMethod Items { $this.L }
    $o = [pscustomobject]@{ Name = $n; IsFolder = $true; GetFolder = $f }
    $o | Add-Member ScriptMethod ExtendedProperty { param($p) if ($p -eq 'System.FileName') { $this.Name } } -PassThru }
$root = (Dir 'r' @((Dir 'DCIM' @((File 'a.JPG' 3), (File '.trashed.jpg' 3), (File 'x.txt' 1))), (Dir 'Android' @((Dir 'data' @((File 'no.jpg' 1))))))).GetFolder
Scansiona $root ''
Assert ($script:Trovati.Count -eq 1) "scansione: $($script:Trovati.Count)"
Assert ($script:Trovati[0].Cartella -eq 'DCIM') 'cartella'

$d = "/tmp/sf_$PID"; New-Item -ItemType Directory -Force $d | Out-Null
$script:Shell = [pscustomobject]@{}
$script:Shell | Add-Member ScriptMethod NameSpace { param($p) $o = [pscustomobject]@{ P = $p }
    $o | Add-Member ScriptMethod CopyHere { param($i, $fl) [IO.File]::WriteAllText((Join-Path $this.P $i.Name), 'abc') } -PassThru }
CopiaUno $script:Trovati[0] "$d/a.JPG" "$d/t"
Assert ((Get-Item "$d/a.JPG").Length -eq 3) 'copia'
Assert (-not (Test-Path "$d/t")) 'temp rimossa'
Assert ($null -eq (PercorsoLibero $d 'a.JPG' 3)) 'ripresa: gia presente'
Assert ((PercorsoLibero $d 'a.JPG' 9) -like '*a (1).JPG') 'omonimo diverso non sovrascritto'
Assert ((NomeSicuro 'a:b?.') -eq 'a_b_') 'nome sicuro'
Remove-Item -Recurse -Force $d
'TUTTE LE PROVE OK'
