# ScaricaFoto

Copia **tutte le foto e i video** di un telefono (Android o iPhone) o di una chiavetta/scheda di memoria
in un posto sicuro (chiavetta USB o cartella Immagini del computer). **Non cancella e non modifica nulla** sul telefono.

## Come si usa (3 passi)
1. Scarica `dist/ScaricaFoto.exe` (pagina del file su GitHub, pulsante "Download raw file") e mettilo sul Desktop. (In alternativa c'e' `ScaricaFoto.bat`, la versione a riga di comando.)
2. Collega il telefono con il cavo e **sbloccalo**. Se compare una domanda sul telefono: Android "Trasferimento file", iPhone "Consenti".
3. Fai doppio clic su `ScaricaFoto.exe` e segui le istruzioni nella finestra. Se Windows avvisa, scegli "Maggiori informazioni" e poi "Esegui comunque".

Il programma `.exe` ti fa scegliere (o puoi premere CONTINUA e copia tutto): solo foto o solo video, un periodo (ultimi 30 giorni, un anno),
e se mettere i file in cartelle per tipo (Foto, Video) e/o per data (anno e mese). Durante la copia mostra velocita' e tempo rimasto;
alla fine fa un controllo e dice che tutti i file sono nella cartella e completi.

Alla fine si apre da sola la cartella con le foto. Se si interrompe, basta rilanciarlo: riparte da dove era arrivato.

## Note
- Foto che sono solo su iCloud (non scaricate sull'iPhone) non si possono copiare.
- Ogni uso scrive un rapporto completo in `%LOCALAPPDATA%\ScaricaFoto\Rapporti` e nella cartella `_Rapporti` accanto alle foto copiate.
- Il programma `.exe` e' scritto in C# (.NET Framework 4.8, gia' presente in Windows 10/11): sorgenti in `src/`.
  Per ricompilarlo: `dotnet build -c Release src` (anche da Linux). Il file e' non firmato: Windows puo' mostrare l'avviso SmartScreen.
- Prove automatiche: `dotnet run --project tests` (motore C#) e `pwsh -NoProfile -File test_scaricafoto.ps1` (versione .bat)
