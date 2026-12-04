// Finestra di ScaricaFoto: una pagina alla volta, testo grande, pochi pulsanti.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Media;
using System.Windows.Forms;

namespace ScaricaFoto
{
    static class Programma
    {
        public const string Versione = "2.2";
        [STAThread]
        static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new Finestra());
        }
    }

    class Finestra : Form
    {
        readonly Label titolo = new Label(), testo = new Label(), dettaglio = new Label();
        readonly ProgressBar barra = new ProgressBar();
        readonly FlowLayoutPanel pulsanti = new FlowLayoutPanel(), extra = new FlowLayoutPanel();
        readonly Timer riprova = new Timer { Interval = 3000 };
        readonly ThreadSta sta = new ThreadSta();
        readonly Rapporto rap;
        readonly Lavoro lav;
        dynamic shell;
        Sorgente sorgente;
        Destinazione dest;
        Piano piano;
        string baseDir, cartellaRapporti, esitoTesto = "NORMALE";
        bool copiaInCorso, aspettaTelefono;
        DateTime copiaInizio;
        Opzioni opz;

        public Finestra()
        {
            Text = "ScaricaFoto " + Programma.Versione + " - foto e video dal telefono";
            Size = new Size(860, 700);
            MinimumSize = new Size(700, 620);
            StartPosition = FormStartPosition.CenterScreen;
            Font = new Font("Segoe UI", 13f);
            BackColor = Color.White;

            var t = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 6, Padding = new Padding(24) };
            t.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            t.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            t.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            t.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            t.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            t.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            titolo.Font = new Font("Segoe UI", 22f, FontStyle.Bold); titolo.AutoSize = true; titolo.MaximumSize = new Size(780, 0); titolo.ForeColor = Color.FromArgb(0, 90, 60);
            testo.Dock = DockStyle.Fill; testo.AutoSize = false;
            dettaglio.AutoSize = true; dettaglio.ForeColor = Color.DimGray; dettaglio.Font = new Font("Segoe UI", 11f); dettaglio.MaximumSize = new Size(780, 0);
            barra.Dock = DockStyle.Top; barra.Height = 28; barra.Visible = false;
            pulsanti.Dock = DockStyle.Fill; pulsanti.AutoSize = true; pulsanti.FlowDirection = FlowDirection.LeftToRight; pulsanti.WrapContents = true;
            extra.AutoSize = true; extra.Dock = DockStyle.Fill; extra.FlowDirection = FlowDirection.TopDown; extra.WrapContents = false; extra.Font = new Font("Segoe UI", 12f);
            t.Controls.Add(titolo, 0, 0); t.Controls.Add(testo, 0, 1); t.Controls.Add(extra, 0, 2); t.Controls.Add(dettaglio, 0, 3); t.Controls.Add(barra, 0, 4); t.Controls.Add(pulsanti, 0, 5);
            Controls.Add(t);

            var cartella = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ScaricaFoto", "Rapporti");
            rap = new Rapporto(cartella); cartellaRapporti = cartella;
            lav = new Lavoro(rap, Dispositivi.SpazioLibero);
            lav.Messaggio = m => Ui(() => dettaglio.Text = m);
            lav.Avanzamento = (fatti, tot, nome, byteFatti, byteTot) => Ui(() =>
            {
                barra.Maximum = Math.Max(tot, 1); barra.Value = Math.Min(fatti, barra.Maximum);
                var s = "Sto copiando " + (fatti + 1) + " di " + tot + ": " + nome;
                var sec = (DateTime.Now - copiaInizio).TotalSeconds;
                if (sec > 15 && byteFatti > 0)
                {
                    var vel = byteFatti / sec;                       // byte al secondo
                    s += "\r\nVelocita': " + (vel / 1048576.0).ToString("N1") + " MB al secondo - " + (byteTot > byteFatti ? "restano " + Util.Durata((byteTot - byteFatti) / vel) : "quasi finito");
                }
                dettaglio.Text = s;
            });

            rap.Scrivi("=== RAPPORTO ScaricaFoto " + Programma.Versione + " (programma .exe) ===");
            rap.Scrivi("Avvio: " + rap.Inizio.ToString("yyyy-MM-dd HH:mm:ss"));
            rap.Scrivi("Windows " + Environment.OSVersion.Version + " - .NET " + Environment.Version + " - computer " + Environment.MachineName + " - cultura " + System.Globalization.CultureInfo.CurrentCulture.Name + " - PID " + Process.GetCurrentProcess().Id);
            rap.Scrivi("Programma: " + Application.ExecutablePath);
            rap.Scrivi("Rapporto locale: " + rap.Percorso);
            foreach (var n in rap.Incompleti()) rap.Scrivi("ATTENZIONE: il rapporto precedente '" + n + "' non ha la riga di chiusura: quell'uso e' terminato in modo anomalo (crash, spegnimento, processo ucciso).");

            AppDomain.CurrentDomain.UnhandledException += (s, e) => { rap.Scrivi("ERRORE IMPREVISTO: " + e.ExceptionObject); rap.ChiusuraForzata("errore imprevisto del programma"); };
            Application.ThreadException += (s, e) => { rap.Scrivi("ERRORE IMPREVISTO: " + e.Exception); };
            Microsoft.Win32.SystemEvents.SessionEnding += (s, e) => rap.ChiusuraForzata("logoff o spegnimento di Windows");
            AppDomain.CurrentDomain.ProcessExit += (s, e) => rap.ChiusuraForzata("processo terminato");
            riprova.Tick += (s, e) => { if (aspettaTelefono) Cerca(); };
            Shown += (s, e) => Cerca();
        }

        void Ui(Action a) { try { if (!IsDisposed) BeginInvoke(a); } catch { } }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (e.CloseReason == CloseReason.WindowsShutDown) { rap.ChiusuraForzata("spegnimento di Windows"); }
            else if (copiaInCorso)
            {
                if (MessageBox.Show("La copia e' ancora in corso.\r\nVuoi fermarla e chiudere?\r\n\r\n(Quello che e' gia' stato copiato resta al sicuro: rilanciando il programma riparte da dove era.)",
                        "ScaricaFoto", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) { e.Cancel = true; return; }
                lav.Annulla = true;
                rap.ChiusuraForzata("finestra chiusa con la X durante la copia");
            }
            else rap.Fine(esitoTesto, null);
            base.OnFormClosing(e);
        }

        // ---- pagine ---------------------------------------------------------------------------------------------
        void Pagina(string t, string corpo, int modoBarra, params KeyValuePair<string, Action>[] bottoni)
        {
            titolo.Text = t; testo.Text = corpo; dettaglio.Text = ""; extra.Controls.Clear();
            barra.Visible = modoBarra > 0;
            barra.Style = modoBarra == 1 ? ProgressBarStyle.Marquee : ProgressBarStyle.Continuous;
            barra.Value = 0;
            pulsanti.Controls.Clear();
            foreach (var b in bottoni)
            {
                var azione = b.Value;
                var bt = new Button { Text = b.Key, AutoSize = true, MinimumSize = new Size(260, 64), Font = new Font("Segoe UI", 14f, FontStyle.Bold), Margin = new Padding(0, 6, 12, 6), Padding = new Padding(10, 4, 10, 4) };
                bt.Click += (s, e) => azione();
                pulsanti.Controls.Add(bt);
            }
        }
        static KeyValuePair<string, Action> B(string t, Action a) { return new KeyValuePair<string, Action>(t, a); }

        void Cerca()
        {
            aspettaTelefono = false; riprova.Stop();
            Pagina("Collega il telefono", "1) Collega il telefono al computer con il suo cavo.\r\n2) Sblocca il telefono (codice o impronta).\r\n3) Se sul telefono compare una domanda:\r\n      Android: scegli \"Trasferimento file\".\r\n      iPhone: tocca \"Consenti\".\r\n\r\nSto cercando...", 1);
            rap.Stato = "ricerca telefono o chiavetta";
            sta.Esegui(() =>
            {
                List<Sorgente> lista = null; string errore = null;
                try { if (shell == null) shell = Dispositivi.NuovaShell(); lista = Dispositivi.Sorgenti(shell, rap); }
                catch (Exception e) { errore = e.ToString(); }
                Ui(() => DopoCerca(lista, errore));
            });
        }

        void DopoCerca(List<Sorgente> lista, string errore)
        {
            if (errore != null)
            {
                rap.Scrivi("ERRORE nella ricerca dei dispositivi: " + errore);
                esitoTesto = "ERRORE: ricerca dispositivi";
                Pagina("Qualcosa non va", "Non riesco a cercare telefoni e chiavette su questo computer.\r\nPremi \"Riprova\". Se continua, fai vedere a chi ti aiuta il rapporto.", 0, B("Riprova", Cerca), B("Apri il rapporto", ApriRapporti));
                return;
            }
            if (lista.Count == 0)
            {
                aspettaTelefono = true; riprova.Start();
                Pagina("Non vedo nessun telefono", "Controlla che:\r\n  - il cavo sia ben inserito (a volte il cavo della sola carica non basta: prova un altro cavo);\r\n  - il telefono sia SBLOCCATO;\r\n  - sul telefono tu abbia scelto \"Trasferimento file\" (Android) o \"Consenti\" (iPhone).\r\n\r\nContinuo a cercare da solo ogni pochi secondi.", 1, B("Riprova adesso", Cerca), B("Esci", Close));
                return;
            }
            foreach (var s in lista) rap.Scrivi("Origine possibile: " + s.Testo);
            if (lista.Count == 1) { rap.Scrivi("Origine: " + lista[0].Testo); Origine(lista[0]); return; }
            Pagina("Da dove prendo foto e video?", "Ho trovato piu' di un'origine. Scegli:", 0, lista.Select(s => { var x = s; return B(x.Testo, () => { rap.Scrivi("Origine scelta: " + x.Testo); Origine(x); }); }).ToArray());
        }

        void Origine(Sorgente s)
        {
            sorgente = s;
            rap.Stato = "scelta destinazione";
            List<Destinazione> lista;
            try { lista = Dispositivi.Destinazioni(s); }
            catch (Exception e) { rap.Scrivi("ERRORE destinazioni: " + e); esitoTesto = "ERRORE: destinazioni"; Pagina("Qualcosa non va", "Non riesco a trovare dove salvare.", 0, B("Esci", Close)); return; }
            foreach (var d in lista) rap.Scrivi("Destinazione possibile: " + d.Testo + " -> " + d.Radice);
            Destinazione scelta = null;
            if (lista.Count == 1) scelta = lista[0];
            else if (s.Dispositivo == null && lista.Count(d => d.Chiavetta) == 1) scelta = lista.First(d => d.Chiavetta);
            if (scelta != null) { Destina(scelta); return; }
            Pagina("Dove salvo foto e video?", "Scegli il posto dove salvare:", 0, lista.Select(d => { var x = d; return B(x.Testo, () => Destina(x)); }).ToArray());
        }

        void Destina(Destinazione d)
        {
            dest = d;
            rap.Scrivi("Destinazione: " + d.Testo + " -> " + d.Radice + " (" + d.FileSystem + ")");
            baseDir = Path.Combine(d.Radice, Util.NomeSicuro(sorgente.Nome));
            try { Directory.CreateDirectory(baseDir); rap.ImpostaCopia(Path.Combine(d.Radice, "_Rapporti")); }
            catch (Exception e) { rap.Scrivi("ERRORE creazione cartella: " + e); esitoTesto = "ERRORE: cartella di destinazione"; Pagina("Non riesco a salvare qui", "Non posso creare la cartella in:\r\n" + d.Radice + "\r\n\r\nLa chiavetta potrebbe essere protetta da scrittura.", 0, B("Esci", Close)); return; }
            Pagina("Sto cercando foto e video", "Puo' volerci qualche minuto.\r\nNon chiudere questa finestra e non scollegare nulla.\r\n\r\nOrigine: " + sorgente.Testo + "\r\nSalvo in: " + baseDir, 1);
            rap.Stato = "scansione";
            sta.Esegui(() =>
            {
                string errore = null;
                try { lav.Cerca(sorgente.Radice); }
                catch (Exception e) { errore = e.ToString(); }
                Ui(() => Opzioni_(errore));
            });
        }

        // Pagina "Cosa vuoi copiare?": tutto spuntato = copia tutto, come sul telefono.
        void Opzioni_(string errore)
        {
            if (errore != null) { rap.Scrivi("ERRORE scansione: " + errore); esitoTesto = "ERRORE: scansione"; Pagina("Qualcosa non va", "Non sono riuscito a leggere il telefono. Controlla che sia sbloccato e su \"Trasferimento file\".", 0, B("Riprova", Cerca), B("Apri il rapporto", ApriRapporti)); return; }
            if (lav.Trovati.Count == 0)
            {
                esitoTesto = "FINITO: nessun file trovato";
                Pagina("Non ho trovato foto o video", "Controlla che il telefono sia sbloccato e su \"Trasferimento file\", poi riprova.", 0, B("Riprova", Cerca), B("Esci", Close));
                return;
            }
            int nVideo = lav.Trovati.Count(f => Util.EVideo(f.Nome)), nFoto = lav.Trovati.Count - nVideo;
            Pagina("Cosa vuoi copiare?", "Ho trovato " + lav.Trovati.Count + " file. Se non sai cosa scegliere, premi CONTINUA: copio tutto.", 0, B("CONTINUA", () => Piano_()));
            var cFoto = new CheckBox { Text = "Foto (" + nFoto + ")", Checked = nFoto > 0, Enabled = nFoto > 0, AutoSize = true };
            var cVideo = new CheckBox { Text = "Video (" + nVideo + ")", Checked = nVideo > 0, Enabled = nVideo > 0, AutoSize = true };
            var periodi = lav.Periodi();
            var combo = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 480 };
            combo.Items.AddRange(periodi.Select(x => x.Testo).ToArray()); combo.SelectedIndex = 0;
            var cTipo = new CheckBox { Text = "Metti foto e video in cartelle separate (Foto, Video)", AutoSize = true };
            var cData = new CheckBox { Text = "Dividi per data: una cartella per anno e per mese", AutoSize = true };
            extra.Controls.AddRange(new Control[] { cFoto, cVideo, new Label { Text = "Periodo:", AutoSize = true, Margin = new Padding(3, 10, 3, 0) }, combo, new Label { Text = "Come metto in ordine:", AutoSize = true, Margin = new Padding(3, 10, 3, 0) }, cTipo, cData, new Label { Text = "Se non spunti niente in ordine, tengo le cartelle del telefono.", AutoSize = true, ForeColor = Color.DimGray, Font = new Font("Segoe UI", 10f) } });
            // il pulsante CONTINUA legge le scelte al momento del clic
            pulsanti.Controls.Clear();
            var ok = new Button { Text = "CONTINUA", AutoSize = true, MinimumSize = new Size(260, 64), Font = new Font("Segoe UI", 14f, FontStyle.Bold), Margin = new Padding(0, 6, 12, 6) };
            ok.Click += (s, e) =>
            {
                if (!cFoto.Checked && !cVideo.Checked) { MessageBox.Show("Spunta almeno una voce: Foto oppure Video.", "ScaricaFoto"); return; }
                opz = new Opzioni { Foto = cFoto.Checked, Video = cVideo.Checked, PerTipo = cTipo.Checked, PerData = cData.Checked, Periodo = periodi[combo.SelectedIndex] };
                Piano_();
            };
            pulsanti.Controls.Add(ok);
        }

        void Piano_()
        {
            if (opz == null) opz = new Opzioni();
            Pagina("Preparo l'elenco", "Un momento...", 1);
            rap.Stato = "preparazione del piano";
            sta.Esegui(() =>
            {
                Piano p = null; string errore = null;
                try { p = lav.Pianifica(baseDir, dest.FileSystem, opz); }
                catch (Exception e) { errore = e.ToString(); }
                Ui(() => Conferma(p, errore));
            });
        }

        void Conferma(Piano p, string errore)
        {
            if (errore != null) { rap.Scrivi("ERRORE piano: " + errore); esitoTesto = "ERRORE: piano"; Pagina("Qualcosa non va", "Non riesco a preparare l'elenco.", 0, B("Riprova", Cerca), B("Apri il rapporto", ApriRapporti)); return; }
            piano = p;
            var riga = "Ho trovato " + lav.Trovati.Count + " foto e video." + (p.Esclusi > 0 ? "\r\nNe escludo " + p.Esclusi + " come hai chiesto." : "");
            if (p.GiaPresenti > 0) riga += "\r\nNe avevo gia' copiati " + p.GiaPresenti + " in precedenza: li salto.";
            if (p.DaCopiare.Count == 0)
            {
                esitoTesto = "COMPLETATO: niente di nuovo da copiare";
                Pagina("Tutto era gia' al sicuro", riga + "\r\nNon c'e' niente di nuovo da copiare.", 0, B("Apri la cartella", ApriCartella), B("Chiudi", Close));
                return;
            }
            riga += "\r\nDa copiare ora: " + p.DaCopiare.Count + " (" + Util.Gb(p.Totale) + " GB).";
            if (p.Totale > dest.Liberi) riga += "\r\n\r\nATTENZIONE: non c'e' abbastanza spazio (liberi " + Util.Gb(dest.Liberi) + " GB). Copio finche' c'e' posto.";
            if (p.TroppoGrandi > 0) riga += "\r\n" + p.TroppoGrandi + " video sono troppo grandi per questa chiavetta (formato FAT32) e non saranno copiati.";
            riga += "\r\n\r\nSalvo in: " + baseDir;
            rap.Stato = "in attesa della conferma per iniziare la copia";
            Pagina("Pronto a copiare", riga, 0, B("INIZIA LA COPIA", Copia), B("Annulla", () => { esitoTesto = "ANNULLATO: l'utente non ha avviato la copia"; rap.Scrivi("Annullato dall'utente."); Close(); }));
        }

        void Copia()
        {
            copiaInCorso = true; copiaInizio = DateTime.Now;
            Pagina("Copia in corso", "NON scollegare il cavo e NON chiudere la finestra.\r\n\r\nPuoi lasciare il computer cosi': ti avviso io quando ho finito.", 2, B("Ferma", () => { lav.Annulla = true; }));
            barra.Maximum = Math.Max(piano.DaCopiare.Count, 1);
            sta.Esegui(() =>
            {
                Esito es = null; string errore = null;
                try { es = lav.Copia(piano, dest.Radice, dest.Dispositivo); }
                catch (Exception e) { errore = e.ToString(); }
                Ui(() => Fine(es, errore));
            });
        }

        void Fine(Esito es, string errore)
        {
            copiaInCorso = false;
            if (errore != null) { rap.Scrivi("ERRORE IMPREVISTO: " + errore); es = new Esito { Testo = "ERRORE IMPREVISTO", Errori = 1 }; }
            esitoTesto = es.Testo;
            rap.Fine(es.Testo, null);
            if (es.Errori == 0 && !es.Annullato && es.NonVerificati == 0)
            {
                SystemSounds.Asterisk.Play();
                Pagina("FATTO!", "Ho copiato " + es.Copiati + " foto e video.\r\nControllo finale: tutti i " + es.Verificati + " file sono nella cartella e completi (" + Util.Gb(es.Byte) + " GB).\r\n\r\nLi trovi in:\r\n" + baseDir + "\r\n\r\nOra puoi scollegare il cavo o la chiavetta.", 0, B("Apri la cartella", ApriCartella), B("Chiudi", Close));
                ApriCartella();
            }
            else
            {
                SystemSounds.Exclamation.Play();
                Pagina(es.Annullato ? "Copia fermata" : "Non e' andato tutto bene", "Copiati " + es.Copiati + ", con problemi " + (es.Errori + es.NonVerificati) + (es.NonVerificati > 0 ? " (" + es.NonVerificati + " file non superano il controllo finale)" : "") + ".\r\n\r\nNessun problema: rilancia il programma e ripartira' da dove si e' fermato, senza rifare quello che e' gia' stato copiato.\r\n\r\nSe continua a non funzionare, fai vedere a chi ti aiuta il rapporto.", 0, B("Apri la cartella", ApriCartella), B("Apri il rapporto", ApriRapporti), B("Chiudi", Close));
                if (!es.Annullato) ApriRapporti();
            }
        }

        void ApriCartella() { Apri(baseDir); }
        void ApriRapporti() { Apri(dest != null && rap.Copia != null ? Path.GetDirectoryName(rap.Copia) : cartellaRapporti); }
        static void Apri(string percorso) { try { Process.Start("explorer.exe", "\"" + percorso + "\""); } catch { } }
    }
}
