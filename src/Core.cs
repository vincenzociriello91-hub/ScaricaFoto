// Motore di ScaricaFoto: nessuna dipendenza da Windows, cosi' si prova anche su Linux (vedi tests/).
// L'accesso vero al telefono (Shell.Application) sta in Windows.cs.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace ScaricaFoto
{
    public interface IElemento
    {
        string Nome { get; }
        bool ECartella { get; }
        long Byte { get; }                    // 0 = il telefono non dichiara la dimensione
        IEnumerable<IElemento> Figli();       // solo per le cartelle
        void CopiaIn(string cartella);        // avvia la copia (puo' essere asincrona)
    }

    public class FileTrovato
    {
        public IElemento Item; public string Nome; public string Cartella; public long Byte;
    }

    public class Voce { public FileTrovato File; public string Dir; public string Nome; }

    public class Piano
    {
        public List<Voce> DaCopiare = new List<Voce>();
        public int GiaPresenti, TroppoGrandi;
        public long Totale;
    }

    public class Esito
    {
        public int Copiati, Errori, Avvisi, Elaborati, Totale;
        public long Byte;
        public string Testo = "";
        public bool Annullato;
    }

    public class Rapporto
    {
        readonly object blocco = new object();
        public string Percorso, Copia, Stato = "avvio";
        public bool Chiuso;
        public DateTime Inizio = DateTime.Now;

        public Rapporto(string cartella)
        {
            Directory.CreateDirectory(cartella);
            Percorso = Path.Combine(cartella, "ScaricaFoto_" + Inizio.ToString("yyyyMMdd_HHmmss") + ".txt");
        }
        public void Scrivi(string testo)
        {
            lock (blocco)
            {
                try { File.AppendAllText(Percorso, DateTime.Now.ToString("HH:mm:ss") + "  " + testo + "\r\n", Encoding.UTF8); } catch { }
            }
        }
        public void Sincronizza()
        {
            if (string.IsNullOrEmpty(Copia)) return;
            try { lock (blocco) { File.Copy(Percorso, Copia, true); } } catch { }
        }
        public void ImpostaCopia(string cartellaRapporti)
        {
            try { Directory.CreateDirectory(cartellaRapporti); Copia = Path.Combine(cartellaRapporti, Path.GetFileName(Percorso)); } catch { Copia = null; }
            Scrivi("Copia del rapporto: " + Copia);
            Sincronizza();
        }
        // Riga finale: sempre una sola volta.
        public void Fine(string esito, string nota)
        {
            lock (blocco)
            {
                if (Chiuso) return;
                Chiuso = true;
            }
            Scrivi("ESITO: " + esito);
            Scrivi("Fine: " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + ", durata totale " + (DateTime.Now - Inizio).ToString(@"hh\:mm\:ss"));
            if (!string.IsNullOrEmpty(nota)) Scrivi(nota);
            Scrivi("Sul telefono non e' stato modificato o cancellato nulla.");
            Scrivi("Chiusura programma.");
            Scrivi("FINE RAPPORTO");
            Sincronizza();
        }
        public void ChiusuraForzata(string causa)
        {
            if (Chiuso) return;
            Fine("CHIUSURA FORZATA: " + causa,
                 "Ultimo stato noto: " + Stato + ". Un file in copia puo' essere rimasto incompleto nella cartella _temp (mai nella destinazione). Rilanciando il programma si riprende da dove era.");
        }
        // Rapporti precedenti senza la riga finale = uso terminato in modo anomalo.
        public IEnumerable<string> Incompleti()
        {
            try
            {
                return Directory.GetFiles(Path.GetDirectoryName(Percorso), "ScaricaFoto_*.txt")
                    .Where(f => f != Percorso && !File.ReadAllText(f).Contains("FINE RAPPORTO"))
                    .Select(Path.GetFileName).OrderBy(x => x).Reverse().Take(5).ToList();
            }
            catch { return new string[0]; }
        }
    }

    public static class Util
    {
        public static readonly HashSet<string> Estensioni = new HashSet<string>(
            (".jpg .jpeg .png .heic .heif .gif .webp .bmp .tif .tiff .avif .dng .raw .cr2 .cr3 .nef .arw " +
             ".mp4 .mov .avi .mkv .3gp .m4v .webm .mts .m2ts .wmv .insv").Split(' '));

        public static string NomeSicuro(string nome)
        {
            var s = Regex.Replace(nome ?? "", "[\\\\/:*?\"<>|\\x00-\\x1F]", "_").Trim().TrimEnd('.');
            return s.Length == 0 ? "_" : s;
        }
        public static string DirDestinazione(string baseDir, string rel)
        {
            return string.IsNullOrEmpty(rel) ? baseDir : Path.Combine(baseDir, rel.Replace('\\', Path.DirectorySeparatorChar));
        }
        // Percorso libero per il file; null se una copia identica (stessa dimensione) c'e' gia'.
        public static string PercorsoLibero(string dir, string nome, long dim)
        {
            var finale = Path.Combine(dir, nome);
            int n = 1;
            while (File.Exists(finale))
            {
                if (dim > 0 && new FileInfo(finale).Length == dim) return null;
                finale = Path.Combine(dir, Path.GetFileNameWithoutExtension(nome) + " (" + n + ")" + Path.GetExtension(nome));
                n++;
            }
            return finale;
        }
        public static string ErroreSemplice(string msg)
        {
            if (msg.Contains("ferma da troppo tempo")) return "il telefono ha smesso di rispondere (si e' bloccato o il cavo si e' mosso?)";
            if (msg.Contains("spazio insufficiente")) return "non c'e' piu' spazio nel posto dove salvo";
            return msg;
        }
        public static string Gb(long b) { return (b / 1073741824.0).ToString("N2"); }
    }

    public class Lavoro
    {
        public Rapporto R;
        public Func<string, long> SpazioLibero;       // dispositivo -> byte liberi
        public volatile bool Annulla;
        public Action<string> Messaggio = delegate { };
        public Action<int, int, string> Avanzamento = delegate { };   // fatti, totale, nome file
        public int PassoMs = 300, LimiteBaseS = 180, FermoDiversaMs = 15000, FermoIgnotaMs = 3000;
        public List<FileTrovato> Trovati = new List<FileTrovato>();
        public int ErroriScansione;

        public Lavoro(Rapporto r, Func<string, long> spazioLibero) { R = r; SpazioLibero = spazioLibero; }

        public void Scansiona(IEnumerable<IElemento> elementi, string relativo)
        {
            List<IElemento> lista;
            try { lista = elementi.ToList(); }
            catch (Exception e) { ErroriScansione++; R.Scrivi("ERRORE lettura cartella '" + relativo + "': " + e); return; }
            foreach (var e in lista)
            {
                if (Annulla) return;
                try
                {
                    var nome = e.Nome ?? "";
                    if (nome.StartsWith(".")) continue;
                    var est = Path.GetExtension(Util.NomeSicuro(nome)).ToLowerInvariant();
                    if (e.ECartella)
                    {
                        if (est == ".zip") continue;                                              // Windows mostra gli zip come cartelle
                        if (nome.StartsWith("$") || nome == "System Volume Information") continue; // cartelle di sistema delle chiavette
                        var sotto = (relativo + "\\" + Util.NomeSicuro(nome)).TrimStart('\\');
                        if (Regex.IsMatch(sotto, @"(^|\\)Android\\(data|obb)$")) continue;
                        Scansiona(e.Figli(), sotto);
                    }
                    else if (Util.Estensioni.Contains(est))
                    {
                        Trovati.Add(new FileTrovato { Item = e, Nome = nome, Cartella = relativo, Byte = e.Byte });
                        if (Trovati.Count % 50 == 0) Messaggio("Trovati " + Trovati.Count + " file...");
                    }
                }
                catch (Exception ex) { ErroriScansione++; R.Scrivi("ERRORE elemento in '" + relativo + "': " + ex); }
            }
        }

        // Scansione + piano: salta i file gia' presenti e (su FAT32) quelli da 4 GB in su.
        public Piano Prepara(IEnumerable<IElemento> radice, string baseDir, string fs)
        {
            Trovati.Clear(); ErroriScansione = 0;
            var t0 = DateTime.Now;
            Scansiona(radice, "");
            R.Scrivi(string.Format("Scansione finita in {0:N0} s: {1} file, {2} GB, errori di lettura {3}",
                (DateTime.Now - t0).TotalSeconds, Trovati.Count, Util.Gb(Trovati.Sum(f => f.Byte)), ErroriScansione));
            if (Trovati.Count > 0)
            {
                R.Scrivi("Per estensione: " + string.Join(", ", Trovati.GroupBy(f => Path.GetExtension(f.Nome).ToLowerInvariant()).OrderByDescending(g => g.Count()).Select(g => g.Key + "=" + g.Count())));
                foreach (var g in Trovati.GroupBy(f => f.Cartella).OrderByDescending(g => g.Count()).Take(30)) R.Scrivi("  cartella '" + g.Key + "': " + g.Count() + " file");
            }
            var p = new Piano();
            foreach (var f in Trovati)
            {
                var dir = Util.DirDestinazione(baseDir, f.Cartella);
                var nome = Util.NomeSicuro(f.Nome);
                if (Util.PercorsoLibero(dir, nome, f.Byte) == null) { p.GiaPresenti++; continue; }
                if (fs == "FAT32" && f.Byte >= 4L * 1073741824L) { p.TroppoGrandi++; R.Scrivi("SALTATO (oltre 4 GB, FAT32): " + f.Cartella + "\\" + f.Nome); continue; }
                p.DaCopiare.Add(new Voce { File = f, Dir = dir, Nome = nome });
                p.Totale += f.Byte;
            }
            R.Scrivi(string.Format("Piano: {0} trovati, {1} gia' presenti, {2} da copiare ({3} GB), {4} troppo grandi", Trovati.Count, p.GiaPresenti, p.DaCopiare.Count, Util.Gb(p.Totale), p.TroppoGrandi));
            return p;
        }

        // Copia in una cartella temporanea e sposta solo a file completo: mai file mozzi nella destinazione.
        // Ritorna un avviso se la dimensione copiata non coincide con quella dichiarata dal telefono, altrimenti null.
        public string CopiaUno(FileTrovato file, string finale, string cartellaTemp)
        {
            Directory.CreateDirectory(cartellaTemp);
            file.Item.CopiaIn(cartellaTemp);
            long ultima = -1; var fermoDa = DateTime.Now; int stabile = 0;
            // shortcut: dimensione non dichiarata o diversa (iPhone converte HEIC) = "completo" dopo 3 s (15 s se diversa) di file fermo e apribile in esclusiva.
            int fermoTick = (file.Byte > 0 ? FermoDiversaMs : FermoIgnotaMs) / PassoMs;
            while (true)
            {
                Thread.Sleep(PassoMs);
                if (Annulla) throw new OperationCanceledException();
                var f = new DirectoryInfo(cartellaTemp).GetFiles().FirstOrDefault();
                long ora = -1;
                if (f != null) { f.Refresh(); ora = f.Length; }
                if (ora != ultima) { ultima = ora; fermoDa = DateTime.Now; stabile = 0; } else stabile++;
                if (f != null && ora > 0)
                {
                    bool uguale = file.Byte > 0 && ora == file.Byte;
                    if (uguale || stabile >= fermoTick)
                    {
                        bool libero = false;
                        try { using (File.Open(f.FullName, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) { libero = true; } } catch { }
                        if (libero)
                        {
                            File.Move(f.FullName, finale);
                            try { Directory.Delete(cartellaTemp, true); } catch { }
                            if (uguale) return null;
                            if (file.Byte > 0) return "dimensione copiata " + ora + " byte diversa da quella dichiarata dal telefono " + file.Byte;
                            return "dimensione non dichiarata dal telefono, copiati " + ora + " byte";
                        }
                    }
                }
                // shortcut: Windows puo' scrivere il file solo alla fine, quindi attesa lunga per i video grandi.
                if ((DateTime.Now - fermoDa).TotalSeconds > LimiteBaseS + file.Byte / 2097152.0)
                    throw new IOException("copia ferma da troppo tempo (telefono bloccato, scollegato o chiavetta con problemi)");
            }
        }

        // Toglie le cartelle _temp_PID lasciate da esecuzioni morte.
        public void PulisciTemp(string radice)
        {
            try
            {
                foreach (var d in Directory.GetDirectories(radice, "_temp_*"))
                {
                    int pid;
                    if (int.TryParse(Path.GetFileName(d).Substring(6), out pid) && ProcessoVivo(pid)) continue;
                    try { Directory.Delete(d, true); R.Scrivi("Rimossa cartella temporanea rimasta da un'esecuzione precedente: " + Path.GetFileName(d)); }
                    catch (Exception e) { R.Scrivi("AVVISO: non riesco a rimuovere " + d + ": " + e.Message); }
                }
            }
            catch { }
        }
        static bool ProcessoVivo(int pid) { try { System.Diagnostics.Process.GetProcessById(pid); return true; } catch { return false; } }

        public Esito Copia(Piano p, string radiceDest, string dispositivo)
        {
            var temp = Path.Combine(radiceDest, "_temp_" + System.Diagnostics.Process.GetCurrentProcess().Id);
            PulisciTemp(radiceDest);
            var es = new Esito { Totale = p.DaCopiare.Count };
            int consecutivi = 0, k = 0;
            var inizio = DateTime.Now;
            R.Scrivi("Inizio copia di " + es.Totale + " file.");
            try
            {
                foreach (var d in p.DaCopiare)
                {
                    if (Annulla) { es.Annullato = true; es.Testo = "ANNULLATO: fermato dall'utente durante la copia"; break; }
                    k++; es.Elaborati = k;
                    var f = d.File;
                    var etichetta = f.Cartella + "\\" + f.Nome;
                    R.Stato = "copia del file " + k + " di " + es.Totale + ": " + etichetta + " (copiati " + es.Copiati + ", errori " + es.Errori + ")";
                    Avanzamento(k - 1, es.Totale, f.Nome);
                    var t1 = DateTime.Now;
                    try
                    {
                        if (f.Byte > SpazioLibero(dispositivo)) throw new IOException("spazio insufficiente sulla chiavetta");
                        Directory.CreateDirectory(d.Dir);
                        var finale = Util.PercorsoLibero(d.Dir, d.Nome, f.Byte);
                        if (finale == null) { p.GiaPresenti++; continue; }
                        var avviso = CopiaUno(f, finale, Path.Combine(temp, k.ToString()));
                        var sec = Math.Max((DateTime.Now - t1).TotalSeconds, 0.001);
                        es.Copiati++; es.Byte += f.Byte; consecutivi = 0;
                        R.Scrivi(string.Format("OK  {0}  ({1} byte, {2:N1} s, {3:N1} MB/s)", etichetta, f.Byte, sec, f.Byte / 1048576.0 / sec));
                        if (avviso != null) { es.Avvisi++; R.Scrivi("AVVISO  " + etichetta + ": " + avviso); }
                    }
                    catch (OperationCanceledException) { es.Annullato = true; es.Testo = "ANNULLATO: fermato dall'utente durante la copia"; break; }
                    catch (Exception e)
                    {
                        es.Errori++; consecutivi++;
                        Messaggio("PROBLEMA con " + etichetta + ": " + Util.ErroreSemplice(e.Message));
                        R.Scrivi("ERRORE  " + etichetta + ": " + e.GetType().FullName + ": " + e.Message + (e.InnerException != null ? " <- " + e.InnerException.Message : ""));
                        if (consecutivi >= 3) { es.Testo = "FERMATO: 3 errori di fila durante la copia"; break; }
                    }
                    if (k % 25 == 0) { R.Scrivi(string.Format("AVANZAMENTO: {0} di {1}, copiati {2}, errori {3}, {4} GB", k, es.Totale, es.Copiati, es.Errori, Util.Gb(es.Byte))); R.Sincronizza(); }
                }
                if (es.Testo == "") es.Testo = es.Errori == 0 ? "COMPLETATO" : "COMPLETATO CON " + es.Errori + " ERRORI";
            }
            finally
            {
                try { if (Directory.Exists(temp)) Directory.Delete(temp, true); } catch { }
                var durata = DateTime.Now - inizio;
                string libero = ""; try { libero = " Spazio libero ora: " + Util.Gb(SpazioLibero(dispositivo)) + " GB."; } catch { }
                R.Scrivi(string.Format("RIEPILOGO: elaborati {0} di {1}, copiati {2} ({3} GB), gia' presenti {4}, errori {5}, avvisi {6}, saltati oltre 4 GB {7}, errori di lettura {8}, durata {9:00}:{10:mm\\:ss}.{11}",
                    es.Elaborati, es.Totale, es.Copiati, Util.Gb(es.Byte), p.GiaPresenti, es.Errori, es.Avvisi, p.TroppoGrandi, ErroriScansione, (int)durata.TotalHours, new DateTime(durata.Ticks), libero));
            }
            return es;
        }
    }
}
